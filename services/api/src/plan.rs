use super::*;
use std::sync::LazyLock;
static SCHEMA: LazyLock<V> =
    LazyLock::new(|| serde_json::from_str(include_str!("plan.schema.json")).unwrap());
static REDACT: LazyLock<regex::Regex> =
    LazyLock::new(|| regex::Regex::new(r"(?i)https?://\S+|\S+@\S+|\b\d{7,}\b").unwrap());
fn excerpt(text: &str) -> String {
    REDACT
        .replace_all(text, "[redacted]")
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
}

// Apply the same limited set of constraints sent to the provider, including
// strict integer types, trimmed text and closed objects.
fn valid(v: &mut V, schema: &V) -> bool {
    if let Some(reference) = schema["$ref"].as_str() {
        return valid(v, SCHEMA.pointer(&reference[1..]).unwrap());
    }
    let within = |n: u64, min: &str, max: &str| {
        n >= schema[min].as_u64().unwrap_or(0) && n <= schema[max].as_u64().unwrap_or(u64::MAX)
    };
    match (schema["type"].as_str(), v) {
        (Some("object"), V::Object(fields)) => {
            fields.len() == schema["properties"].as_object().unwrap().len()
                && fields
                    .iter_mut()
                    .all(|(k, v)| valid(v, &schema["properties"][k]))
        }
        (Some("string"), V::String(s)) => {
            *s = s.trim().to_owned();
            within(s.chars().count() as u64, "minLength", "maxLength")
        }
        (Some("integer"), n) => n.as_u64().is_some_and(|n| within(n, "minimum", "maximum")),
        (Some("array"), V::Array(list)) => {
            within(list.len() as u64, "minItems", "maxItems")
                && list.iter_mut().all(|e| valid(e, &schema["items"]))
        }
        _ => false,
    }
}
fn checked(content: &str, source: &V) -> Option<V> {
    let mut result: V = serde_json::from_str(content).ok()?;
    if !valid(&mut result, &SCHEMA) {
        return None;
    }
    for step in result["steps"].as_array()? {
        let evidence = step["evidence"].as_str()?;
        if !source
            .as_object()?
            .values()
            .any(|s| s.as_str().is_some_and(|field| field.contains(evidence)))
        {
            return None;
        }
    }
    Some(result)
}
fn transport(e: reqwest::Error) -> Error {
    if e.is_timeout() {
        Error(504, "Planning took too long. Try again.")
    } else {
        FAILED
    }
}
const FAILED: Error = Error(
    502,
    "Couldn’t verify an AI plan. Try again or edit steps manually.",
);
pub async fn generate(
    s: &Server,
    v: &V,
    token: &str,
    peer: SocketAddr,
    host: &str,
    origin: &str,
    native: bool,
) -> Result<V> {
    let bad = Error(
        422,
        "Use a title up to 500 characters and instructions up to 12,000 characters.",
    );
    let title = v["title"].as_str().ok_or(bad)?.trim();
    let instructions = v["instructions"].as_str().ok_or(bad)?.trim();
    if v.as_object().is_none_or(|o| o.len() != 2)
        || title.is_empty()
        || title.chars().count() > 500
        || instructions.chars().count() > 12000
    {
        return Err(bad);
    }
    let local_host = host
        .parse::<axum::http::uri::Authority>()
        .ok()
        .is_some_and(|a| matches!(a.host(), "localhost" | "127.0.0.1" | "[::1]"));
    let owner = if !token.is_empty() {
        s.verify(token).await?["id"].as_str().unwrap().to_owned()
    } else if setting("PACE_LOCAL_AI") == "1"
        && peer.ip().is_loopback()
        && local_host
        && (native
            || origin.starts_with("http://localhost:")
            || origin.starts_with("http://127.0.0.1:"))
    {
        "local-preview".into()
    } else {
        return Err(Error(
            401,
            "Sign in to generate a plan or enable local AI preview on the server.",
        ));
    };
    let (key, url) = s.ai_config();
    if key.is_empty() {
        return Err(Error(
            503,
            "AI planning needs an OpenRouter key on the Pace server.",
        ));
    }
    {
        let mut usage = s.usage.lock().unwrap();
        usage.retain(|_, (start, _)| start.elapsed().as_secs() < 86400);
        let (_, count) = usage.entry(owner).or_insert((Instant::now(), 0));
        if *count >= 20 {
            return Err(Error(
                429,
                "Daily AI plan limit reached. Try again tomorrow.",
            ));
        }
        *count += 1;
    }
    let source = json!({"title":excerpt(title),"instructions":excerpt(instructions)});
    let model = setting("OPENROUTER_MODEL");
    let res=s.http.post(url).timeout(Duration::from_secs(30)).bearer_auth(key).json(&json!({
 "model":if model.is_empty(){"openai/gpt-4.1-mini"}else{&model},
 "messages":[{"role":"system","content":include_str!("prompt.txt")},{"role":"user","content":source.to_string()}],
 "max_tokens":3600,"provider":{"require_parameters":true,"data_collection":"deny"},
 "response_format":{"type":"json_schema","json_schema":{"name":"study_plan","strict":true,"schema":*SCHEMA}}
 })).send().await.map_err(transport)?;
    match res.status().as_u16() {
        402 => {
            return Err(Error(
                503,
                "OpenRouter credits are depleted. You can still download the local study guide.",
            ));
        }
        401 | 403 => {
            return Err(Error(
                503,
                "Check the server’s OpenRouter key, credits and model access.",
            ));
        }
        429 => return Err(Error(429, "OpenRouter is busy. Try again later.")),
        200..300 => (),
        _ => return Err(FAILED),
    }
    let data = res.json::<V>().await.map_err(transport)?;
    checked(
        data["choices"][0]["message"]["content"]
            .as_str()
            .ok_or(FAILED)?,
        &source,
    )
    .ok_or(FAILED)
}

#[test]
fn source_quotes_and_schema() {
    assert_eq!(
        excerpt("A  a@b.org https://example.com 1234567"),
        "A [redacted] [redacted] [redacted]"
    );
    let source = json!({"title":"Lab","instructions":"Check code."});
    let mut v = json!({"guide":{"summary":"Test","complexity":2,"rationale":"Short","concepts":["Tests"],"example":"Other","missing":[]},"steps":[{"title":"Check","minutes":1,"evidence":"Check code."}]});
    assert!(checked(&v.to_string(), &source).is_some());
    v["steps"][0]["evidence"] = json!("invented");
    assert!(checked(&v.to_string(), &source).is_none());
    v["steps"][0]["evidence"] = json!("Lab");
    v["guide"]["complexity"] = json!(true);
    assert!(checked(&v.to_string(), &source).is_none());
}
