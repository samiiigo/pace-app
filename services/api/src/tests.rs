use super::*;
use axum::{
    body::{Body, to_bytes},
    http::Request,
};
use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
use futures::StreamExt;
use tower::ServiceExt as _;

const ORIGIN_URL: &str = "https://pace.example";
const PERSONAL: &str = "/v1/canvas/personal";
fn server() -> Server {
    let mut s = Server::configured("https://test.supabase.co");
    s.origins = vec![ORIGIN_URL.into()];
    s.key = "sb_publishable_demo".into();
    s.preview = true;
    s.hosts = vec!["canvas.test.edu".into()];
    s.connection = fernet::Fernet::new(&fernet::Fernet::generate_key());
    s.db = None;
    s
}
async fn mock(routes: Router) -> Url {
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    tokio::spawn(async move { axum::serve(listener, routes).await.unwrap() });
    Url::parse(&format!("http://{addr}/")).unwrap()
}
async fn call(
    s: &App,
    method: Method,
    path: &str,
    headers: &[(&str, &str)],
    body: V,
) -> (u16, HeaderMap, String) {
    let mut req = Request::builder()
        .uri(path)
        .method(method)
        .header(CONTENT_TYPE, "application/json")
        .header(HOST, "localhost:8000");
    for &(k, v) in headers {
        req = req.header(k, v)
    }
    let mut req = req.body(Body::from(body.to_string())).unwrap();
    req.extensions_mut().insert(ConnectInfo(
        "127.0.0.1:43210".parse::<SocketAddr>().unwrap(),
    ));
    let res = router(s.clone()).oneshot(req).await.unwrap();
    let (parts, b) = res.into_parts();
    let data = to_bytes(b, 10_000_000).await.unwrap();
    (
        parts.status.as_u16(),
        parts.headers,
        String::from_utf8(data.to_vec()).unwrap(),
    )
}
fn parse(s: &str) -> V {
    serde_json::from_str(s).unwrap()
}
#[tokio::test]
async fn health_and_private_routes() {
    let s = Arc::new(server());
    for path in ["/health/live", "/health/ready", "/openapi.json", "/docs"] {
        assert_eq!(call(&s, Method::GET, path, &[], V::Null).await.0, 200);
    }
    for path in ["/v1/me", "/v1/connections"] {
        let (status, h, _) = call(&s, Method::GET, path, &[], V::Null).await;
        assert_eq!(status, 401);
        assert_eq!(h[WWW_AUTHENTICATE], "Bearer");
    }
    for (path, headers) in [
        ("/v1/auth/login", vec![]),
        ("/v1/native-auth/login", vec![("origin", ORIGIN_URL)]),
        (
            "/v1/auth/session",
            vec![("origin", "https://elsewhere.example")],
        ),
    ] {
        assert_eq!(
            call(&s, Method::POST, path, &headers, json!({})).await.0,
            403
        )
    }
    let (code, h, msg) = call(
        &s,
        Method::POST,
        "/v1/auth/login",
        &[("origin", ORIGIN_URL)],
        json!({"email":"private","password":"secret"}),
    )
    .await;
    assert_eq!(code, 422);
    assert!(!msg.contains("secret"));
    assert_eq!(h[CACHE_CONTROL], "no-store");
}
#[tokio::test]
async fn code_challenge_is_bound_to_browser() {
    use sha2::{Digest, Sha256};
    let s = Arc::new(server());
    let (status, h, data) = call(
        &s,
        Method::POST,
        "/v1/auth/oauth/start",
        &[("origin", ORIGIN_URL)],
        json!({"provider":"azure"}),
    )
    .await;
    assert_eq!(status, 200);
    let cookie = h[SET_COOKIE].to_str().unwrap();
    assert!(
        cookie.contains("HttpOnly")
            && cookie.contains("Secure")
            && cookie.contains("SameSite=strict")
    );
    let verifier = cookie.split(';').next().unwrap().split_once('=').unwrap().1;
    assert!(!data.contains(verifier));
    let url = Url::parse(parse(&data)["url"].as_str().unwrap()).unwrap();
    let params: HashMap<_, _> = url.query_pairs().collect();
    assert_eq!(
        params["code_challenge"],
        URL_SAFE_NO_PAD.encode(Sha256::digest(verifier.as_bytes()))
    );
    assert_eq!(params["redirect_to"], format!("{ORIGIN_URL}/login"));
    assert_eq!(
        call(
            &s,
            Method::POST,
            "/v1/native-auth/oauth/start",
            &[],
            json!({"provider":"google"})
        )
        .await
        .0,
        400
    )
}

#[tokio::test]
async fn verify_login_and_isolate_native_tokens() {
    let mut s = server();
    let user = Uuid::new_v4();
    let token = Arc::new(Mutex::new(String::new()));
    let saved = token.clone();
    let t = token.clone();
    let issued = token.clone();
    let provider=Router::new().route("/user",get(move|h:HeaderMap|async move{
 assert_eq!(header(&h,"authorization"),format!("Bearer {}",t.lock().unwrap()));
 Json(json!({"id":user}))
 })).route("/token",post(move|h:HeaderMap|async move{
 assert!(!h.contains_key(COOKIE));
 Json(json!({"access_token":issued.lock().unwrap().clone(),"refresh_token":"private-refresh","expires_in":600}))
 }));
    s.issuer = mock(provider).await.as_str().trim_end_matches('/').into();
    let now = chrono::Utc::now().timestamp();
    let claims = json!({"iat":now,"exp":now+600,"sub":user,"session_id":Uuid::new_v4(),"iss":s.issuer,"role":"authenticated","aud":"authenticated"});
    let encode = |claims: &V| {
        jsonwebtoken::encode(
            &jsonwebtoken::Header::default(),
            claims,
            &jsonwebtoken::EncodingKey::from_secret(&[5; 32]),
        )
        .unwrap()
    };
    let token = encode(&claims);
    *saved.lock().unwrap() = token.clone();
    let s = Arc::new(s);
    let input = json!({"email":"user@example.org","password":"sample"});
    let (status, h, web) = call(
        &s,
        Method::POST,
        "/v1/auth/login",
        &[("origin", ORIGIN_URL)],
        input.clone(),
    )
    .await;
    assert_eq!(status, 200, "{web}");
    assert_eq!(parse(&web)["user"]["id"], user.to_string());
    assert_eq!(h.get_all(SET_COOKIE).iter().count(), 2);
    assert!(!web.contains("private-refresh") && !web.contains(&token));
    let (status, h, native) = call(&s, Method::POST, "/v1/native-auth/login", &[], input).await;
    assert_eq!(status, 200);
    assert!(!h.contains_key(SET_COOKIE));
    assert_eq!(parse(&native)["accessToken"], token);
    for (field, value) in [
        ("sub", json!("bad")),
        ("role", json!("service_role")),
        ("exp", json!(now - 100)),
        ("is_anonymous", json!(true)),
        ("aud", json!("other")),
        ("iss", json!("other")),
        ("iat", json!(now + 600)),
    ] {
        let mut invalid = claims.clone();
        invalid[field] = value;
        assert!(matches!(
            s.verify(&encode(&invalid)).await,
            Err(Error(401, _))
        ));
    }
}
async fn canvas_provider(uri: axum::http::Uri, h: HeaderMap) -> Response {
    assert_eq!(header(&h, "authorization"), "Bearer private");
    let data = match uri.path().rsplit('/').next().unwrap() {
        "profile" => json!({"id":7,"name":"Student","email":"hidden"}),
        "courses" => json!([{"id":10,"name":"Science","course_code":"SCI"}]),
        "assignments" => {
            json!([{"id": 1, "name": "Homework", "description": "<p>Read chapter 2.</p><script>nope()</script><ul><li>Do Q1</li></ul>", "due_at": "2026-12-20T12:00:00-06:00", "submission": {"workflow_state": "unsubmitted", "missing": true}}, {"id": 2, "name": "Graded quiz", "submission_types": ["online_quiz"], "quiz_id": 20, "due_at": "2026-12-21T12:00:00Z", "submission": {"workflow_state": "graded"}}, {"id": 3, "name": "Graded discussion", "submission_types": ["discussion_topic"], "discussion_topic": {"id": 30}, "submission": {"excused": true}}, {"id": 4, "name": "New Quiz", "submission_types": ["external_tool"], "is_quiz_assignment": true, "submission": {"workflow_state": "pending_review"}}, {"id": 5, "name": "Hidden", "published": false}])
        }
        "quizzes" => {
            json!([{"id": 20, "title": "Graded quiz", "assignment_id": 2, "description": "<p>Quiz instructions</p>"}, {"id": 21, "title": "Practice quiz", "description": "<p>Practice</p>"}])
        }
        "submissions" => {
            json!({"quiz_submissions": [{"user_id": 7, "workflow_state": "complete"}, {"user_id": 99, "workflow_state": "complete", "score": 100}]})
        }
        "discussion_topics" => {
            json!([{"id": 30, "assignment_id": 3, "title": "Graded discussion", "message": "<p>Discussion prompt</p>"}, {"id": 31, "title": "Discussion", "message": "<p>Introduce yourself.</p>"}, {"id": 32, "title": "Announcement", "is_announcement": true}])
        }
        _ => return StatusCode::NOT_FOUND.into_response(),
    };
    Json(data).into_response()
}
#[tokio::test]
async fn remembered_import_and_stream() {
    let mut s = server();
    s.canvas_test_url = Some(mock(Router::new().fallback(canvas_provider)).await);
    let s = Arc::new(s);
    let mut input = json!({"site":"canvas.test.edu","token":"private","expectedAccountId":"7","courseIds":["10"],"remember":true});
    let (status, h, data) = call(
        &s,
        Method::POST,
        PERSONAL,
        &[("origin", ORIGIN_URL)],
        input.clone(),
    )
    .await;
    assert_eq!(status, 200, "{data}");
    assert!(!data.contains("private") && !data.contains("hidden"));
    let v = parse(&data);
    assert_eq!(v["assignments"].as_array().unwrap().len(), 6);
    assert_eq!(v["assignments"][0]["submissionStatus"], "missing");
    assert_eq!(v["assignments"][1]["instructions"], "Quiz instructions");
    assert_eq!(
        v["assignments"][1]["sourceIds"].as_array().unwrap().len(),
        2
    );
    let saved = h[SET_COOKIE].to_str().unwrap().split(';').next().unwrap();
    assert!(!saved.contains("private"));
    input.as_object_mut().unwrap().remove("token");
    input["remember"] = json!(false);
    input["refreshExisting"] = json!(true);
    let h = [
        ("origin", ORIGIN_URL),
        ("accept", "application/x-ndjson"),
        ("cookie", saved),
    ];
    let (status, _, data) = call(&s, Method::POST, PERSONAL, &h, input.clone()).await;
    assert_eq!(status, 200, "{data}");
    let events: Vec<_> = data.lines().map(parse).collect();
    assert_eq!(events[0]["type"], "course");
    assert_eq!(events[0]["total"], 1);
    assert_eq!(events[1]["type"], "complete");
    assert_eq!(events[1]["count"], 6);
    assert_eq!(events[1]["snapshot"]["assignments"], json!([]));
    input["expectedAccountId"] = json!("9");
    assert_eq!(call(&s, Method::POST, PERSONAL, &h, input).await.0, 401);
}
#[tokio::test]
async fn canvas_rejects_bad_inputs_and_cross_host_pages() {
    let mut s = server();
    s.canvas_test_url = Some(
        mock(Router::new().fallback(|uri: axum::http::Uri| async move {
            if uri.path().ends_with("profile") {
                return Json(json!({"id":7})).into_response();
            }
            (
                [(LINK, "<https://other.example/api/v1/courses>; rel=\"next\"")],
                Json(json!([])),
            )
                .into_response()
        }))
        .await,
    );
    let s = Arc::new(s);
    for (site, token, code) in [
        ("http://canvas.test.edu", "private", 400),
        ("canvas.test.edu@evil.com", "private", 400),
        ("canvas.test.edu", "private token", 422),
        ("canvas.test.edu", "private", 502),
    ] {
        let (status, _, data) = call(
            &s,
            Method::POST,
            PERSONAL,
            &[],
            json!({"site":site,"token":token}),
        )
        .await;
        assert_eq!(status, code, "{data}");
        assert!(!data.contains("private"));
        if code == 502 {
            assert_eq!(parse(&data)["code"], "CANVAS_PAGINATION")
        }
    }
}

#[tokio::test]
async fn preflight_is_restricted_and_all_documented_routes_resolve() {
    let server = Arc::new(server());
    for (origin, status) in [(ORIGIN_URL, 200), ("https://untrusted.example", 400)] {
        let (code, headers, _) = call(
            &server,
            Method::OPTIONS,
            "/v1/me",
            &[
                ("origin", origin),
                ("access-control-request-method", "GET"),
                ("access-control-request-headers", "authorization"),
            ],
            V::Null,
        )
        .await;
        assert_eq!(code, status);
        if status == 200 {
            assert_eq!(headers[ACCESS_CONTROL_ALLOW_ORIGIN], origin);
        }
    }
    let spec: V = serde_json::from_str(include_str!("../openapi.json")).unwrap();
    let parameters = regex::Regex::new(r"\{[^}]+\}").unwrap();
    for (url, methods) in spec["paths"].as_object().unwrap() {
        let path = parameters.replace_all(url, "00000000-0000-0000-0000-000000000000");
        for verb in methods.as_object().unwrap().keys() {
            let method = verb.to_uppercase().parse::<Method>().unwrap();
            let (status, _, _) = call(&server, method, &path, &[], V::Null).await;
            assert!(!matches!(status, 404 | 405), "{url} {verb}");
        }
    }
}
#[tokio::test]
async fn course_access_and_throttling() {
    let mut s = server();
    s.canvas_test_url=Some(mock(Router::new().fallback(|uri:axum::http::Uri|async move{
 match uri.path().rsplit('/').next(){
 Some("profile")=>Json(json!({"id":7})).into_response(),
 Some("courses")=>Json(json!([{"id":10,"name":"Science","course_code":"SCI"}])).into_response(),
 Some("assignments")=>Json(json!([{"id":1,"name":"Graded quiz","quiz_id":20,"submission":{"workflow_state":"graded"}}])).into_response(),
 Some("quizzes")=>StatusCode::FORBIDDEN.into_response(),
 Some("discussion_topics")=>Json(json!([])).into_response(),
 Some("items")=>Json(json!([{"course_id":10,"plannable_type":"quiz","plannable_id":20,"plannable":{"assignment_id":1,"title":"Graded"}},
 {"course_id":10,"plannable_type":"quiz","plannable_id":21,"plannable":{"title":"Study"},"submissions":{"submitted":true}},
 {"course_id":11,"plannable_type":"quiz","plannable_id":22,"plannable":{"title":"Wrong course"}}])).into_response(),
 _=>StatusCode::NOT_FOUND.into_response()
 }
 })).await);
    let mut data = json!({"site":"canvas.test.edu","token":"private","expectedAccountId":"7","courseIds":["10"]});
    let server = Arc::new(s);
    let (status, _, body) = call(&server, Method::POST, PERSONAL, &[], data.clone()).await;
    assert_eq!(status, 200, "{body}");
    let result = parse(&body);
    assert_eq!(result["assignments"].as_array().unwrap().len(), 2);
    assert_eq!(result["assignments"][1]["submissionStatus"], "submitted");
    assert_eq!(result["warnings"].as_array().unwrap().len(), 1);
    data["expectedAccountId"] = json!("8");
    let (status, _, body) = call(&server, Method::POST, PERSONAL, &[], data.clone()).await;
    assert_eq!(status, 409);
    assert_eq!(parse(&body)["code"], "CANVAS_ACCOUNT_MISMATCH");
    let mut s = Arc::try_unwrap(server).ok().unwrap();
    s.canvas_test_url = Some(
        mock(
            Router::new()
                .fallback(|| async { (StatusCode::TOO_MANY_REQUESTS, [(RETRY_AFTER, "60")]) }),
        )
        .await,
    );
    let (status, h, _) = call(&Arc::new(s), Method::POST, PERSONAL, &[], data).await;
    assert_eq!(status, 429);
    assert_eq!(h[RETRY_AFTER], "60");
}

#[tokio::test]
async fn legacy_tokens_must_be_confirmed_by_provider() {
    let mut s = server();

    let signing = jsonwebtoken::EncodingKey::from_secret(&[3u8; 32]);
    let jwks = Router::new().route(
        "/user",
        get(move || async move { Json(json!({"id":Uuid::new_v4()})) }),
    );
    s.issuer = mock(jwks).await.as_str().trim_end_matches('/').to_owned();
    let now = chrono::Utc::now().timestamp();
    let claims = json!({"iss":s.issuer,"iat":now,"exp":now+100,"sub":Uuid::new_v4(),"role":"authenticated","session_id":Uuid::new_v4(),"aud":"authenticated"});
    let h = jsonwebtoken::Header {
        kid: Some("test".into()),
        ..Default::default()
    };
    let token = jsonwebtoken::encode(&h, &claims, &signing).unwrap();
    assert!(matches!(s.verify(&token).await, Err(Error(401, _))));
}

#[tokio::test]
async fn plans_only_send_redacted_assignment_fields() {
    let mut s = server();
    let id = Uuid::new_v4();
    s.issuer =
        mock(Router::new().route("/user", get(move || async move { Json(json!({"id":id})) })))
            .await
            .as_str()
            .trim_end_matches('/')
            .to_owned();
    let now = chrono::Utc::now().timestamp();
    let claims = json!({"iss":s.issuer,"iat":now,"exp":now+100,"sub":id,"role":"authenticated","session_id":Uuid::new_v4(),"aud":"authenticated"});
    let token = jsonwebtoken::encode(
        &jsonwebtoken::Header::default(),
        &claims,
        &jsonwebtoken::EncodingKey::from_secret(&[1u8; 32]),
    )
    .unwrap();
    s.ai_key = "demo".into();
    s.ai_url=mock(Router::new().fallback(|headers:HeaderMap,Json(v):Json<V>|async move{
 assert_eq!(headers[AUTHORIZATION],"Bearer demo");
 assert!(!headers.contains_key(COOKIE));
 assert_eq!(v["response_format"]["type"],"json_schema");
 assert_eq!(parse(v["messages"][1]["content"].as_str().unwrap()),json!({"title":"Lab","instructions":"Check code. [redacted] [redacted]"}));
 let data=json!({"guide":{"summary":"Test","complexity":2,"rationale":"Short","concepts":["Tests"],"example":"Other","missing":[]},"steps":[{"title":"Check","minutes":1,"evidence":"Check code."}]});
 Json(json!({"choices":[{"message":{"content":data.to_string()}}]}))
 })).await.into();
    let server = Arc::new(s);
    let input = json!({"title":"Lab","instructions":"Check code. https://private.example user@private.test"});
    let heads = [("origin", ORIGIN_URL)];
    let web = "/v1/auth/assignment-plan";
    assert_eq!(
        call(&server, Method::POST, web, &heads, input.clone())
            .await
            .0,
        401
    );
    let mut extra = input.clone();
    extra["course"] = json!("secret");
    let (status, _, data) = call(&server, Method::POST, web, &heads, extra).await;
    assert_eq!(status, 422);
    assert!(!data.contains("secret"));
    for _ in 0..20 {
        let (status, _, data) = call(
            &server,
            Method::POST,
            "/v1/native-auth/assignment-plan",
            &[("authorization", &format!("Bearer {token}"))],
            input.clone(),
        )
        .await;
        assert_eq!(status, 200, "{data}");
    }
    assert_eq!(
        call(
            &server,
            Method::POST,
            "/v1/native-auth/assignment-plan",
            &[("authorization", &format!("Bearer {token}"))],
            input
        )
        .await
        .0,
        429
    )
}

#[tokio::test]
async fn verify_asymmetric_keys_and_cache_provider_requests() {
    use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
    use p256::{
        SecretKey,
        pkcs8::{EncodePrivateKey, LineEnding},
    };
    let private = SecretKey::random(&mut rand::rngs::OsRng);
    let point = p256::EncodedPoint::from(private.public_key());
    let public = json!({"keys":[{"kty":"EC","kid":"local","use":"sig","crv":"P-256","alg":"ES256","x":URL_SAFE_NO_PAD.encode(point.x().unwrap()),"y":URL_SAFE_NO_PAD.encode(point.y().unwrap())}]});
    let pem = private.to_pkcs8_pem(LineEnding::LF).unwrap();
    let signing = jsonwebtoken::EncodingKey::from_ec_pem(pem.as_bytes()).unwrap();
    let mut s = server();
    let count = Arc::new(std::sync::atomic::AtomicUsize::new(0));
    let calls = count.clone();
    let routes = Router::new().route(
        "/.well-known/jwks.json",
        get(move || {
            let public = public.clone();
            calls.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
            async move { Json(public) }
        }),
    );
    s.issuer = mock(routes).await.as_str().trim_end_matches('/').to_owned();
    let now = chrono::Utc::now().timestamp();
    let mut claims = json!({"iss":s.issuer,"iat":now,"exp":now+600,"sub":Uuid::new_v4(),"session_id":Uuid::new_v4(),"aud":"authenticated","role":"authenticated"});
    let sign = |id: &str, body: &V| {
        let mut h = jsonwebtoken::Header::new(jsonwebtoken::Algorithm::ES256);
        h.kid = Some(id.into());
        jsonwebtoken::encode(&h, body, &signing).unwrap()
    };
    for _ in 0..2 {
        claims["sub"] = json!(Uuid::new_v4());
        assert_eq!(
            s.verify(&sign("local", &claims)).await.unwrap()["id"],
            claims["sub"]
        );
    }
    assert!(matches!(
        s.verify(&sign("unknown", &claims)).await,
        Err(Error(401, _))
    ));
    claims["exp"] = json!(now - 1);
    assert!(matches!(
        s.verify(&sign("local", &claims)).await,
        Err(Error(401, _))
    ));
    assert_eq!(count.load(std::sync::atomic::Ordering::Relaxed), 1);
}

#[tokio::test]
async fn partial_refresh_ends_in_error_after_completed_course() {
    let mut s = server();
    let saved = s.connection.as_ref().unwrap().encrypt(
        json!({"host":"canvas.test.edu","origin":ORIGIN_URL,"accountId":"7","token":"private"})
            .to_string()
            .as_bytes(),
    );
    s.canvas_test_url = Some(
        mock(
            Router::new().fallback(|uri: axum::http::Uri, h: HeaderMap| async move {
                if uri.path().ends_with("/courses") {
                    return Json(json!([{"id":10,"name":"CS"},{"id":11,"name":"Art"}]))
                        .into_response();
                }
                if uri.path().contains("/courses/11/") {
                    tokio::time::sleep(Duration::from_millis(75)).await;
                    return StatusCode::BAD_GATEWAY.into_response();
                }
                canvas_provider(uri, h).await
            }),
        )
        .await,
    );
    let input = json!({"site":"canvas.test.edu","expectedAccountId":"7","courseIds":["10","11"],"refreshExisting":true});
    let cookie = format!("pace_canvas_connection={saved}");
    let (_, _, data) = call(
        &Arc::new(s),
        Method::POST,
        PERSONAL,
        &[
            ("origin", ORIGIN_URL),
            ("cookie", &cookie),
            ("accept", "application/x-ndjson"),
        ],
        input,
    )
    .await;
    let events: Vec<_> = data.lines().map(parse).collect();
    assert_eq!(events.len(), 2, "{data}");
    assert_eq!(events[0]["courseId"], "10");
    assert_eq!(events[1]["type"], "error");
    assert_eq!(events[1]["status"], 502);
}

#[tokio::test]
async fn cors_does_not_authorize_a_native_client_from_the_web() {
    let s = Arc::new(server());
    let (status, _, data) = call(
        &s,
        Method::POST,
        "/v1/native-auth/assignment-plan",
        &[("origin", ORIGIN_URL)],
        json!({"title":"Lab","instructions":""}),
    )
    .await;
    assert_eq!(status, 403);
    assert!(!data.contains("Lab"));
    let (status, h, _) = call(
        &s,
        Method::POST,
        "/v1/auth/session",
        &[("origin", ORIGIN_URL)],
        json!({}),
    )
    .await;
    assert_eq!(status, 200);
    assert_eq!(h[ACCESS_CONTROL_ALLOW_ORIGIN], ORIGIN_URL);
    assert_eq!(h[ACCESS_CONTROL_ALLOW_CREDENTIALS], "true");
}

#[tokio::test]
async fn preview_off_blocks_import_and_invalid_inputs_are_private() {
    let mut s = server();
    s.preview = false;
    let s = Arc::new(s);
    assert_eq!(
        parse(&call(&s, Method::GET, PERSONAL, &[], V::Null).await.2),
        json!({"enabled":false})
    );
    let input = json!({"site":"canvas.test.edu","token":"test-only"});
    assert_eq!(call(&s, Method::POST, PERSONAL, &[], input).await.0, 403);
    let s = Arc::new(server());
    for fields in [
        json!({"courseIds":["1","1"]}),
        json!({"courseIds":[]}),
        json!({"courseIds":["01"]}),
        json!({"expectedAccountId":"-1"}),
        json!({"token":"bad token"}),
        json!({"other":true}),
    ] {
        let mut v = json!({"site":"canvas.test.edu","token":"test-only"});
        v.as_object_mut()
            .unwrap()
            .extend(fields.as_object().unwrap().clone());
        let (code, _, detail) = call(&s, Method::POST, PERSONAL, &[], v).await;
        assert_eq!(code, 422);
        assert!(!detail.contains("test-only"));
    }
}
#[tokio::test]
async fn session_refresh_and_logout_use_local_scope() {
    let mut s = server();
    let owner = Uuid::new_v4();
    let issued = Arc::new(Mutex::new(String::new()));
    let shared = issued.clone();
    let provider=Router::new()
 .route("/user",get(move||async move{Json(json!({"id":owner}))}))
 .route("/token",post(move|uri:axum::http::Uri,Json(input):Json<V>|async move{
 assert_eq!(uri.query(),Some("grant_type=refresh_token"));
 assert_eq!(input["refresh_token"],"current");
 Json(json!({"access_token":shared.lock().unwrap().clone(),"refresh_token":"new","expires_in":600}))
 }))
 .route("/logout",post(|uri:axum::http::Uri,h:HeaderMap|async move{
 assert_eq!(uri.query(),Some("scope=local"));
 assert!(header(&h,"authorization").starts_with("Bearer "));
 StatusCode::NO_CONTENT
 }));
    s.issuer = mock(provider).await.as_str().trim_end_matches('/').into();
    let now = chrono::Utc::now().timestamp();
    let claims = json!({"iss":s.issuer,"iat":now,"exp":now+300,"sub":owner,"session_id":Uuid::new_v4(),"role":"authenticated","aud":"authenticated"});
    let token = jsonwebtoken::encode(
        &jsonwebtoken::Header::default(),
        &claims,
        &jsonwebtoken::EncodingKey::from_secret(&[3u8; 32]),
    )
    .unwrap();
    *issued.lock().unwrap() = token.clone();
    let server = Arc::new(s);
    let (status, h, data) = call(
        &server,
        Method::POST,
        "/v1/auth/session",
        &[
            ("origin", ORIGIN_URL),
            ("cookie", "pace_auth_refresh=current"),
        ],
        json!({}),
    )
    .await;
    assert_eq!(status, 200, "{data}");
    assert_eq!(parse(&data)["user"]["id"], owner.to_string());
    assert!(!data.contains(&token));
    let cookies = h
        .get_all(SET_COOKIE)
        .iter()
        .map(|v| v.to_str().unwrap().split(';').next().unwrap())
        .collect::<Vec<_>>()
        .join("; ");
    let (status, h, data) = call(
        &server,
        Method::POST,
        "/v1/auth/logout",
        &[("origin", ORIGIN_URL), ("cookie", &cookies)],
        json!({}),
    )
    .await;
    assert_eq!(status, 200);
    assert_eq!(parse(&data)["signedOut"], true);
    assert!(
        h.get_all(SET_COOKIE)
            .iter()
            .all(|v| v.to_str().unwrap().contains("Max-Age=0"))
    );
}

// Exercise the complete HTTP boundary with reproducible provider latency.
#[tokio::test]
#[ignore = "synthetic latency benchmark"]
async fn benchmark_canvas() {
    let count = number("PACE_BENCH_COURSES", 100);
    let delay = number("PACE_BENCH_DELAY_MS", 5000);
    let runs = number("PACE_BENCH_RUNS", 30);
    let quota = setting("PACE_BENCH_REMAINING");
    let courses: Vec<_> = (1..=count)
        .map(|id| json!({"id":id,"name":format!("Course {id}")}))
        .collect();
    let ids: Vec<_> = (1..=count).map(|id| id.to_string()).collect();
    let mut s = server();
    s.max = number("PACE_CANVAS_MAX_CONCURRENCY", 4) as usize;
    s.canvas_test_url = Some(
        mock(
            Router::new().fallback(move |uri: axum::http::Uri, h: HeaderMap| {
                let courses = courses.clone();
                let quota = quota.clone();
                async move {
                    tokio::time::sleep(Duration::from_millis(delay as u64)).await;
                    let mut res = if uri.path().ends_with("/courses") {
                        Json(courses).into_response()
                    } else {
                        canvas_provider(uri, h).await
                    };
                    if !quota.is_empty() {
                        res.headers_mut()
                            .insert("x-rate-limit-remaining", quota.parse().unwrap());
                    }
                    res
                }
            }),
        )
        .await,
    );
    let site = "canvas.test.edu";
    let secret = s.connection.as_ref().unwrap().encrypt(
        json!({"host":site,"origin":ORIGIN_URL,"accountId":"7","token":"private"})
            .to_string()
            .as_bytes(),
    );
    let cookie = format!("pace_canvas_connection={secret}");
    let input = json!({"site":site,"expectedAccountId":"7","courseIds":ids,"refreshExisting":true});
    let s = Arc::new(s);
    let mut totals = vec![];
    let mut firsts = vec![];
    for _ in 0..runs {
        let start = Instant::now();
        let req = Request::post(PERSONAL)
            .header(CONTENT_TYPE, "application/json")
            .header(ORIGIN, ORIGIN_URL)
            .header(COOKIE, &cookie)
            .header(ACCEPT, "application/x-ndjson")
            .body(Body::from(input.to_string()))
            .unwrap();
        let response = router(s.clone()).oneshot(req).await.unwrap();
        let mut stream = response.into_body().into_data_stream();
        let first = stream.next().await.unwrap().unwrap();
        assert_eq!(
            parse(std::str::from_utf8(&first).unwrap())["type"],
            "course"
        );
        firsts.push(start.elapsed().as_millis());
        let mut last = V::Null;
        while let Some(line) = stream.next().await {
            last = parse(std::str::from_utf8(&line.unwrap()).unwrap());
        }
        assert_eq!(last["count"], count * 6);
        totals.push(start.elapsed().as_millis());
    }
    firsts.sort();
    totals.sort();
    let middle = runs as usize / 2;
    println!(
        "courses={count} concurrency={} first_course_ms={} full_snapshot_ms={}",
        s.max, firsts[middle], totals[middle]
    );
}
