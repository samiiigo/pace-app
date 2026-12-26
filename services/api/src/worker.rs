use super::*;
use chrono::{DateTime, Utc};
use sha2::{Digest, Sha256};
use sqlx::{Row, postgres::PgRow};
use std::collections::BTreeSet;

const MAX_ATTEMPTS: i32 = 5;
const INTERVAL: f64 = 900.0;
type DbResult<T> = std::result::Result<T, sqlx::Error>;
struct Claim {
    id: Uuid,
    connection: Uuid,
    owner: Uuid,
    generation: i64,
    lease: Uuid,
    attempts: i32,
    host: String,
    account: String,
    courses: Vec<String>,
}
impl Claim {
    fn read(row: PgRow) -> DbResult<Self> {
        Ok(Self {
            id: row.try_get("id")?,
            connection: row.try_get("connection_id")?,
            owner: row.try_get("owner_id")?,
            generation: row.try_get("generation")?,
            lease: row.try_get("lease_token")?,
            attempts: row.try_get("attempts")?,
            host: row.try_get("host")?,
            account: row.try_get("account_id")?,
            courses: row.try_get("course_ids")?,
        })
    }
    async fn fetch(&self, s: &Server, db: &PgPool, key: &fernet::Fernet) -> canvas::CResult<V> {
        let required = canvas::fault(
            401,
            "OAUTH_GRANT_REQUIRED",
            "An approved OAuth grant is required.",
        );
        let invalid = canvas::fault(
            401,
            "OAUTH_GRANT_INVALID",
            "The OAuth grant cannot be decrypted.",
        );
        let grant = sqlx::query(include_str!("sql/grant.sql"))
            .bind(self.id)
            .bind(self.lease)
            .bind(self.owner)
            .fetch_optional(db)
            .await
            .map_err(|_| canvas::fault(503, "SYNC_FAILED", "Storage unavailable"))?
            .ok_or(required)?;
        if grant.get::<DateTime<Utc>, _>("expires_at")
            <= Utc::now() + chrono::Duration::seconds(120)
        {
            return Err(required);
        }
        let token = String::from_utf8(
            key.decrypt(grant.get::<&str, _>("access_ciphertext"))
                .map_err(|_| invalid)?,
        )
        .map_err(|_| invalid)?;
        canvas::refresh(s, &self.host, &token, &self.account, self.courses.clone()).await
    }
    async fn finish(&self, db: &PgPool, result: canvas::CResult<V>) -> DbResult<bool> {
        let mut tx = db.begin().await?;
        // Both completion and failure acquire the connection before the job. A stale
        // worker must not publish data for a changed connection or a reclaimed job.
        let state: Option<(i64, String)> = sqlx::query_as(include_str!("sql/lock_connection.sql"))
            .bind(self.connection)
            .bind(self.owner)
            .fetch_optional(&mut *tx)
            .await?;
        if state != Some((self.generation, "active".into())) {
            return Ok(false);
        }
        let times: Option<(DateTime<Utc>, DateTime<Utc>)> =
            sqlx::query_as(include_str!("sql/lock_job.sql"))
                .bind(self.id)
                .bind(self.connection)
                .bind(self.owner)
                .bind(self.generation)
                .bind(self.lease)
                .fetch_optional(&mut *tx)
                .await?;
        let Some((requested, started)) = times else {
            return Ok(false);
        };
        match result {
            Ok(data) => {
                self.persist(&mut tx, data).await?;
                let follow = requested > started;
                sqlx::query(include_str!("sql/complete.sql"))
                    .bind(if follow { "queued" } else { "succeeded" })
                    .bind(follow)
                    .bind(follow)
                    .bind(self.id)
                    .execute(&mut *tx)
                    .await?;
            }
            Err(e) => {
                let reconnect = e.status == 401 || e.code == "CANVAS_ACCOUNT_MISMATCH";
                let retry = !reconnect
                    && matches!(e.status, 408 | 429 | 500 | 502 | 503 | 504)
                    && self.attempts < MAX_ATTEMPTS;
                let delay = (5u64 << self.attempts.clamp(0, 5))
                    .min(300)
                    .max(e.retry.unwrap_or(0))
                    + rand::random::<u8>() as u64 % 6;
                sqlx::query(include_str!("sql/fail.sql"))
                    .bind(if retry { "queued" } else { "failed" })
                    .bind(e.code)
                    .bind(delay as f64)
                    .bind(retry)
                    .bind(self.id)
                    .execute(&mut *tx)
                    .await?;
                if !retry {
                    sqlx::query(include_str!("sql/defer.sql"))
                        .bind(reconnect)
                        .bind(INTERVAL)
                        .bind(self.connection)
                        .bind(self.owner)
                        .execute(&mut *tx)
                        .await?;
                }
            }
        }
        tx.commit().await?;
        Ok(true)
    }
    async fn persist(&self, tx: &mut sqlx::PgConnection, mut data: V) -> DbResult<()> {
        let bad = || sqlx::Error::Protocol("Snapshot does not match its connection".into());
        let assignments = std::mem::take(data["assignments"].as_array_mut().ok_or_else(bad)?);
        if data["host"] != self.host
            || data["accountId"] != self.account
            || data["courseIds"] != json!(self.courses)
            || assignments
                .iter()
                .any(|a| !self.courses.iter().any(|cid| *cid == a["courseId"]))
        {
            return Err(bad());
        }
        let previous = sqlx::query_scalar::<_, V>(include_str!("sql/previous.sql"))
            .bind(self.connection)
            .bind(self.owner)
            .fetch_all(&mut *tx)
            .await?;
        let (changed, removed) = merge(previous, assignments).ok_or_else(bad)?;
        if !removed.is_empty() {
            sqlx::query(include_str!("sql/remove.sql"))
                .bind(self.connection)
                .bind(self.owner)
                .bind(removed)
                .execute(&mut *tx)
                .await?;
        }
        if !changed.is_empty() {
            let rows: Vec<_> = changed
                .into_iter()
                .map(|v| {
                    let hash = format!("{:x}", Sha256::digest(v.to_string().as_bytes()));
                    json!({"id":v["id"],"course":v["courseId"],"payload":v,"hash":hash})
                })
                .collect();
            sqlx::query(include_str!("sql/upsert.sql"))
                .bind(self.connection)
                .bind(self.owner)
                .bind(json!(rows))
                .execute(&mut *tx)
                .await?;
        }
        sqlx::query(include_str!("sql/snapshot.sql"))
            .bind(&data["courses"])
            .bind(&data["warnings"])
            .bind(INTERVAL)
            .bind(self.connection)
            .bind(self.owner)
            .execute(&mut *tx)
            .await?;
        Ok(())
    }
}
fn sources(v: &V) -> Option<Vec<String>> {
    let mut ids = vec![v["id"].as_str()?.to_owned()];
    for source in v["sourceIds"].as_array()? {
        ids.push(source.as_str()?.to_owned())
    }
    Some(ids)
}
fn merge(existing: Vec<V>, incoming: Vec<V>) -> Option<(Vec<V>, Vec<String>)> {
    let mut records = HashMap::new();
    let mut aliases = HashMap::new();
    let mut changed = indexmap::IndexSet::new();
    let mut removed = BTreeSet::new();
    for row in existing {
        let name = row["id"].as_str()?.to_owned();
        for alias in sources(&row)? {
            aliases.insert(alias, name.clone());
        }
        records.insert(name, row);
    }
    for mut row in incoming {
        let mut ids = sources(&row)?;
        let matches: Vec<_> = ids
            .iter()
            .filter_map(|id| aliases.get(id).cloned())
            .collect();
        let canonical = if records.contains_key(&ids[0]) {
            ids[0].clone()
        } else {
            matches.first().unwrap_or(&ids[0]).clone()
        };
        for old in matches {
            if let Some(prev) = records.get(&old) {
                ids.extend(sources(prev)?);
            }
            if old != canonical {
                records.remove(&old);
                changed.shift_remove(&old);
                removed.insert(old);
            }
        }
        if row["instructions"].is_null()
            && let Some(prev) = records.get(&canonical)
        {
            row["instructions"] = prev["instructions"].clone()
        }
        ids.push(canonical.clone());
        ids.sort();
        ids.dedup();
        for id in &ids {
            aliases.insert(id.clone(), canonical.clone());
        }
        row["id"] = json!(canonical);
        row["sourceIds"] = json!(ids);
        removed.remove(&canonical);
        changed.insert(canonical.clone());
        records.insert(canonical, row);
    }
    Some((
        changed
            .into_iter()
            .map(|id| records.remove(&id).unwrap())
            .collect(),
        removed.into_iter().collect(),
    ))
}
async fn acquire(db: &PgPool) -> DbResult<Option<Claim>> {
    let mut tx = db.begin().await?;
    sqlx::query(include_str!("sql/expire.sql"))
        .bind(MAX_ATTEMPTS)
        .execute(&mut *tx)
        .await?;
    let row = sqlx::query(include_str!("sql/claim.sql"))
        .bind(MAX_ATTEMPTS)
        .bind(Uuid::new_v4())
        .bind(180f64)
        .fetch_optional(&mut *tx)
        .await?;
    let Some(row) = row else {
        tx.commit().await?;
        return Ok(None);
    };
    let claim = Claim::read(row)?;
    tx.commit().await?;
    Ok(Some(claim))
}
async fn pass(db: &PgPool, client: Option<(&Server, &fernet::Fernet)>) -> DbResult<bool> {
    let Some((s, key)) = client else {
        sqlx::query(include_str!("sql/dispatch.sql"))
            .execute(db)
            .await?;
        return Ok(false);
    };
    let Some(claim) = acquire(db).await? else {
        return Ok(false);
    };
    let snapshot = claim.fetch(s, db, key).await;
    claim.finish(db, snapshot).await?;
    Ok(true)
}
pub async fn run(args: &[String]) {
    let mut scheduler = false;
    let mut once = false;
    let mut slots = 2usize;
    let mut args = args.iter();
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--scheduler" => scheduler = true,
            "--once" => once = true,
            "--slots" => {
                slots = args
                    .next()
                    .and_then(|s| s.parse().ok())
                    .filter(|n| (1..=8).contains(n))
                    .expect("Use --slots 1 through 8")
            }
            _ => panic!("Usage: pace-api worker [--scheduler] [--once] [--slots 1-8]"),
        }
    }
    let dsn = setting("PACE_SYNC_WORKER_DSN");
    assert!(!dsn.is_empty(), "Configure PACE_SYNC_WORKER_DSN");
    let db = pool(&dsn);
    let client = (!scheduler).then(|| {
        (
            Server::settings(None),
            cipher("PACE_SYNC_CREDENTIAL_KEY").expect("Configure PACE_SYNC_CREDENTIAL_KEY"),
        )
    });
    let client = client.as_ref().map(|(s, key)| (s, key));
    let loops = (0..if scheduler { 1 } else { slots }).map(|_| async {
        loop {
            let work = pass(&db, client).await;
            if work.is_err() {
                eprintln!("canvas.worker storage_unavailable");
                if once {
                    std::process::exit(1)
                }
            }
            if once {
                break;
            }
            if !matches!(work, Ok(true)) {
                let delay = if scheduler {
                    30. + rand::random::<f64>() * 10.
                } else {
                    2. + rand::random::<f64>()
                };
                tokio::time::sleep(Duration::from_secs_f64(delay)).await
            }
        }
    });
    futures::future::join_all(loops).await;
}

#[test]
fn preserve_aliases_and_missing_instructions() {
    let old = json!({"id":"quiz","sourceIds":["quiz"],"instructions":"saved"});
    let incoming = json!({"id":"assignment","sourceIds":["assignment","quiz"],"instructions":null});
    let (updates, deleted) = merge(vec![old], vec![incoming]).unwrap();
    assert!(deleted.is_empty());
    assert_eq!(
        updates[0],
        json!({"id":"quiz","sourceIds":["assignment","quiz"],"instructions":"saved"})
    );
}

#[tokio::test]
#[ignore = "Requires an empty, migrated disposable database and explicit opt-in"]
async fn queue_permissions_leases_and_publication() -> DbResult<()> {
    assert_eq!(setting("PACE_SYNC_TEST_ALLOW_MUTATION"), "1");
    let admin = PgPool::connect(&setting("PACE_SYNC_TEST_DSN")).await?;
    let count: i64 = sqlx::query_scalar("SELECT count(*) FROM pace_sync.connections")
        .fetch_one(&admin)
        .await?;
    assert_eq!(count, 0, "Use a disposable database");
    async fn restricted(admin: &PgPool, role: &'static str) -> DbResult<PgPool> {
        PgPoolOptions::new()
            .max_connections(4)
            .after_connect(move |conn, _| {
                Box::pin(async move {
                    sqlx::query(role).execute(conn).await?;
                    Ok(())
                })
            })
            .connect_with(admin.connect_options().as_ref().clone())
            .await
    }
    let api = restricted(&admin, "SET ROLE pace_sync_api").await?;
    let db = restricted(&admin, "SET ROLE pace_sync_worker").await?;
    let owner = Uuid::new_v4();
    let other = Uuid::new_v4();
    let conn = Uuid::new_v4();
    sqlx::query("INSERT INTO auth.users(id) VALUES ($1),($2)")
        .bind(owner)
        .bind(other)
        .execute(&admin)
        .await?;
    sqlx::query("INSERT INTO pace_sync.connections(id,owner_id,host,account_id,course_ids) VALUES ($1,$2,'canvas.test.edu','42',ARRAY['1'])").bind(conn).bind(owner).execute(&admin).await?;
    sqlx::query("INSERT INTO pace_sync.grants(connection_id,owner_id,access_ciphertext,expires_at) VALUES ($1,$2,'test',now()+interval '1 hour')").bind(conn).bind(owner).execute(&admin).await?;
    assert_eq!(
        sqlx::query(include_str!("sql/dispatch.sql"))
            .execute(&db)
            .await?
            .rows_affected(),
        1
    );
    assert!(
        sqlx::query("SELECT access_ciphertext FROM pace_sync.grants")
            .execute(&api)
            .await
            .is_err()
    );
    let enqueue = || async {
        let mut tx = api.begin().await?;
        sqlx::query("SELECT set_config('pace.owner_id',$1,true)")
            .bind(owner.to_string())
            .execute(&mut *tx)
            .await?;
        let op = sqlx::query_scalar::<_, V>(include_str!("sql/enqueue.sql"))
            .bind(Uuid::new_v4())
            .bind(conn)
            .bind(owner)
            .fetch_one(&mut *tx)
            .await?;
        tx.commit().await?;
        Ok::<_, sqlx::Error>(op)
    };
    let (one, two) = tokio::try_join!(enqueue(), enqueue())?;
    assert_eq!(one["id"], two["id"]);
    let old = acquire(&db).await?.unwrap();
    assert!(acquire(&db).await?.is_none());
    sqlx::query("UPDATE pace_sync.jobs SET lease_until=now()-interval '1 second' WHERE id=$1")
        .bind(old.id)
        .execute(&admin)
        .await?;
    let fresh = acquire(&db).await?.unwrap();
    let snapshot = json!({"host":"canvas.test.edu","accountId":"42","courseIds":["1"],"courses":[],"warnings":[],"assignments":[{"id":"a","sourceIds":["a"],"courseId":"1"},{"id":"b","sourceIds":["b"],"courseId":"1"}]});
    assert!(!old.finish(&db, Ok(snapshot.clone())).await?);
    assert!(fresh.finish(&db, Ok(snapshot)).await?);
    let mut tx = api.begin().await?;
    sqlx::query("SELECT set_config('pace.owner_id',$1,true)")
        .bind(other.to_string())
        .execute(&mut *tx)
        .await?;
    assert!(
        sqlx::query(include_str!("sql/operation.sql"))
            .bind(old.id)
            .bind(owner)
            .fetch_optional(&mut *tx)
            .await?
            .is_none()
    );
    sqlx::query("SELECT set_config('pace.owner_id',$1,true)")
        .bind(owner.to_string())
        .execute(&mut *tx)
        .await?;
    let page = sqlx::query_scalar::<_, V>(include_str!("sql/coursework.sql"))
        .bind("a")
        .bind("a")
        .bind(2i64)
        .bind(conn)
        .bind(owner)
        .fetch_one(&mut *tx)
        .await?;
    assert_eq!(page["items"][0]["id"], "b");
    assert_eq!(page["snapshot_revision"], 1);
    tx.commit().await?;
    enqueue().await?;
    let again = acquire(&db).await?.unwrap();
    assert!(
        again
            .finish(
                &db,
                Err(canvas::fault(401, "OAUTH_GRANT_REQUIRED", "Reconnect"))
            )
            .await?
    );
    let state: String = sqlx::query_scalar("SELECT state FROM pace_sync.connections WHERE id=$1")
        .bind(conn)
        .fetch_one(&admin)
        .await?;
    assert_eq!(state, "reconnect");
    sqlx::query("DELETE FROM auth.users WHERE id IN ($1,$2)")
        .bind(owner)
        .bind(other)
        .execute(&admin)
        .await?;
    Ok(())
}
