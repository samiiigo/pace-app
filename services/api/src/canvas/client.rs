use super::*;
use std::{
    collections::HashSet,
    sync::atomic::{AtomicUsize, Ordering},
};

use regex::Regex;
use reqwest::{Response as Upstream, Url};

pub fn host_for<'a>(s: &'a Server, site: &str) -> CResult<&'a str> {
    let site = site.trim();
    let name = site.strip_suffix('/').unwrap_or(site);
    let host = name.strip_prefix("https://").unwrap_or(name);
    s.hosts
        .iter()
        .find(|v| v.as_str() == host)
        .map(String::as_str)
        .ok_or(fault(
            400,
            "CANVAS_SITE",
            "Use an approved Canvas site (for example canvas.txstate.edu).",
        ))
}

struct Quota {
    active: usize,
    window: usize,
    healthy: u8,
    until: Instant,
}
pub struct Client<'a> {
    pub host: &'a str,
    token: &'a str,
    server: &'a Server,
    quota: Mutex<Quota>,
    priority: AtomicUsize,
    changed: tokio::sync::Notify,
    requests: AtomicUsize,
    throttles: AtomicUsize,
    started: Instant,
}
struct Slot<'a>(&'a Client<'a>);
impl Drop for Slot<'_> {
    fn drop(&mut self) {
        self.0.quota.lock().unwrap().active -= 1;
        self.0.changed.notify_waiters();
    }
}
struct Waiting<'a>(&'a Client<'a>);
impl Drop for Waiting<'_> {
    fn drop(&mut self) {
        self.0.priority.fetch_sub(1, Ordering::Relaxed);
        self.0.changed.notify_waiters();
    }
}
impl Client<'_> {
    pub(super) fn report(&self, mode: &str, outcome: &str, courses: usize) {
        eprintln!(
            "canvas.sync mode={mode} outcome={outcome} courses={courses} requests={} throttles={} duration_ms={}",
            self.requests.load(Ordering::Relaxed),
            self.throttles.load(Ordering::Relaxed),
            self.started.elapsed().as_millis()
        );
    }
}
fn retry(h: &HeaderMap, attempt: u32) -> u64 {
    let value = header(h, "retry-after");
    value
        .parse::<u64>()
        .ok()
        .or_else(|| {
            httpdate::parse_http_date(value).ok().map(|t| {
                t.duration_since(std::time::SystemTime::now())
                    .unwrap_or_default()
                    .as_secs()
                    + 1
            })
        })
        .unwrap_or(1 << attempt)
        .clamp(1, i32::MAX as u64)
}
fn quota(h: &HeaderMap, k: &str) -> Option<f64> {
    header(h, k).parse::<f64>().ok().filter(|x| x.is_finite())
}
impl Client<'_> {
    pub fn new<'a>(server: &'a Server, host: &'a str, token: &'a str) -> Client<'a> {
        let window = server.max.min(2);
        Client {
            host,
            token,
            server,
            quota: Mutex::new(Quota {
                active: 0,
                window,
                healthy: 0,
                until: Instant::now(),
            }),
            priority: 0.into(),
            changed: Default::default(),
            requests: 0.into(),
            throttles: 0.into(),
            started: Instant::now(),
        }
    }
    // Submissions complete an already loaded course. Prefer them over new inventory.
    async fn slot(&self, priority: bool) -> Slot<'_> {
        let waiting = priority.then(|| {
            self.priority.fetch_add(1, Ordering::Relaxed);
            Waiting(self)
        });
        loop {
            let wake = self.changed.notified();
            let sleep_until = {
                let mut q = self.quota.lock().unwrap();
                if q.until > Instant::now() {
                    Some(q.until)
                } else if q.active < q.window
                    && (priority || self.priority.load(Ordering::Relaxed) == 0)
                {
                    q.active += 1;
                    drop(waiting);
                    return Slot(self);
                } else {
                    None
                }
            };
            if let Some(deadline) = sleep_until {
                tokio::time::sleep_until(deadline.into()).await
            } else {
                wake.await
            }
        }
    }
    fn observe(&self, h: &HeaderMap, status: u16, attempt: u32) -> Option<u64> {
        let left = quota(h, "x-rate-limit-remaining");
        let cost = quota(h, "x-request-cost").unwrap_or(0.);
        let limited = status == 429 || status == 403 && left.is_some_and(|n| n <= 0.);
        let mut q = self.quota.lock().unwrap();
        let delay = limited.then(|| retry(h, attempt));
        if limited || left.is_some_and(|n| n < 100f64.max(10. * cost)) {
            q.window = 1;
            q.healthy = 0;
            if let Some(seconds) = delay {
                self.throttles.fetch_add(1, Ordering::Relaxed);
                q.until = q.until.max(
                    Instant::now()
                        + Duration::from_secs(seconds)
                        + Duration::from_millis(rand::random::<u8>() as u64),
                );
            }
        } else if (status < 300 || matches!(status, 403 | 404))
            && left.is_some_and(|n| n >= 200f64.max(20. * cost))
        {
            q.healthy += 1;
            if q.healthy == 5 {
                q.healthy = 0;
                if q.window < self.server.max {
                    q.window += 1;
                    self.changed.notify_waiters()
                }
            }
        } else {
            q.healthy = 0
        }
        delay
    }
    async fn get(&self, url: &Url) -> CResult<(V, Option<String>)> {
        for attempt in 0..3 {
            let permit = self.slot(url.path().ends_with("/submissions")).await;
            self.requests.fetch_add(1, Ordering::Relaxed);
            let start = Instant::now();
            #[cfg(test)]
            let target = self
                .server
                .canvas_test_url
                .as_ref()
                .map(|base| {
                    base.join(&format!("{}?{}", url.path(), url.query().unwrap_or("")))
                        .unwrap()
                })
                .unwrap_or_else(|| url.clone());
            #[cfg(not(test))]
            let target = url.clone();
            let res = self
                .server
                .http
                .get(target)
                .bearer_auth(self.token)
                .header(ACCEPT, "application/json")
                .timeout(Duration::from_secs(12))
                .send()
                .await
                .map_err(|_| unavailable("Pace could not reach Canvas. Try again."))?;
            let status = res.status().as_u16();
            let endpoint = match url.path().rsplit('/').next() {
                Some("items") => "planner",
                Some(
                    v @ ("profile" | "courses" | "assignments" | "quizzes" | "discussion_topics"
                    | "submissions"),
                ) => v,
                _ => "other",
            };
            eprintln!(
                "canvas.request endpoint={endpoint} status={status} duration_ms={} attempt={} cost={} quota_remaining={}",
                start.elapsed().as_millis(),
                attempt + 1,
                quota(res.headers(), "x-request-cost")
                    .map_or_else(|| "none".into(), |x| format!("{x:?}")),
                quota(res.headers(), "x-rate-limit-remaining")
                    .map_or_else(|| "none".into(), |x| format!("{x:?}"))
            );
            if let Some(wait) = self.observe(res.headers(), status, attempt) {
                if attempt < 2 && wait <= 8 {
                    continue;
                }
                let mut e = fault(
                    429,
                    "CANVAS_RATE_LIMIT",
                    "Canvas is rate limiting requests. Wait and refresh again.",
                );
                e.retry = Some(wait);
                return Err(e);
            }
            match status {
                401 => {
                    return Err(fault(
                        401,
                        "CANVAS_TOKEN_INVALID",
                        "Your Canvas token is expired, revoked or invalid. Generate a new token.",
                    ));
                }
                403 => {
                    return Err(fault(
                        403,
                        "CANVAS_PERMISSION",
                        "Canvas denied access to this resource.",
                    ));
                }
                404 => {
                    return Err(fault(
                        404,
                        "CANVAS_NOT_FOUND",
                        "Canvas resource is unavailable.",
                    ));
                }
                200..300 => (),
                _ => return Err(unavailable("Canvas could not load the requested resource.")),
            }
            let next = next_link(&res);
            let value = res
                .json()
                .await
                .map_err(|_| unavailable("Canvas returned an unexpected response."))?;
            drop(permit);
            return Ok((value, next));
        }
        unreachable!()
    }
    pub async fn profile(&self) -> CResult<(String, String)> {
        let url = Url::parse(&format!("https://{}/api/v1/users/self/profile", self.host))
            .map_err(|_| PAGINATION)?;
        let (v, _) = self.get(&url).await?;
        Ok((
            id(&v["id"])?,
            v["name"]
                .as_str()
                .filter(|n| !n.is_empty())
                .unwrap_or("Canvas student")
                .chars()
                .take(300)
                .collect(),
        ))
    }
    pub async fn pages(&self, path: &str, params: &[(&str, &str)]) -> CResult<Vec<V>> {
        let mut url =
            Url::parse(&format!("https://{}{path}", self.host)).map_err(|_| PAGINATION)?;
        url.query_pairs_mut()
            .append_pair("per_page", "100")
            .extend_pairs(params);
        let mut seen = HashSet::new();
        let mut rows = vec![];
        loop {
            if !safe_page(&url, self.host, path) || seen.len() >= 100 || !seen.insert(url.clone()) {
                return Err(PAGINATION);
            }
            let (mut data, next) = self.get(&url).await?;
            if path.ends_with("/submissions") && data.is_object() {
                data = data["quiz_submissions"].take()
            }
            let page = data
                .as_array_mut()
                .filter(|a| a.iter().all(V::is_object))
                .ok_or(unavailable("Canvas returned an unexpected list."))?;
            rows.append(page);
            let Some(link) = next else { break };
            url = url.join(&link).map_err(|_| PAGINATION)?;
        }
        Ok(rows)
    }
    pub async fn optional(
        &self,
        path: &str,
        params: &[(&str, &str)],
    ) -> CResult<std::result::Result<Vec<V>, u16>> {
        match self.pages(path, params).await {
            Err(e) if matches!(e.status, 403 | 404) => Ok(Err(e.status)),
            other => other.map(Ok),
        }
    }
    pub async fn courses(&self) -> CResult<Vec<V>> {
        let mut courses = indexmap::IndexMap::new();
        for r in self
            .pages(
                "/api/v1/courses",
                &[
                    ("enrollment_state", "active"),
                    ("enrollment_type", "student"),
                ],
            )
            .await?
        {
            if r["access_restricted_by_date"] == true
                || matches!(
                    r["workflow_state"].as_str(),
                    Some("completed" | "deleted" | "unpublished")
                )
                || r["id"].is_null()
            {
                continue;
            }
            let Some(name) = r["name"].as_str().filter(|s| !s.is_empty()) else {
                continue;
            };
            let key = id(&r["id"])?;
            let code = r["course_code"]
                .as_str()
                .filter(|s| !s.is_empty())
                .unwrap_or(name);
            courses.insert(key.clone(), json!({"id":key,"name":name,"code":code}));
        }
        Ok(courses.into_values().collect())
    }
}
const PAGINATION: Fault = fault(
    502,
    "CANVAS_PAGINATION",
    "Canvas returned an unsupported pagination link or too many pages.",
);
fn safe_page(url: &Url, host: &str, path: &str) -> bool {
    url.scheme() == "https"
        && url.host_str() == Some(host)
        && url.username().is_empty()
        && url.password().is_none()
        && url.port().is_none()
        && url.fragment().is_none()
        && (url.path() == path || url.path().strip_suffix(".json") == Some(path))
        && !url
            .query_pairs()
            .any(|(k, _)| matches!(k.as_ref(), "access_token" | "as_user_id"))
}
fn next_link(res: &Upstream) -> Option<String> {
    static NEXT: std::sync::LazyLock<Regex> =
        std::sync::LazyLock::new(|| Regex::new(r#"(?i)<([^>]+)>\s*;\s*rel="?next\b"#).unwrap());
    res.headers()
        .get_all("link")
        .iter()
        .filter_map(|v| v.to_str().ok())
        .find_map(|v| NEXT.captures(v).map(|m| m[1].to_owned()))
}

#[tokio::test]
async fn quota_shrinks_under_load_and_grows_only_with_reported_headroom() {
    let s = Server::configured("https://test.supabase.co");
    let c = Client::new(&s, "canvas.test.edu", "fake");
    let mut h = HeaderMap::new();
    let window = || c.quota.lock().unwrap().window;
    for _ in 0..10 {
        c.observe(&h, 200, 0);
    }
    assert_eq!(window(), 2);
    h.insert("x-rate-limit-remaining", 400.into());
    for _ in 0..10 {
        c.observe(&h, 200, 0);
    }
    assert_eq!(window(), 4);
    let first = c.slot(false).await;
    let second = c.slot(false).await;
    h.insert("x-rate-limit-remaining", 30.into());
    c.observe(&h, 200, 0);
    assert_eq!(window(), 1);
    drop(first);
    assert!(
        tokio::time::timeout(Duration::from_millis(10), c.slot(false))
            .await
            .is_err()
    );
    drop(second);
    let permit = c.slot(false).await;
    h.insert("x-rate-limit-remaining", 0.into());
    h.insert(RETRY_AFTER, 60.into());
    assert_eq!(c.observe(&h, 403, 0), Some(60));
    drop(permit);
    assert!(
        tokio::time::timeout(Duration::from_millis(10), c.slot(true))
            .await
            .is_err()
    );
    assert_eq!(c.priority.load(Ordering::Relaxed), 0);
}

#[test]
fn page_links_must_preserve_origin_and_endpoint() {
    let path = "/api/v1/courses";
    let host = "canvas.test.edu";
    for (link, allowed) in [
        ("https://canvas.test.edu/api/v1/courses?page=2", true),
        ("https://canvas.test.edu/api/v1/courses.json?page=2", true),
        (
            "https://canvas.test.edu/api/v1/courses?access_token=secret",
            false,
        ),
        ("https://canvas.test.edu/api/v1/courses?as_user_id=9", false),
        ("https://canvas.test.edu/api/v1/users", false),
        ("https://other.test.edu/api/v1/courses", false),
        ("https://user@canvas.test.edu/api/v1/courses", false),
        ("http://canvas.test.edu/api/v1/courses", false),
    ] {
        assert_eq!(safe_page(&Url::parse(link).unwrap(), host, path), allowed);
    }
}
