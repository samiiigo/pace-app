use super::*;
use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
use jsonwebtoken::{Algorithm, DecodingKey, Validation, decode, decode_header, jwk::Jwk};

#[derive(Default)]
pub struct Keys {
    values: HashMap<String, (Algorithm, DecodingKey)>,
    refreshed: Option<Instant>,
    attempt: Option<Instant>,
}
pub fn invalid() -> Error {
    Error(401, "Invalid or missing access token")
}
pub fn offline() -> Error {
    Error(503, "Authentication provider temporarily unavailable")
}

impl Server {
    async fn signing_key(&self, kid: &str, alg: Algorithm) -> Result<DecodingKey> {
        let mut cache = self.keys.lock().await;
        let fresh = cache.refreshed.is_some_and(|t| t.elapsed().as_secs() < 300);
        if !fresh || !cache.values.contains_key(kid) {
            if cache.attempt.is_some_and(|t| t.elapsed().as_secs() < 10) {
                return Err(if fresh { invalid() } else { offline() });
            }
            cache.attempt = Some(Instant::now());
            let data = self
                .http
                .get(format!("{}/.well-known/jwks.json", self.issuer))
                .send()
                .await
                .and_then(|r| r.error_for_status())
                .map_err(|_| offline())?
                .json::<V>()
                .await
                .map_err(|_| offline())?;
            let mut keys = HashMap::new();
            for raw in data["keys"].as_array().ok_or_else(offline)? {
                let algorithm = match raw["alg"].as_str() {
                    Some("ES256") => Algorithm::ES256,
                    Some("RS256") => Algorithm::RS256,
                    _ => continue,
                };
                if raw.get("use").is_some_and(|v| v != "sig") {
                    continue;
                }
                let id = raw["kid"].as_str().ok_or_else(offline)?.to_owned();
                let jwk: Jwk = serde_json::from_value(raw.clone()).map_err(|_| offline())?;
                let key = DecodingKey::from_jwk(&jwk).map_err(|_| offline())?;
                if keys.insert(id, (algorithm, key)).is_some() {
                    return Err(offline());
                }
            }
            cache.values = keys;
            cache.refreshed = Some(Instant::now());
        }
        cache
            .values
            .get(kid)
            .filter(|(a, _)| *a == alg)
            .map(|(_, key)| key.clone())
            .ok_or_else(invalid)
    }

    pub(crate) async fn verify(&self, token: &str) -> Result<V> {
        if token.is_empty() || token.len() > 16384 {
            return Err(invalid());
        }
        let h = decode_header(token).map_err(|_| invalid())?;
        let legacy = h.alg == Algorithm::HS256;
        let claims = match h.alg {
            Algorithm::ES256 | Algorithm::RS256 => {
                let kid = h
                    .kid
                    .filter(|s| !s.is_empty() && s.len() <= 256)
                    .ok_or_else(invalid)?;
                let key = self.signing_key(&kid, h.alg).await?;
                let mut validation = Validation::new(h.alg);
                validation.leeway = 0;
                validation.validate_nbf = true;
                validation.set_issuer(&[&self.issuer]);
                validation.set_audience(&["authenticated"]);
                validation.set_required_spec_claims(&["iss", "aud", "exp", "sub"]);
                decode::<V>(token, &key, &validation)
                    .map_err(|_| invalid())?
                    .claims
            }
            Algorithm::HS256 if !self.key.is_empty() => {
                // Legacy claims only become trusted after Supabase confirms this exact token.
                let bytes = URL_SAFE_NO_PAD
                    .decode(token.split('.').nth(1).ok_or_else(invalid)?)
                    .map_err(|_| invalid())?;
                serde_json::from_slice(&bytes).map_err(|_| invalid())?
            }
            _ => return Err(invalid()),
        };
        let now = chrono::Utc::now().timestamp();
        let aud = &claims["aud"];
        if claims["iss"] != self.issuer
            || !(aud == "authenticated"
                || aud
                    .as_array()
                    .is_some_and(|a| a.iter().any(|s| s == "authenticated")))
            || claims["exp"].as_i64().is_none_or(|t| t <= now)
            || claims["iat"].as_i64().is_none_or(|t| t > now)
            || claims
                .get("nbf")
                .is_some_and(|v| v.as_i64().is_none_or(|t| t > now))
            || claims["role"] != "authenticated"
            || claims.get("is_anonymous").is_some_and(|v| v != false)
        {
            return Err(invalid());
        }
        let id =
            Uuid::parse_str(claims["sub"].as_str().ok_or_else(invalid)?).map_err(|_| invalid())?;
        Uuid::parse_str(claims["session_id"].as_str().ok_or_else(invalid)?)
            .map_err(|_| invalid())?;
        if legacy {
            let res = self
                .http
                .get(format!("{}/user", self.issuer))
                .header("apikey", &self.key)
                .bearer_auth(token)
                .send()
                .await
                .map_err(|_| offline())?;
            match res.status().as_u16() {
                400 | 401 | 403 => return Err(invalid()),
                200 => {
                    if res.json::<V>().await.map_err(|_| offline())?["id"] != claims["sub"] {
                        return Err(invalid());
                    }
                }
                _ => return Err(offline()),
            }
        }
        Ok(json!({"id":id,"email":claims["email"].as_str()}))
    }
    pub(crate) async fn principal(&self, h: &HeaderMap) -> Result<V> {
        let token = header(h, "authorization")
            .split_once(' ')
            .filter(|(s, _)| s.eq_ignore_ascii_case("bearer"))
            .ok_or_else(invalid)?
            .1;
        self.verify(token).await
    }
}
pub async fn me(State(s): State<App>, h: HeaderMap) -> Result<Json<V>> {
    Ok(Json(s.principal(&h).await?))
}
