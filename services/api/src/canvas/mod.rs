mod client;
mod coursework;
use super::*;
use chrono::{SecondsFormat, Utc};
use client::{Client, host_for};
use futures::{StreamExt, stream::FuturesUnordered};
use std::collections::HashSet;

use serde::Deserialize;

pub type CResult<T> = std::result::Result<T, Fault>;
#[derive(Clone, Copy, Debug)]
pub struct Fault {
    pub status: u16,
    pub code: &'static str,
    message: &'static str,
    pub retry: Option<u64>,
}
pub const fn fault(status: u16, code: &'static str, message: &'static str) -> Fault {
    Fault {
        status,
        code,
        message,
        retry: None,
    }
}
fn unavailable(msg: &'static str) -> Fault {
    fault(502, "CANVAS_UNAVAILABLE", msg)
}
impl IntoResponse for Fault {
    fn into_response(self) -> Response {
        let mut r = reply(self.status, json!({"error":self.message,"code":self.code}));
        if let Some(n) = self.retry {
            r.headers_mut().insert(RETRY_AFTER, n.into());
        }
        r
    }
}
fn raw(v: &V) -> &str {
    v.as_str().unwrap_or("")
}
fn key(v: &V) -> String {
    if v.is_number() {
        v.to_string()
    } else {
        raw(v).into()
    }
}
fn valid_id(s: &str) -> bool {
    (1..=20).contains(&s.len()) && !s.starts_with('0') && s.bytes().all(|c| c.is_ascii_digit())
}
fn id(v: &V) -> CResult<String> {
    let n = key(v);
    if valid_id(&n) {
        Ok(n)
    } else {
        Err(unavailable("Canvas returned an invalid item identifier."))
    }
}
#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Import {
    site: String,
    token: Option<String>,
    #[serde(default)]
    remember: bool,
    #[serde(default)]
    refresh_existing: bool,
    course_ids: Option<Vec<String>>,
    expected_account_id: Option<String>,
}
impl Import {
    fn valid(&self) -> bool {
        (1..=300).contains(&self.site.chars().count())
            && self.token.as_ref().is_none_or(|s| {
                (1..=512).contains(&s.len()) && s.bytes().all(|b| b.is_ascii_graphic())
            })
            && self.course_ids.as_ref().is_none_or(|ids| {
                (1..=100).contains(&ids.len())
                    && ids.iter().all(|x| valid_id(x))
                    && ids.iter().collect::<HashSet<_>>().len() == ids.len()
            })
            && self
                .expected_account_id
                .as_ref()
                .is_none_or(|s| valid_id(s))
    }
}
const COOKIE_NAME: &str = "pace_canvas_connection";
const TTL: u64 = 90 * 86400;
const MEDIA: &str = "application/x-ndjson";
const ORIGIN_ERR: Fault = fault(403, "CANVAS_ORIGIN", "This web origin is not approved.");
const INVALID: Fault = fault(
    422,
    "CANVAS_INPUT",
    "Check the Canvas site, token and selected courses.",
);
const TIMEOUT: Fault = fault(
    504,
    "CANVAS_TIMEOUT",
    "Canvas took too long. Try refreshing fewer courses at a time.",
);
pub async fn enabled(State(s): State<App>) -> Json<V> {
    Json(json!({"enabled":s.preview}))
}
fn save(r: &mut Response, val: &str, age: u64, h: &HeaderMap) {
    set_cookie(
        r,
        COOKIE_NAME,
        val,
        age,
        "/v1/canvas/personal",
        header(h, "origin").starts_with("https://"),
    )
}
pub async fn disconnect(State(s): State<App>, h: HeaderMap) -> CResult<Response> {
    if !s.approved(&h) {
        return Err(ORIGIN_ERR);
    }
    let mut r = reply(200, json!({"disconnected":true}));
    save(&mut r, "", 0, &h);
    Ok(r)
}
pub async fn import(
    State(s): State<App>,
    h: HeaderMap,
    bytes: axum::body::Bytes,
) -> CResult<Response> {
    if !s.preview {
        return Err(fault(
            403,
            "CANVAS_PREVIEW_DISABLED",
            "Personal Canvas import is disabled.",
        ));
    }
    if !header(&h, "content-type")
        .split(';')
        .next()
        .unwrap_or("")
        .trim()
        .eq_ignore_ascii_case("application/json")
    {
        return Err(fault(400, "CANVAS_INPUT", "Send a JSON request from Pace."));
    }
    let web = s.approved(&h);
    if h.contains_key(ORIGIN) && !web {
        return Err(ORIGIN_ERR);
    }
    let body = serde_json::from_slice::<Import>(&bytes)
        .ok()
        .filter(Import::valid)
        .ok_or(INVALID)?;
    let host = host_for(&s, &body.site)?.to_owned();
    let origin = header(&h, "origin");
    if (body.remember || body.token.is_none()) && web && s.connection.is_none() {
        return Err(fault(
            503,
            "CANVAS_REMEMBER_UNAVAILABLE",
            "Pace can’t access saved connections. Configure the Canvas connection key and restart the API.",
        ));
    }
    if body.remember && (!web || body.token.is_none() || body.course_ids.is_none()) {
        return Err(fault(
            400,
            "CANVAS_REMEMBER_UNAVAILABLE",
            "Remembering Canvas requires the configured private web preview. Check the API connection settings.",
        ));
    }
    let token = if let Some(t) = &body.token {
        t.clone()
    } else {
        let err = fault(
            401,
            "CANVAS_RECONNECT_REQUIRED",
            "Reconnect Canvas to continue syncing.",
        );
        let cipher = s
            .connection
            .as_ref()
            .filter(|_| web && body.expected_account_id.is_some())
            .ok_or(err)?;
        let saved: V = serde_json::from_slice(
            &cipher
                .decrypt_with_ttl(cookie(&h, COOKIE_NAME), TTL)
                .map_err(|_| err)?,
        )
        .map_err(|_| err)?;
        if saved["origin"] != origin
            || saved["host"] != host
            || saved["accountId"].as_str() != body.expected_account_id.as_deref()
        {
            return Err(err);
        }
        saved["token"].as_str().ok_or(err)?.to_owned()
    };
    if body.refresh_existing
        && body.course_ids.is_some()
        && body.token.is_none()
        && header(&h, "accept").split(',').any(|v| v.trim() == MEDIA)
    {
        let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel();
        let stream = async_stream::stream! {
            let work = run(&s, &host, &token, &body, Some(&tx));
            tokio::pin!(work);
            let result = loop {
                tokio::select! {
                    biased;
                    Some(course) = rx.recv() => {
                        yield Ok::<_,std::convert::Infallible>(format!("{course}\n"));
                    }
                    result = &mut work => break result,
                }
            };
            // The last Canvas request can enqueue a course and finish in the same poll.
            while let Ok(course) = rx.try_recv() {
                yield Ok(format!("{course}\n"));
            }
            let event = match result {
                Ok(mut data) => {
                    let count = data["assignments"].as_array().map_or(0,Vec::len);
                    data["assignments"] = json!([]);
                    json!({"type":"complete","snapshot":data,"count":count})
                }
                Err(e) => json!({"type":"error","status":e.status,"code":e.code,
                                  "error":e.message,"retryAfter":e.retry})
            };
            yield Ok(format!("{event}\n"));
        };
        return Ok((
            [(CONTENT_TYPE.as_str(), MEDIA), ("x-accel-buffering", "no")],
            axum::body::Body::from_stream(stream),
        )
            .into_response());
    }
    let snapshot = run(&s, &host, &token, &body, None).await?;
    let mut r = reply(200, snapshot);
    if body.remember {
        let data =
            json!({"host":host,"origin":origin,"accountId":body.expected_account_id,"token":token});
        let encrypted = s
            .connection
            .as_ref()
            .unwrap()
            .encrypt(data.to_string().as_bytes());
        save(&mut r, &encrypted, TTL, &h)
    }
    Ok(r)
}
pub async fn refresh(
    s: &Server,
    host: &str,
    token: &str,
    account: &str,
    courses: Vec<String>,
) -> CResult<V> {
    let host = host_for(s, host)?;
    let body = Import {
        site: host.into(),
        token: None,
        expected_account_id: Some(account.into()),
        course_ids: Some(courses),
        remember: false,
        refresh_existing: true,
    };
    if !body.valid() {
        return Err(INVALID);
    }
    run(s, host, token, &body, None).await
}
type Feed = tokio::sync::mpsc::UnboundedSender<V>;
async fn run(
    s: &Server,
    host: &str,
    token: &str,
    body: &Import,
    feed: Option<&Feed>,
) -> CResult<V> {
    let client = Client::new(s, host, token);
    let result = tokio::time::timeout(Duration::from_secs(120), snapshot(&client, body, feed))
        .await
        .unwrap_or(Err(TIMEOUT));
    let mode = if body.course_ids.is_none() {
        "discovery"
    } else {
        "snapshot"
    };
    let outcome = if result.is_ok() { "success" } else { "failed" };
    client.report(mode, outcome, body.course_ids.as_ref().map_or(0, Vec::len));
    result
}
async fn snapshot(c: &Client<'_>, b: &Import, feed: Option<&Feed>) -> CResult<V> {
    let (account, name) = c.profile().await?;
    if b.expected_account_id
        .as_ref()
        .is_some_and(|v| v != &account)
    {
        return Err(fault(
            409,
            "CANVAS_ACCOUNT_MISMATCH",
            "This token belongs to a different Canvas account. Use the original account or create a new workspace.",
        ));
    }
    if b.course_ids.is_some() && b.expected_account_id.is_none() {
        return Err(fault(
            400,
            "CANVAS_INPUT",
            "Load your active courses before importing.",
        ));
    }
    let courses = c.courses().await?;
    let mut data = json!({"host":c.host,"accountId":account,"accountName":name,"courses":courses});
    let Some(ids) = &b.course_ids else {
        return Ok(data);
    };
    let chosen: Vec<_> = courses
        .iter()
        .filter(|r| ids.iter().any(|i| r["id"] == *i))
        .collect();
    let mut warnings = indexmap::IndexSet::new();
    if chosen.len() != ids.len() {
        if !b.refresh_existing {
            return Err(fault(
                409,
                "CANVAS_COURSES_CHANGED",
                "Your active courses changed. Reload the course list first.",
            ));
        }
        warnings.insert("Some selected courses are no longer active. Existing coursework was kept; review your selection in Settings.".to_string());
    }
    let mut results = coursework::load(c, &chosen, &account, feed).await?;
    let mut assignments = vec![];
    results.sort_by_key(|r| r.0);
    for (_, items, notes) in results {
        assignments.extend(items);
        warnings.extend(notes)
    }
    data["assignments"] = json!(assignments);
    data["warnings"] = json!(warnings.into_iter().collect::<Vec<_>>());
    data["courseIds"] = json!(ids);
    data["importedAt"] = json!(Utc::now().to_rfc3339_opts(SecondsFormat::Micros, true));
    Ok(data)
}
