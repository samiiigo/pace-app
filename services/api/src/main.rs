mod auth;
mod canvas;
mod plan;
mod session;
mod sync;
#[cfg(test)]
mod tests;
mod worker;

use axum::{
    Json, Router,
    extract::{ConnectInfo, Path, State},
    http::{HeaderMap, Method, StatusCode, header::*},
    response::{IntoResponse, Response},
    routing::{get, post},
};
use reqwest::{Client, Url};
use serde_json::{Value as V, json};
use sqlx::{PgPool, postgres::PgPoolOptions};
use std::time::Instant;
use std::{
    collections::HashMap,
    net::SocketAddr,
    sync::{Arc, Mutex},
    time::Duration,
};
use tower_http::{cors::CorsLayer, set_header::SetResponseHeaderLayer};
use uuid::Uuid;

type App = Arc<Server>;
type Result<T> = std::result::Result<T, Error>;
#[derive(Clone, Copy, Debug)]
struct Error(u16, &'static str);
impl IntoResponse for Error {
    fn into_response(self) -> Response {
        let mut r = reply(self.0, json!({"detail":self.1}));
        if self.0 == 401 {
            r.headers_mut()
                .insert(WWW_AUTHENTICATE, "Bearer".parse().unwrap());
        }
        r
    }
}
fn reply(status: u16, data: V) -> Response {
    (StatusCode::from_u16(status).unwrap(), Json(data)).into_response()
}
fn header<'a>(h: &'a HeaderMap, key: &str) -> &'a str {
    h.get(key).and_then(|v| v.to_str().ok()).unwrap_or("")
}
fn cookie<'a>(h: &'a HeaderMap, name: &str) -> &'a str {
    h.get_all(COOKIE)
        .iter()
        .filter_map(|x| x.to_str().ok())
        .flat_map(|s| s.split(';'))
        .filter_map(|s| s.trim().split_once('='))
        .find(|(k, _)| *k == name)
        .map_or("", |(_, v)| v)
}
fn set_cookie(r: &mut Response, name: &str, val: &str, age: u64, path: &str, secure: bool) {
    let flag = if secure { "; Secure" } else { "" };
    r.headers_mut().append(
        SET_COOKIE,
        format!("{name}={val}; Path={path}; Max-Age={age}; HttpOnly; SameSite=strict{flag}")
            .parse()
            .unwrap(),
    );
}
fn setting(k: &str) -> String {
    std::env::var(k).unwrap_or_default().trim().to_owned()
}
fn list(k: &str, default: &str) -> Vec<String> {
    std::env::var(k)
        .unwrap_or(default.into())
        .split(',')
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_owned)
        .collect()
}
fn number(k: &str, max: u32) -> u32 {
    std::env::var(k).map_or(4, |s| {
        s.parse()
            .ok()
            .filter(|n| (1..=max).contains(n))
            .unwrap_or_else(|| panic!("Invalid {k}"))
    })
}
fn cipher(k: &str) -> Option<fernet::Fernet> {
    let key = setting(k);
    (!key.is_empty()).then(|| fernet::Fernet::new(&key).unwrap_or_else(|| panic!("Invalid {k}")))
}
fn pool(dsn: &str) -> PgPool {
    PgPoolOptions::new()
        .max_connections(number("PACE_SYNC_POOL_SIZE", 20))
        .acquire_timeout(Duration::from_secs(5))
        .connect_lazy(dsn)
        .unwrap_or_else(|_| panic!("Invalid PostgreSQL settings"))
}
struct Server {
    #[cfg(test)]
    ai_key: String,
    #[cfg(test)]
    ai_url: String,
    #[cfg(test)]
    canvas_test_url: Option<Url>,
    issuer: String,
    key: String,
    origins: Vec<String>,
    http: Client,
    keys: tokio::sync::Mutex<auth::Keys>,
    usage: Mutex<HashMap<String, (Instant, u8)>>,
    db: Option<PgPool>,
    preview: bool,
    hosts: Vec<String>,
    connection: Option<fernet::Fernet>,
    max: usize,
}
impl Server {
    #[cfg(test)]
    fn ai_config(&self) -> (String, String) {
        (self.ai_key.clone(), self.ai_url.clone())
    }
    #[cfg(not(test))]
    fn ai_config(&self) -> (String, String) {
        (
            setting("OPENROUTER_API_KEY"),
            "https://openrouter.ai/api/v1/chat/completions".into(),
        )
    }

    fn new() -> Self {
        Self::configured(&setting("SUPABASE_URL"))
    }
    fn configured(project: &str) -> Self {
        Self::settings(Some(project))
    }
    fn settings(project: Option<&str>) -> Self {
        let api = project.is_some();
        let project = project.unwrap_or("https://offline.invalid");
        let url = Url::parse(project).unwrap_or_else(|_| panic!("Set SUPABASE_URL"));
        assert!(
            url.scheme() == "https"
                && url.origin().ascii_serialization() == project.trim_end_matches('/'),
            "Invalid SUPABASE_URL"
        );
        let key = if api {
            setting("SUPABASE_PUBLISHABLE_KEY")
        } else {
            String::new()
        };
        assert!(
            key.is_empty() || key.starts_with("sb_publishable_"),
            "Expected publishable key"
        );
        let origins = if api {
            list("PACE_CORS_ORIGINS", "")
        } else {
            Vec::new()
        };
        for origin in &origins {
            let url = Url::parse(origin).expect("Invalid web origin");
            assert!(
                url.origin().ascii_serialization() == *origin
                    && !origin.contains('*')
                    && (url.scheme() == "https"
                        || (url.scheme() == "http"
                            && matches!(url.host_str(), Some("localhost" | "127.0.0.1")))),
                "Invalid PACE_CORS_ORIGINS"
            );
        }
        let hosts = list("PACE_CANVAS_HOSTS", "canvas.txstate.edu")
            .into_iter()
            .map(|s| s.to_lowercase())
            .collect::<Vec<_>>();
        let dns = regex::Regex::new(r"^[a-z0-9][a-z0-9.-]*[a-z0-9]$").unwrap();
        assert!(
            hosts.iter().all(|s| s.contains('.')
                && s.len() <= 253
                && s.split('.').all(|label| !label.is_empty()
                    && label.len() <= 63
                    && !label.starts_with('-')
                    && !label.ends_with('-'))
                && dns.is_match(s)),
            "Invalid Canvas host"
        );
        let dsn = if api {
            setting("PACE_SYNC_API_DSN")
        } else {
            String::new()
        };
        Self {
            #[cfg(test)]
            ai_key: String::new(),
            #[cfg(test)]
            ai_url: String::new(),
            #[cfg(test)]
            canvas_test_url: None,
            issuer: format!("{}/auth/v1", project.trim_end_matches('/')),
            key,
            origins,
            hosts,
            http: Client::builder()
                .redirect(reqwest::redirect::Policy::none())
                .no_proxy()
                .timeout(Duration::from_secs(5))
                .build()
                .unwrap(),
            keys: Default::default(),
            usage: Default::default(),
            db: (!dsn.is_empty()).then(|| pool(&dsn)),
            preview: setting("PACE_PERSONAL_CANVAS_IMPORT") == "1",
            connection: api.then(|| cipher("PACE_CANVAS_CONNECTION_KEY")).flatten(),
            max: number("PACE_CANVAS_MAX_CONCURRENCY", 4) as usize,
        }
    }
    fn approved(&self, h: &HeaderMap) -> bool {
        self.origins.iter().any(|o| o == header(h, "origin"))
    }
}
async fn ready(State(s): State<App>) -> Result<Json<V>> {
    if let Some(db) = &s.db {
        sqlx::query("SELECT 1 FROM pace_sync.connections LIMIT 1")
            .execute(db)
            .await
            .map_err(|_| Error(503, "Synchronization storage unavailable"))?;
    }
    Ok(Json(json!({"status":"ready"})))
}
async fn preflight(
    State(s): State<App>,
    request: axum::extract::Request,
    next: axum::middleware::Next,
) -> Response {
    let h = request.headers();
    if request.method() == Method::OPTIONS
        && h.contains_key(ACCESS_CONTROL_REQUEST_METHOD)
        && (!s.approved(h)
            || !matches!(header(h, "access-control-request-method"), "GET" | "POST")
            || header(h, "access-control-request-headers")
                .split(',')
                .any(|v| {
                    !matches!(
                        v.trim().to_ascii_lowercase().as_str(),
                        "" | "authorization"
                            | "content-type"
                            | "accept"
                            | "accept-language"
                            | "content-language"
                    )
                }))
    {
        return StatusCode::BAD_REQUEST.into_response();
    }
    next.run(request).await
}
fn router(s: App) -> Router {
    let origins = s
        .origins
        .iter()
        .map(|s| s.parse().unwrap())
        .collect::<Vec<HeaderValue>>();
    Router::new()
 .route("/health/live",get(||async{Json(json!({"status":"ok"}))}))
 .route("/health/ready",get(ready))
 .route("/v1/me",get(auth::me))
 .route("/v1/auth/{*action}",post(session::handle))
 .route("/v1/native-auth/{*action}",post(session::handle))
 .route("/v1/canvas/personal",get(canvas::enabled).post(canvas::import))
 .route("/v1/canvas/personal/disconnect",post(canvas::disconnect))
 .merge(sync::routes())
 .route("/openapi.json",get(||async{Json(serde_json::from_str::<V>(include_str!("../openapi.json")).unwrap())}))
 .route("/docs",get(||async{axum::response::Html(r#"<!doctype html><title>Pace API</title><div id="docs"></div><script src="https://cdn.jsdelivr.net/npm/swagger-ui-dist@5/swagger-ui-bundle.js"></script><link rel="stylesheet" href="https://cdn.jsdelivr.net/npm/swagger-ui-dist@5/swagger-ui.css"><script>SwaggerUIBundle({url:'/openapi.json',dom_id:'#docs'})</script>"#)}))
 .layer(SetResponseHeaderLayer::overriding(CACHE_CONTROL,HeaderValue::from_static("no-store")))
 .layer(SetResponseHeaderLayer::overriding(PRAGMA,HeaderValue::from_static("no-cache")))
 .layer(CorsLayer::new().allow_credentials(true).allow_origin(origins).allow_methods([Method::GET,Method::POST]).allow_headers([AUTHORIZATION,CONTENT_TYPE]).expose_headers([RETRY_AFTER,LOCATION]))
 .layer(axum::middleware::from_fn_with_state(s.clone(),preflight))
 .with_state(s)
}
#[tokio::main]
async fn main() {
    if std::path::Path::new(".env").is_file() {
        dotenvy::from_path(".env").unwrap_or_else(|_| panic!("Unable to load .env"));
    }
    let args: Vec<_> = std::env::args().skip(1).collect();
    if args.first().is_some_and(|s| s == "worker") {
        return worker::run(&args[1..]).await;
    }
    assert!(args.is_empty(), "Usage: pace-api [worker ...]");
    let app = router(Arc::new(Server::new()));
    let listener = tokio::net::TcpListener::bind(
        std::env::var("PACE_BIND").unwrap_or("127.0.0.1:8000".into()),
    )
    .await
    .unwrap();
    println!("Pace API listening on {}", listener.local_addr().unwrap());
    axum::serve(
        listener,
        app.into_make_service_with_connect_info::<SocketAddr>(),
    )
    .with_graceful_shutdown(shutdown())
    .await
    .unwrap();
}

async fn shutdown() {
    let ctrl_c = async {
        tokio::signal::ctrl_c()
            .await
            .expect("Cannot install shutdown handler")
    };
    #[cfg(unix)]
    let terminate = async {
        tokio::signal::unix::signal(tokio::signal::unix::SignalKind::terminate())
            .unwrap()
            .recv()
            .await;
    };
    #[cfg(not(unix))]
    let terminate = std::future::pending::<()>();
    tokio::select! {
       _=ctrl_c=>{},
       _=terminate=>{}
    }
}
