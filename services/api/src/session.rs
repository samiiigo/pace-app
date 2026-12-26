use super::*;
use auth::offline;
use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
use sha2::{Digest, Sha256};
const ACCESS: &str = "pace_auth_access";
const REFRESH: &str = "pace_auth_refresh";
const PKCE: &str = "pace_auth_pkce";

struct Session<'a> {
    s: &'a Server,
    native: bool,
    origin: &'a str,
}
struct Provider {
    status: u16,
    data: V,
}
impl Provider {
    fn ok(&self) -> bool {
        self.status < 300
    }
}
impl Session<'_> {
    fn cookie(&self, r: &mut Response, key: &str, val: &str, age: u64) {
        if !self.native {
            set_cookie(
                r,
                key,
                val,
                age,
                "/v1/auth",
                self.origin.starts_with("https://"),
            )
        }
    }
    fn clear(&self, data: V) -> Response {
        let mut r = reply(200, data);
        for key in [ACCESS, REFRESH, PKCE] {
            self.cookie(&mut r, key, "", 0)
        }
        r
    }
    async fn provider(&self, path: &str, body: V, token: &str) -> Result<Provider> {
        let method = if path == "/user" {
            Method::PUT
        } else {
            Method::POST
        };
        let mut req = self
            .s
            .http
            .request(method, format!("{}{path}", self.s.issuer))
            .header("apikey", &self.s.key);
        if !token.is_empty() {
            req = req.bearer_auth(token)
        }
        if !body.is_null() {
            req = req.json(&body)
        }
        let res = req.send().await.map_err(|_| offline())?;
        let status = res.status().as_u16();
        match status {
            429 => return Err(Error(429, "Too many attempts. Please wait and try again.")),
            300..400 | 500.. => return Err(offline()),
            _ => (),
        }
        let data = res.json().await.unwrap_or(V::Null);
        Ok(Provider { status, data })
    }
    async fn issue(&self, p: &V) -> Result<Response> {
        let safe = |key: &str| {
            p[key]
                .as_str()
                .filter(|t| {
                    !t.is_empty()
                        && t.len() <= 3500
                        && t.bytes()
                            .all(|c| c.is_ascii_graphic() && !b";,\"\\ ".contains(&c))
                })
                .ok_or_else(offline)
        };
        let access = safe("access_token")?;
        let refresh = safe("refresh_token")?;
        let expires = p["expires_in"]
            .as_u64()
            .filter(|e| (1..=86400).contains(e))
            .ok_or_else(offline)?;
        let user = self.s.verify(access).await?;
        let mut data = json!({"user":user,"expiresIn":expires});
        if self.native {
            data["accessToken"] = json!(access);
            data["refreshToken"] = json!(refresh)
        }
        let mut r = reply(200, data);
        self.cookie(&mut r, ACCESS, access, expires);
        self.cookie(&mut r, REFRESH, refresh, 2592000);
        Ok(r)
    }
    async fn restore(&self, logout: bool, access: &str, refresh: &str) -> Result<Response> {
        if self.native && !logout && (access.is_empty() || refresh.is_empty()) {
            return Ok(reply(200, json!({"user":null})));
        }
        let mut valid = None;
        if !access.is_empty() {
            match self.s.verify(access).await {
                Ok(user) if !logout => return Ok(reply(200, json!({"user":user}))),
                Ok(_) => valid = Some(access.to_owned()),
                Err(Error(401, _)) => (),
                Err(e) => return Err(e),
            }
        }
        if valid.is_none() && !refresh.is_empty() && refresh.len() <= 3500 {
            let res = self
                .provider(
                    "/token?grant_type=refresh_token",
                    json!({"refresh_token":refresh}),
                    "",
                )
                .await?;
            if res.ok() {
                if !logout {
                    return self.issue(&res.data).await;
                }
                valid = Some(
                    res.data["access_token"]
                        .as_str()
                        .ok_or_else(offline)?
                        .to_owned(),
                );
            }
        }
        if let Some(token) = valid {
            let r = self
                .provider("/logout?scope=local", V::Null, &token)
                .await?;
            if !r.ok() && !matches!(r.status, 401 | 403) {
                return Err(offline());
            }
        }
        Ok(self.clear(if logout {
            json!({"signedOut":true})
        } else {
            json!({"user":null})
        }))
    }
    async fn oauth(&self, start: bool, input: &V, h: &HeaderMap) -> Result<Response> {
        let bad = Error(422, "Check your email, password and verification code.");
        if start {
            let provider = input["provider"]
                .as_str()
                .filter(|p| matches!(*p, "google" | "azure"))
                .ok_or(bad)?;
            let verifier = URL_SAFE_NO_PAD.encode(rand::random::<[u8; 32]>());
            let mut challenge = URL_SAFE_NO_PAD.encode(Sha256::digest(verifier.as_bytes()));
            let mut redirect = format!("{}/login", self.origin);
            if self.native {
                redirect = "app.pace.planner://auth/callback".into();
                challenge = input["challenge"]
                    .as_str()
                    .ok_or(Error(400, "PKCE challenge is required."))?
                    .to_owned();
                if !regex::Regex::new("^[a-zA-Z0-9_-]{43}$")
                    .unwrap()
                    .is_match(&challenge)
                {
                    return Err(bad);
                }
            }
            let mut url =
                Url::parse(&format!("{}/authorize", self.s.issuer)).map_err(|_| offline())?;
            url.query_pairs_mut().extend_pairs([
                ("provider", provider),
                ("redirect_to", &redirect),
                ("code_challenge", &challenge),
                ("code_challenge_method", "s256"),
            ]);
            if provider == "azure" {
                url.query_pairs_mut().append_pair("scopes", "email");
            }
            let mut r = reply(200, json!({"url":url.as_str()}));
            self.cookie(&mut r, PKCE, &verifier, 600);
            return Ok(r);
        }
        let verifier = if self.native {
            input["verifier"].as_str().unwrap_or("")
        } else {
            cookie(h, PKCE)
        };
        if !regex::Regex::new(r"^[A-Za-z0-9._~-]{43,128}$")
            .unwrap()
            .is_match(verifier)
        {
            return Err(Error(400, "Sign-in expired. Start again."));
        }
        let code = input["code"]
            .as_str()
            .filter(|s| (1..=1024).contains(&s.len()))
            .ok_or(bad)?;
        let result = self
            .provider(
                "/token?grant_type=pkce",
                json!({"auth_code":code,"code_verifier":verifier}),
                "",
            )
            .await?;
        let mut r = if result.ok() {
            self.issue(&result.data).await?
        } else {
            reply(
                400,
                json!({"detail":"Could not complete sign-in. Start again."}),
            )
        };
        self.cookie(&mut r, PKCE, "", 0);
        Ok(r)
    }
    async fn email(&self, action: &str, v: &V) -> Result<Response> {
        let bad = Error(422, "Check your email, password and verification code.");
        static EMAIL: std::sync::LazyLock<regex::Regex> =
            std::sync::LazyLock::new(|| regex::Regex::new(r"^[^\s@]+@[^\s@]+\.[^\s@]+$").unwrap());
        let email = v["email"]
            .as_str()
            .filter(|e| e.chars().count() <= 254 && EMAIL.is_match(e))
            .ok_or(bad)?;
        let password = v["password"].as_str().unwrap_or("");
        let code = v["code"].as_str().unwrap_or("");
        if matches!(action, "login" | "signup" | "reset")
            && !((if action == "login" { 1 } else { 8 })..=256).contains(&password.chars().count())
        {
            return Err(bad);
        }
        if matches!(action, "verify" | "reset") && !(6..=10).contains(&code.chars().count()) {
            return Err(bad);
        }
        let (path, body) = match action {
            "login" => (
                "/token?grant_type=password",
                json!({"email":email,"password":password}),
            ),
            "signup" => ("/signup", json!({"email":email,"password":password})),
            "verify" | "reset" => (
                "/verify",
                json!({"email":email,"token":code,"type":if action=="verify"{"email"}else{"recovery"}}),
            ),
            "resend" => ("/resend", json!({"email":email,"type":"signup"})),
            "recover" => ("/recover", json!({"email":email})),
            _ => return Err(Error(404, "Not Found")),
        };
        let p = self.provider(path, body, "").await?;
        let reason = p.data["error_code"].as_str().unwrap_or("");
        match action {
            "resend" | "recover" => Ok(reply(200, json!({"sent":true}))),
            "login" if !p.ok() => {
                if !p.data.is_object() {
                    return Err(offline());
                }
                if reason == "email_not_confirmed" {
                    return Ok(reply(
                        403,
                        json!({"detail":"Verify your email before signing in.","code":"EMAIL_UNCONFIRMED"}),
                    ));
                }
                Err(Error(401, "Incorrect email or password."))
            }
            "signup" => {
                if !p.data.is_object() {
                    return Err(offline());
                }
                if !p.ok() {
                    match reason {
                        "weak_password" => return Err(Error(400, "Choose a stronger password.")),
                        "user_already_exists" | "email_exists" => (),
                        _ => {
                            return Err(Error(
                                400,
                                "Unable to create an account. Check your details and try again.",
                            ));
                        }
                    }
                } else if p.data["access_token"].is_string() {
                    return self.issue(&p.data).await;
                }
                Ok(reply(200, json!({"verificationRequired":true})))
            }
            "verify" if !p.ok() => Err(Error(
                400,
                "That code is invalid or expired. Request another code.",
            )),
            "reset" => {
                if !p.ok() {
                    return Err(Error(
                        400,
                        "That recovery code is invalid or expired. Request another code.",
                    ));
                }
                let token = p.data["access_token"].as_str().ok_or_else(offline)?;
                self.s.verify(token).await?;
                let updated = self
                    .provider("/user", json!({"password":password}), token)
                    .await;
                self.provider("/logout?scope=local", V::Null, token).await?;
                if !updated?.ok() {
                    return Err(Error(
                        400,
                        "Unable to update password. Request a new code and choose a stronger password.",
                    ));
                }
                Ok(self.clear(json!({"reset":true})))
            }
            _ => self.issue(&p.data).await,
        }
    }
}
pub async fn handle(
    State(s): State<App>,
    Path(action): Path<String>,
    uri: axum::http::Uri,
    ConnectInfo(peer): ConnectInfo<SocketAddr>,
    h: HeaderMap,
    bytes: axum::body::Bytes,
) -> Result<Response> {
    let native = uri.path().starts_with("/v1/native-auth/");
    let origin = header(&h, "origin");
    if native {
        if h.contains_key(ORIGIN)
            || header(&h, "content-type").split(';').next() != Some("application/json")
        {
            return Err(Error(403, "Use the native Pace client"));
        }
    } else if !s.approved(&h) {
        return Err(Error(403, "This web origin is not approved"));
    }
    let session = Session {
        s: &s,
        native,
        origin,
    };
    if bytes.len() > 100_000 {
        return Err(Error(413, "Request too large"));
    }
    if !native
        && !bytes.is_empty()
        && h.contains_key(CONTENT_TYPE)
        && !header(&h, "content-type")
            .split(';')
            .next()
            .is_some_and(|v| v.trim().eq_ignore_ascii_case("application/json"))
    {
        return Err(Error(422, "Send JSON from Pace."));
    }

    let bad = Error(422, "Check your email, password and verification code.");
    if !matches!(
        action.as_str(),
        "login"
            | "signup"
            | "verify"
            | "resend"
            | "recover"
            | "reset"
            | "oauth/start"
            | "oauth/finish"
            | "session"
            | "logout"
            | "assignment-plan"
    ) {
        return Err(Error(404, "Not Found"));
    }
    let optional = matches!(action.as_str(), "session" | "logout");
    let input = if optional && bytes.is_empty() {
        V::Null
    } else {
        serde_json::from_slice(&bytes).map_err(|_| {
            if action == "assignment-plan" {
                Error(
                    422,
                    "Use a title up to 500 characters and instructions up to 12,000 characters.",
                )
            } else {
                bad
            }
        })?
    };
    let access = if native {
        header(&h, "authorization")
            .split_once(' ')
            .filter(|(scheme, _)| scheme.eq_ignore_ascii_case("bearer"))
            .map_or("", |p| p.1)
    } else {
        cookie(&h, ACCESS)
    };
    if action == "assignment-plan" {
        return plan::generate(&s, &input, access, peer, header(&h, "host"), origin, native)
            .await
            .map(|v| reply(200, v));
    }
    if s.key.is_empty() {
        return Err(Error(503, "Pace sign-in is not configured yet"));
    }
    if !input.is_object() && !(optional && (bytes.is_empty() || bytes == b"null"[..])) {
        return Err(bad);
    }
    match action.as_str() {
        "session" | "logout" => {
            for (name, len) in [("accessToken", 16384), ("refreshToken", 3500)] {
                if !input[name].is_null()
                    && input[name]
                        .as_str()
                        .is_none_or(|t| t.is_empty() || t.len() > len)
                {
                    return Err(bad);
                }
            }
            let a = if native {
                input["accessToken"].as_str().unwrap_or("")
            } else {
                access
            };
            let r = if native {
                input["refreshToken"].as_str().unwrap_or("")
            } else {
                cookie(&h, REFRESH)
            };
            session.restore(action == "logout", a, r).await
        }
        "oauth/start" | "oauth/finish" => session.oauth(action == "oauth/start", &input, &h).await,
        _ => session.email(&action, &input).await,
    }
}
