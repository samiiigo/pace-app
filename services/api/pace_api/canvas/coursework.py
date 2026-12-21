"""Normalize Canvas records into the existing Pace planner snapshot contract."""
from __future__ import annotations

import re
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from html.parser import HTMLParser
from typing import Any, TYPE_CHECKING

from .domain import CanvasError, parse_id
from .client import ordered_gather

if TYPE_CHECKING:
    from .client import CanvasClient

DONE = {"submitted", "graded", "excused", "pending_review"}
MAX_INSTRUCTIONS = 100_000


class InstructionText(HTMLParser):
    """Extract visible text only; no HTML, scripts, embeds or remote files."""
    blocks = {"p", "div", "br", "li", "ul", "ol", "h1", "h2", "h3", "h4", "h5", "h6", "tr", "td", "blockquote", "pre"}

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.parts: list[str] = []
        self.hidden: list[str] = []

    def handle_starttag(self, tag, attrs):
        if tag in ("script", "style", "iframe", "object", "template"):
            self.hidden.append(tag)
        if not self.hidden and tag in self.blocks:
            self.parts.append("\n" + ("• " if tag == "li" else ""))

    def handle_endtag(self, tag):
        if self.hidden:
            if tag == self.hidden[-1]:
                self.hidden.pop()
        elif tag in self.blocks:
            self.parts.append("\n")

    def handle_data(self, data):
        if not self.hidden:
            self.parts.append(data)

    def text(self) -> str:
        lines = (re.sub(r"[^\S\n]+", " ", line).strip() for line in "".join(self.parts).splitlines())
        return "\n".join(line for line in lines if line)[:MAX_INSTRUCTIONS]


def instructions(value: Any) -> str | None:
    if not isinstance(value, str):
        return None
    parser = InstructionText()
    parser.feed(value[:MAX_INSTRUCTIONS * 4])
    parser.close()
    return parser.text()


def deadline(value: Any) -> str | None:
    if not isinstance(value, str):
        return None
    try:
        date = datetime.fromisoformat(value.replace("Z", "+00:00"))
        if date.tzinfo is not None:
            return date.astimezone(timezone.utc).isoformat().replace("+00:00", "Z")
    except (ValueError, OverflowError):
        pass
    return None


def submission_status(value: Any, account_id: str) -> str:
    # Canvas omits the included submission when the current user has none.
    if value is None:
        return "not_submitted"
    if not isinstance(value, dict) or (value.get("user_id") is not None and str(value["user_id"]) != account_id):
        return "unknown"
    if value.get("excused") is True:
        return "excused"
    state = value.get("workflow_state")
    if value.get("submitted_at"):
        return state if state in DONE else "submitted"
    if value.get("missing") is True:
        return "missing"
    if state in DONE:
        return state
    if state in ("unsubmitted", "untaken"):
        return "not_submitted"
    return "unknown"


def assignment_kind(row: dict) -> str:
    types = row.get("submission_types") or []
    if "online_quiz" in types or row.get("is_quiz_assignment") or row.get("quiz_id"):
        return "quiz"
    if "discussion_topic" in types or row.get("discussion_topic"):
        return "discussion"
    return "assignment"


def normalize(client: CanvasClient, course: dict, row: dict, kind: str, status: str, *,
              assignment_id: str | None = None) -> dict:
    ident = parse_id(row["id"])
    course_id = course["id"]
    # Preserve IDs from the previous importer for assignment-backed items.
    if assignment_id:
        record_id = f"{client.host}:{course_id}:{assignment_id}"
        path = f"assignments/{assignment_id}"
    else:
        record_id = f"{client.host}:{course_id}:{kind}:{ident}"
        path = f"{'quizzes' if kind == 'quiz' else 'discussion_topics'}/{ident}"
    return {
        "id": record_id,
        "sourceIds": [record_id],
        "title": str(row.get("name") or row.get("title") or "Untitled coursework"),
        "course": course["code"],
        "courseId": course_id,
        "dueAt": deadline(row.get("due_at")),
        "url": f"{client.origin}/courses/{course_id}/{path}",
        "kind": kind,
        "instructions": instructions(row.get("message" if kind == "discussion" and not assignment_id else "description")),
        "submissionStatus": status,
        "submitted": status in DONE,
    }


async def optional_pages(client, path, warnings, label, **kwargs):
    try:
        return await client.pages(path, **kwargs)
    except CanvasError as exc:
        if exc.code not in ("CANVAS_PERMISSION", "CANVAS_NOT_FOUND"):
            raise
        warnings.append(f"{label}: Canvas does not allow access. Existing coursework was kept.")
        return None


async def quiz_status(client, path, account_id, warnings, label) -> str:
    rows = await optional_pages(client, path, warnings, label, wrapper="quiz_submissions")
    if rows is None:
        return "unknown"
    mine = [row for row in rows if str(row.get("user_id")) == account_id]
    if any(row.get("workflow_state") == "complete" for row in mine):
        return "submitted"
    if any(row.get("workflow_state") == "pending_review" for row in mine):
        return "pending_review"
    if any(row.get("finished_at") for row in mine):
        return "submitted"
    if any(row.get("started_at") for row in mine):
        return "in_progress"
    return "not_submitted" if not rows or mine else "unknown"


def planner_submission_status(value: Any) -> str:
    # Planner overrides only change the user's planner, not actual submissions.
    if not isinstance(value, dict):
        return "unknown"
    if value.get("excused") is True:
        return "excused"
    if value.get("submitted") is True:
        return "graded" if value.get("graded") is True else "submitted"
    if value.get("missing") is True:
        return "missing"
    if value.get("graded") is True:
        return "graded"
    if value.get("submitted") is False:
        return "not_submitted"
    return "unknown"


async def planner_rows(client: CanvasClient, course_ids: list[str]) -> dict[str, list[dict] | None]:
    """Batch the optional fallback feed across courses; keep access checks intact."""
    now = datetime.now(timezone.utc).date()

    async def batch(ids: list[str]):
        try:
            rows = await client.pages("/api/v1/planner/items", {
                "context_codes[]": [f"course_{ident}" for ident in ids],
                "start_date": (now - timedelta(days=180)).isoformat(),
                "end_date": (now + timedelta(days=90)).isoformat(),
            })
        except CanvasError as exc:
            if exc.code not in ("CANVAS_PERMISSION", "CANVAS_NOT_FOUND"):
                raise
            if len(ids) == 1:
                return {ids[0]: None}
            # A denial for a combined request must not hide an accessible course.
            individual = await ordered_gather(*(batch([ident]) for ident in ids))
            return {key: value for result in individual for key, value in result.items()}
        grouped: dict[str, list[dict] | None] = {ident: [] for ident in ids}
        for row in rows:
            ident = str(row.get("course_id"))
            if ident in grouped:
                grouped[ident].append(row)
        return grouped

    # Keep query strings bounded while still combining typical student schedules.
    results = await ordered_gather(*(batch(course_ids[start:start + 25]) for start in range(0, len(course_ids), 25)))
    return {key: value for result in results for key, value in result.items()}


def planner_quizzes(
    client: CanvasClient, course: dict, assignment_records: dict[str, dict],
    linked: dict[tuple[str, str], str], by_id: dict[str, dict], rows: list[dict] | None,
) -> int | None:
    """Read only student-visible quiz items from the official Planner feed.

    A bounded window covers the recently completed and upcoming semesters.
    Assignment-backed quizzes stay authoritative; no hidden assignments or
    quiz questions are fetched. The feed does not guarantee complete coverage.
    """
    if rows is None:
        return None
    before = len(by_id)
    for entry in rows:
        if entry.get("plannable_type") != "quiz" or str(entry.get("course_id")) != course["id"]:
            continue
        row = entry.get("plannable")
        if not isinstance(row, dict) or row.get("published") is False:
            continue
        permissions = row.get("permissions")
        if isinstance(permissions, dict) and permissions.get("read") is False:
            continue
        try:
            ident = parse_id(entry.get("plannable_id"))
            if row.get("id") is not None and parse_id(row["id"]) != ident:
                continue
            assignment_id = parse_id(row["assignment_id"]) if row.get("assignment_id") else linked.get(("quiz", ident))
        except CanvasError:
            # Skip malformed optional metadata rather than creating an unstable ID.
            continue
        alias = f"{client.host}:{course['id']}:quiz:{ident}"
        if assignment_id:
            item = assignment_records.get(assignment_id)
            if item:
                item["kind"] = "quiz"
                if alias not in item["sourceIds"]:
                    item["sourceIds"].append(alias)
                if not item["instructions"]:
                    text = instructions(row.get("description"))
                    if text is not None:
                        item["instructions"] = text
            continue
        if row.get("quiz_type") in ("assignment", "graded_survey") or not row.get("title"):
            continue
        # Use due_at, not the Planner placement date (which may be a creation
        # date or a user-selected to-do date).
        item = normalize(client, course, {**row, "id": ident}, "quiz",
                         planner_submission_status(entry.get("submissions")))
        by_id[item["id"]] = item
    return len(by_id) - before


@dataclass
class Inventory:
    assignments: list[dict]
    quizzes: list[dict] | None
    quiz_denial: int | None
    discussions: list[dict] | None
    discussion_warnings: list[str]


async def course_inventory(client: CanvasClient, course: dict) -> Inventory:
    base = f"/api/v1/courses/{course['id']}"
    async def quizzes():
        try:
            return await client.pages(base + "/quizzes"), None
        except CanvasError as exc:
            if exc.code not in ("CANVAS_PERMISSION", "CANVAS_NOT_FOUND"):
                raise
            return None, exc.status

    discussion_warnings: list[str] = []
    assignments, (quiz_rows, quiz_denial), discussion_rows = await ordered_gather(
        client.pages(base + "/assignments", {"include[]": "submission", "override_assignment_dates": "true"}),
        quizzes(),
        optional_pages(client, base + "/discussion_topics", discussion_warnings, f"{course['code']} discussion topics"),
    )
    return Inventory(assignments, quiz_rows, quiz_denial, discussion_rows, discussion_warnings)


async def course_items(client: CanvasClient, course: dict, account_id: str, warnings: list[str],
                       inventory: Inventory, fallback: list[dict] | None) -> list[dict]:
    base = f"/api/v1/courses/{course['id']}"
    assignments, quiz_rows, quiz_denial, discussion_rows, discussion_warnings = (
        inventory.assignments, inventory.quizzes, inventory.quiz_denial, inventory.discussions, inventory.discussion_warnings,
    )
    by_id: dict[str, dict] = {}
    assignment_records: dict[str, dict] = {}
    linked: dict[tuple[str, str], str] = {}
    for row in assignments:
        if row.get("published") is False or row.get("workflow_state") == "unpublished":
            continue
        ident = parse_id(row.get("id"))
        kind = assignment_kind(row)
        item = normalize(client, course, row, kind, submission_status(row.get("submission"), account_id), assignment_id=ident)
        by_id[item["id"]] = item
        assignment_records[ident] = item
        if row.get("quiz_id"):
            quiz_id = parse_id(row["quiz_id"])
            linked[("quiz", quiz_id)] = ident
            item["sourceIds"].append(f"{client.host}:{course['id']}:quiz:{quiz_id}")
        discussion = row.get("discussion_topic")
        if isinstance(discussion, dict) and discussion.get("id"):
            discussion_id = parse_id(discussion["id"])
            linked[("discussion", discussion_id)] = ident
            item["sourceIds"].append(f"{client.host}:{course['id']}:discussion:{discussion_id}")

    for kind, rows in (("quiz", quiz_rows), ("discussion", discussion_rows)):
        if kind == "quiz" and quiz_denial is not None:
            additional = planner_quizzes(client, course, assignment_records, linked, by_id, fallback)
            assignment_count = sum(item["kind"] == "quiz" for item in assignment_records.values())
            detail = (f"{additional} additional from Planner (180 days back, 90 ahead)"
                      if additional is not None else "Planner also unavailable")
            warnings.append(
                f"{course['code']}: Quiz list unavailable ({quiz_denial}). "
                f"{assignment_count} assignment-backed quizzes; {detail}. "
                "Some standalone quizzes may be missing."
            )
            continue
        if kind == "discussion":
            warnings.extend(discussion_warnings)
        standalone_quizzes = []
        for row in rows or []:
            permissions = row.get("permissions")
            if row.get("published") is False or (isinstance(permissions, dict) and permissions.get("read") is False):
                continue
            if kind == "discussion" and (row.get("is_announcement") or row.get("subscription_hold") == "topic_is_announcement"):
                continue
            ident = parse_id(row.get("id"))
            assignment_id = parse_id(row["assignment_id"]) if row.get("assignment_id") else linked.get((kind, ident))
            if assignment_id:
                # Graded coursework uses the student's assignment override dates
                # and submission; never duplicate or invent invisible assignments.
                item = assignment_records.get(assignment_id)
                if item:
                    item["kind"] = kind
                    alias = f"{client.host}:{course['id']}:{kind}:{ident}"
                    if alias not in item["sourceIds"]:
                        item["sourceIds"].append(alias)
                    if not item["instructions"]:
                        source_text = instructions(row.get("description" if kind == "quiz" else "message"))
                        if source_text is not None:
                            item["instructions"] = source_text
                continue
            # A classic graded quiz should have an assignment counterpart.
            # If it is not accessible in the assignment inventory, do not
            # duplicate or bypass the student's assignment visibility.
            if kind == "quiz" and row.get("quiz_type") in ("assignment", "graded_survey"):
                warnings.append(f"{course['code']}: Some graded quizzes have no accessible assignment record.")
                continue
            if kind == "quiz":
                standalone_quizzes.append((ident, row))
                continue
            item = normalize(client, course, row, kind, "not_applicable")
            by_id[item["id"]] = item
        async def standalone(ident, row):
            quiz_warnings: list[str] = []
            status = await quiz_status(client, f"{base}/quizzes/{ident}/submissions", account_id, quiz_warnings,
                                       f"{course['code']} quiz submission status")
            return normalize(client, course, row, "quiz", status), quiz_warnings

        for item, quiz_warnings in await ordered_gather(*(standalone(ident, row) for ident, row in standalone_quizzes)):
            by_id[item["id"]] = item
            warnings.extend(quiz_warnings)
    return list(by_id.values())
