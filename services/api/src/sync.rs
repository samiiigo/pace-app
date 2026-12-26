use super::*;
use axum::extract::Query;
use serde::Deserialize;
use sqlx::{Postgres, Transaction};

const HIDDEN: Error = Error(404, "Connection or operation not found");
const INACTIVE: Error = Error(409, "Canvas connection is not ready to sync");
const STORAGE: Error = Error(503, "Synchronization storage is temporarily unavailable");
impl From<sqlx::Error> for Error {
    fn from(_: sqlx::Error) -> Self {
        STORAGE
    }
}
async fn owned(s: &Server, h: &HeaderMap) -> Result<(Uuid, Transaction<'static, Postgres>)> {
    let owner = Uuid::parse_str(
        s.principal(h).await?["id"]
            .as_str()
            .ok_or_else(auth::invalid)?,
    )
    .map_err(|_| auth::invalid())?;
    let db =
        s.db.as_ref()
            .ok_or(Error(503, "Account synchronization is not configured"))?;
    let mut tx = db.begin().await?;
    sqlx::query("SELECT set_config('pace.owner_id', $1, true)")
        .bind(owner.to_string())
        .execute(&mut *tx)
        .await?;
    Ok((owner, tx))
}
async fn connections(State(s): State<App>, h: HeaderMap) -> Result<Json<Vec<V>>> {
    let (owner, mut tx) = owned(&s, &h).await?;
    let data = sqlx::query_scalar(include_str!("sql/connections.sql"))
        .bind(owner)
        .fetch_all(&mut *tx)
        .await?;
    tx.commit().await?;
    Ok(Json(data))
}
async fn operation(State(s): State<App>, h: HeaderMap, Path(id): Path<Uuid>) -> Result<Json<V>> {
    let (owner, mut tx) = owned(&s, &h).await?;
    let data = sqlx::query_scalar(include_str!("sql/operation.sql"))
        .bind(id)
        .bind(owner)
        .fetch_optional(&mut *tx)
        .await?
        .ok_or(HIDDEN)?;
    tx.commit().await?;
    Ok(Json(data))
}
async fn enqueue(State(s): State<App>, h: HeaderMap, Path(id): Path<Uuid>) -> Result<Response> {
    let (owner, mut tx) = owned(&s, &h).await?;
    let state: String = sqlx::query_scalar(include_str!("sql/state.sql"))
        .bind(id)
        .bind(owner)
        .fetch_optional(&mut *tx)
        .await?
        .ok_or(HIDDEN)?;
    if state != "active" {
        return Err(INACTIVE);
    }
    let data: V = sqlx::query_scalar(include_str!("sql/enqueue.sql"))
        .bind(Uuid::new_v4())
        .bind(id)
        .bind(owner)
        .fetch_optional(&mut *tx)
        .await?
        .ok_or(INACTIVE)?;
    let location = format!("/v1/operations/{}", data["id"].as_str().ok_or(STORAGE)?);
    tx.commit().await?;
    Ok((StatusCode::ACCEPTED, [(LOCATION, location)], Json(data)).into_response())
}
#[derive(Deserialize, Default)]
struct Page {
    limit: Option<usize>,
    after: Option<String>,
    revision: Option<i64>,
}
async fn coursework(
    State(s): State<App>,
    h: HeaderMap,
    Path(id): Path<Uuid>,
    Query(page): Query<Page>,
) -> Result<Json<V>> {
    let (owner, mut tx) = owned(&s, &h).await?;
    let limit = page.limit.unwrap_or(100);
    if !(1..=200).contains(&limit)
        || page.revision.is_some_and(|n| n < 0)
        || page.after.as_ref().is_some_and(|s| s.chars().count() > 600)
    {
        return Err(Error(422, "Invalid coursework page"));
    }
    if page.after.is_some() && page.revision.is_none() {
        return Err(Error(
            422,
            "Provide the snapshot revision when requesting the next page",
        ));
    }
    let mut row: V = sqlx::query_scalar(include_str!("sql/coursework.sql"))
        .bind(&page.after)
        .bind(&page.after)
        .bind((limit + 1) as i64)
        .bind(id)
        .bind(owner)
        .fetch_optional(&mut *tx)
        .await?
        .ok_or(HIDDEN)?;
    tx.commit().await?;
    if page.revision.is_some_and(|n| row["snapshot_revision"] != n) {
        return Err(Error(409, "Coursework changed; restart pagination"));
    }
    let obj = row.as_object_mut().ok_or(STORAGE)?;
    let courses = obj.remove("courses");
    let warnings = obj.remove("warnings");
    let mut values = obj.remove("items").ok_or(STORAGE)?;
    let items = values.as_array_mut().ok_or(STORAGE)?;
    let cursor = if items.len() > limit {
        items.truncate(limit);
        items[limit - 1]["id"].clone()
    } else {
        V::Null
    };
    Ok(Json(
        json!({"connection":row,"courses":courses,"warnings":warnings,"items":items,"next_cursor":cursor}),
    ))
}
pub fn routes() -> Router<App> {
    Router::new()
        .route("/v1/connections", get(connections))
        .route("/v1/connections/{connection_id}/sync", post(enqueue))
        .route("/v1/operations/{operation_id}", get(operation))
        .route(
            "/v1/connections/{connection_id}/coursework",
            get(coursework),
        )
}
