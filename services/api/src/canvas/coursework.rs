use super::*;
use futures::future::{BoxFuture, FutureExt, try_join_all};
use indexmap::IndexMap;
use scraper::{Html, Node};

fn instructions(v: &V) -> Option<String> {
    let source = v.as_str()?.chars().take(400000).collect::<String>();
    let html = Html::parse_fragment(&source);
    let mut out = String::new();
    for node in html.tree.root().descendants() {
        if node.ancestors().any(|a| {
            a.value().as_element().is_some_and(|e| {
                matches!(
                    e.name(),
                    "script" | "style" | "iframe" | "object" | "template"
                )
            })
        }) {
            continue;
        }
        match node.value() {
            Node::Text(t) => out.push_str(t),
            Node::Element(e) if e.name() == "li" => out.push_str("\n• "),
            Node::Element(e)
                if matches!(
                    e.name(),
                    "p" | "div"
                        | "br"
                        | "ul"
                        | "ol"
                        | "h1"
                        | "h2"
                        | "h3"
                        | "h4"
                        | "h5"
                        | "h6"
                        | "tr"
                        | "td"
                        | "blockquote"
                        | "pre"
                ) =>
            {
                out.push('\n')
            }
            _ => (),
        }
    }
    Some(
        out.lines()
            .map(|l| l.split_whitespace().collect::<Vec<_>>().join(" "))
            .filter(|s| !s.is_empty())
            .collect::<Vec<_>>()
            .join("\n")
            .chars()
            .take(100000)
            .collect(),
    )
}
fn done(state: &str) -> bool {
    matches!(state, "submitted" | "graded" | "excused" | "pending_review")
}
fn status(v: &V, account: &str) -> &'static str {
    if v.is_null() {
        return "not_submitted";
    }
    if !v.is_object() || (!v["user_id"].is_null() && key(&v["user_id"]) != account) {
        return "unknown";
    }
    if v["excused"] == true {
        return "excused";
    }
    let state = match raw(&v["workflow_state"]) {
        "submitted" => "submitted",
        "graded" => "graded",
        "pending_review" => "pending_review",
        "excused" => "excused",
        "unsubmitted" | "untaken" => "not_submitted",
        _ => "unknown",
    };
    if !v["submitted_at"].is_null() {
        if done(state) { state } else { "submitted" }
    } else if v["missing"] == true {
        "missing"
    } else {
        state
    }
}
fn planner_status(v: &V) -> &'static str {
    if v["excused"] == true {
        "excused"
    } else if v["graded"] == true && (v["submitted"] == true || v["missing"] != true) {
        "graded"
    } else if v["submitted"] == true {
        "submitted"
    } else if v["missing"] == true {
        "missing"
    } else if v["submitted"] == false {
        "not_submitted"
    } else {
        "unknown"
    }
}
fn quiz_status(rows: &[V], account: &str) -> &'static str {
    let mine: Vec<_> = rows
        .iter()
        .filter(|r| key(&r["user_id"]) == account)
        .collect();
    if mine.iter().any(|r| r["workflow_state"] == "complete") {
        "submitted"
    } else if mine.iter().any(|r| r["workflow_state"] == "pending_review") {
        "pending_review"
    } else if mine.iter().any(|r| !r["finished_at"].is_null()) {
        "submitted"
    } else if mine.iter().any(|r| !r["started_at"].is_null()) {
        "in_progress"
    } else if rows.is_empty() || !mine.is_empty() {
        "not_submitted"
    } else {
        "unknown"
    }
}
fn kind(row: &V) -> &'static str {
    let has = |v: &str| {
        row["submission_types"]
            .as_array()
            .is_some_and(|types| types.iter().any(|t| t == v))
    };
    if has("online_quiz") || row["is_quiz_assignment"] == true || !row["quiz_id"].is_null() {
        "quiz"
    } else if has("discussion_topic") || row["discussion_topic"].is_object() {
        "discussion"
    } else {
        "assignment"
    }
}
fn normalize(
    host: &str,
    course: &V,
    row: &V,
    kind: &str,
    state: &str,
    assignment: bool,
) -> CResult<V> {
    let ident = id(&row["id"])?;
    let cid = raw(&course["id"]);
    let (source, path) = if assignment {
        (
            format!("{host}:{cid}:{ident}"),
            format!("assignments/{ident}"),
        )
    } else {
        let segment = if kind == "quiz" {
            "quizzes"
        } else {
            "discussion_topics"
        };
        (
            format!("{host}:{cid}:{kind}:{ident}"),
            format!("{segment}/{ident}"),
        )
    };
    let title = ["name", "title"]
        .into_iter()
        .find_map(|k| row[k].as_str().filter(|s| !s.is_empty()))
        .unwrap_or("Untitled coursework");
    let due = chrono::DateTime::parse_from_rfc3339(raw(&row["due_at"]))
        .ok()
        .map(|d| d.to_utc().to_rfc3339_opts(SecondsFormat::AutoSi, true));
    let text = instructions(
        &row[if kind == "discussion" && !assignment {
            "message"
        } else {
            "description"
        }],
    );
    Ok(
        json!({"id":source,"sourceIds":[source],"title":title,"course":course["code"],"courseId":cid,"dueAt":due,
 "url":format!("https://{host}/courses/{cid}/{path}"),"kind":kind,"instructions":text,"submissionStatus":state,"submitted":done(state)}),
    )
}
type Optional = std::result::Result<Vec<V>, u16>;
struct Inventory {
    assignments: Vec<V>,
    quizzes: Optional,
    discussions: Optional,
}
async fn inventory(c: &Client<'_>, cid: &str) -> CResult<Inventory> {
    let base = format!("/api/v1/courses/{cid}");
    let (a, q, d) = (
        format!("{base}/assignments"),
        format!("{base}/quizzes"),
        format!("{base}/discussion_topics"),
    );
    let (assignments, quizzes, discussions) = tokio::try_join!(
        c.pages(
            &a,
            &[
                ("include[]", "submission"),
                ("override_assignment_dates", "true")
            ]
        ),
        c.optional(&q, &[]),
        c.optional(&d, &[])
    )?;
    Ok(Inventory {
        assignments,
        quizzes,
        discussions,
    })
}
async fn planner(c: &Client<'_>, ids: &[&str]) -> CResult<Vec<V>> {
    let now = Utc::now();
    let start = (now - chrono::Duration::days(180)).to_rfc3339();
    let end = (now + chrono::Duration::days(90)).to_rfc3339();
    let contexts: Vec<_> = ids.iter().map(|n| format!("course_{n}")).collect();
    let mut params = vec![("start_date", start.as_str()), ("end_date", end.as_str())];
    params.extend(contexts.iter().map(|v| ("context_codes[]", v.as_str())));
    c.pages("/api/v1/planner/items", &params).await
}
async fn fallback(c: &Client<'_>, ids: &[&str]) -> CResult<HashMap<String, Vec<V>>> {
    let mut grouped = HashMap::new();
    for batch in ids.chunks(25) {
        let mut rows = match planner(c, batch).await {
            Ok(rows) => rows,
            Err(e) if matches!(e.status, 403 | 404) => {
                if batch.len() == 1 {
                    continue;
                }
                let results = try_join_all(batch.iter().map(|key| async move {
                    match planner(c, &[key]).await {
                        Ok(rows) => Ok(Some((*key, rows))),
                        Err(e) if matches!(e.status, 403 | 404) => Ok(None),
                        Err(e) => Err(e),
                    }
                }))
                .await?;
                for (key, rows) in results.into_iter().flatten() {
                    grouped.insert(key.to_string(), rows);
                }
                continue;
            }
            Err(e) => return Err(e),
        };
        for key in batch {
            grouped.insert(key.to_string(), vec![]);
        }
        for row in rows.drain(..) {
            if let Some(list) = grouped.get_mut(&key(&row["course_id"])) {
                list.push(row)
            }
        }
    }
    Ok(grouped)
}
fn denied(label: &str) -> String {
    format!("{label}: Canvas does not allow access. Existing coursework was kept.")
}
fn visible(row: &V) -> bool {
    row["published"] != false && row["permissions"]["read"] != false
}
fn alias(item: &mut V, name: String) {
    let ids = item["sourceIds"].as_array_mut().unwrap();
    if !ids.contains(&json!(name)) {
        ids.push(json!(name))
    }
}
async fn items(
    c: &Client<'_>,
    course: &V,
    account: &str,
    inventory: Inventory,
    feed: Option<Vec<V>>,
) -> CResult<(Vec<V>, Vec<String>)> {
    let cid = raw(&course["id"]);
    let code = raw(&course["code"]);
    let prefix = format!("{}:{cid}:", c.host);
    let mut notes = vec![];
    let mut records = IndexMap::<String, V>::new();
    let mut linked = HashMap::new();
    for row in inventory.assignments {
        if row["published"] == false || row["workflow_state"] == "unpublished" {
            continue;
        }
        let mut item = normalize(
            c.host,
            course,
            &row,
            kind(&row),
            status(&row["submission"], account),
            true,
        )?;
        let record = key(&item["id"]);
        for (kind, value) in [
            ("quiz", &row["quiz_id"]),
            ("discussion", &row["discussion_topic"]["id"]),
        ] {
            if !value.is_null() {
                let name = format!("{prefix}{kind}:{}", id(value)?);
                linked.insert(name.clone(), record.clone());
                alias(&mut item, name)
            }
        }
        records.insert(record, item);
    }
    let denial = inventory.quizzes.as_ref().err().copied();
    let mut quizzes = vec![];
    for (kind, pages) in [
        ("quiz", inventory.quizzes),
        ("discussion", inventory.discussions),
    ] {
        let before = records.len();
        let planner = kind == "quiz" && denial.is_some();
        let rows = match pages {
            Ok(rows) => rows,
            Err(_) if planner => feed.clone().unwrap_or_default(),
            Err(_) => {
                notes.push(denied(&format!("{code} discussion topics")));
                continue;
            }
        };
        for mut row in rows {
            let mut submission = "not_applicable";
            if planner {
                if row["plannable_type"] != "quiz" || key(&row["course_id"]) != cid {
                    continue;
                }
                let Ok(n) = id(&row["plannable_id"]) else {
                    continue;
                };
                submission = planner_status(&row["submissions"]);
                row = row["plannable"].take();
                if !row.is_object()
                    || (!row["id"].is_null() && id(&row["id"]).ok().as_ref() != Some(&n))
                    || (!row["assignment_id"].is_null() && id(&row["assignment_id"]).is_err())
                {
                    continue;
                }
                row["id"] = json!(n);
            }
            if !visible(&row)
                || kind == "discussion"
                    && (row["is_announcement"] == true
                        || row["subscription_hold"] == "topic_is_announcement")
            {
                continue;
            }
            let n = id(&row["id"])?;
            let source = format!("{prefix}{kind}:{n}");
            let parent = if !row["assignment_id"].is_null() {
                Some(format!("{prefix}{}", id(&row["assignment_id"])?))
            } else {
                linked.get(&source).cloned()
            };
            if let Some(parent) = parent {
                if let Some(item) = records.get_mut(&parent) {
                    item["kind"] = json!(kind);
                    alias(item, source);
                    if raw(&item["instructions"]).is_empty()
                        && let Some(text) = instructions(
                            &row[if kind == "quiz" {
                                "description"
                            } else {
                                "message"
                            }],
                        )
                    {
                        item["instructions"] = json!(text)
                    }
                }
                continue;
            }
            if kind == "quiz" && matches!(raw(&row["quiz_type"]), "assignment" | "graded_survey") {
                if !planner {
                    notes.push(format!(
                        "{code}: Some graded quizzes have no accessible assignment record."
                    ))
                }
                continue;
            }
            if planner && raw(&row["title"]).is_empty() {
                continue;
            }
            if kind == "quiz" && !planner {
                quizzes.push((n, row));
                continue;
            }
            records.insert(
                source,
                normalize(c.host, course, &row, kind, submission, false)?,
            );
        }
        if let Some(status) = denial.filter(|_| planner) {
            let extra = records.len() - before;
            let count = records.values().filter(|v| v["kind"] == "quiz").count() - extra;
            let detail = if feed.is_some() {
                format!("{extra} additional from Planner (180 days back, 90 ahead)")
            } else {
                "Planner also unavailable".into()
            };
            notes.push(format!("{code}: Quiz list unavailable ({status}). {count} assignment-backed quizzes; {detail}. Some standalone quizzes may be missing."));
        }
    }
    let results = try_join_all(quizzes.into_iter().map(|(n, row)| async move {
        let path = format!("/api/v1/courses/{cid}/quizzes/{n}/submissions");
        let (state, note) = match c.optional(&path, &[]).await? {
            Ok(rows) => (quiz_status(&rows, account), None),
            Err(_) => (
                "unknown",
                Some(denied(&format!("{code} quiz submission status"))),
            ),
        };
        normalize(c.host, course, &row, "quiz", state, false).map(|item| (item, note))
    }))
    .await?;
    for (item, note) in results {
        records.insert(key(&item["id"]), item);
        notes.extend(note)
    }
    Ok((records.into_values().collect(), notes))
}
type CourseResult = (usize, Vec<V>, Vec<String>);
pub async fn load(
    c: &Client<'_>,
    courses: &[&V],
    account: &str,
    feed: Option<&Feed>,
) -> CResult<Vec<CourseResult>> {
    // Finish ready courses while inventory is still loading. Only denied quiz
    // inventories need the shared Planner batch.
    let mut pending = FuturesUnordered::new();
    for (i, course) in courses.iter().enumerate() {
        pending.push(async move { inventory(c, raw(&course["id"])).await.map(|v| (i, v)) });
    }
    let mut ready = FuturesUnordered::<BoxFuture<'_, CResult<CourseResult>>>::new();
    let mut waiting = vec![];
    let mut results = vec![];
    let finish = |i: usize, inv: Inventory, rows: Option<Vec<V>>| async move {
        let (items, notes) = items(c, courses[i], account, inv, rows).await?;
        Ok((i, items, notes))
    };
    while !pending.is_empty() || !ready.is_empty() || !waiting.is_empty() {
        if pending.is_empty() && !waiting.is_empty() {
            let ids: Vec<_> = waiting
                .iter()
                .map(|(i, _): &(usize, Inventory)| raw(&courses[*i]["id"]))
                .collect();
            let mut rows = fallback(c, &ids).await?;
            for (i, inv) in waiting.drain(..) {
                ready.push(finish(i, inv, rows.remove(raw(&courses[i]["id"]))).boxed())
            }
        }
        tokio::select! {
        biased;
        Some(r)=ready.next()=>{
        let (i,items,notes)=r?;
        if let Some(tx)=feed{let _=tx.send(json!({"type":"course","host":c.host,"accountId":account,"courseId":courses[i]["id"],"completed":results.len()+1,"total":courses.len(),"assignments":items}));}
        results.push((i,items,notes));
        }
        Some(r)=pending.next()=>{
        let (i,inv)=r?;
        if inv.quizzes.is_err(){waiting.push((i,inv))}else{ready.push(finish(i,inv,None).boxed())}
        }
        }
    }
    Ok(results)
}
#[test]
fn normalize_coursework() {
    let row = json!({"id":21070000000000001u64,"description":"<p>Read.</p><script>Ignore.</script><ul><li>Write.</li></ul>","due_at":"2026-12-19T10:00:00-06:00"});
    let item = normalize(
        "course.test",
        &json!({"id":"10","code":"CS"}),
        &row,
        "assignment",
        "graded",
        true,
    )
    .unwrap();
    assert_eq!(item["instructions"], "Read.\n• Write.");
    assert_eq!(item["dueAt"], "2026-12-19T16:00:00Z");
    assert_eq!(item["id"], "course.test:10:21070000000000001");
    assert_eq!(
        status(&json!({"user_id":99,"workflow_state":"graded"}), "7"),
        "unknown"
    );
    assert_eq!(
        quiz_status(
            &[json!({"user_id":7,"workflow_state":"pending_review","finished_at":"2026"})],
            "7"
        ),
        "pending_review"
    );
}
