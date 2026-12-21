"""Personal preview HTTP boundary; future OAuth grants use the same adapter."""
import asyncio
import json
import re
from datetime import datetime, timezone
from typing import Callable, Literal
from time import perf_counter
from urllib.parse import urlsplit

from cryptography.fernet import Fernet, InvalidToken

import httpx
from fastapi import APIRouter, Request
from fastapi.responses import JSONResponse, StreamingResponse
from pydantic import BaseModel, ConfigDict, Field, SecretStr, field_validator

from ..config import Settings
from .client import CanvasClient, logger, origin_for, ordered_gather
from .domain import CanvasError
from .coursework import course_inventory, course_items, planner_rows


class PersonalImport(BaseModel):
    model_config = ConfigDict(extra="forbid")
    site: str = Field(min_length=1, max_length=300)
    token: SecretStr | None = Field(default=None, min_length=1, max_length=512)
    remember: bool = False
    refreshExisting: bool = False
    courseIds: list[str] | None = Field(default=None, min_length=1, max_length=100)
    expectedAccountId: str | None = None

    @field_validator("token")
    @classmethod
    def valid_token(cls, token):
        if token is not None and not re.fullmatch(r"[\x21-\x7e]{1,512}", token.get_secret_value()):
            raise ValueError("Invalid Canvas token format")
        return token

    @field_validator("courseIds")
    @classmethod
    def valid_courses(cls, ids):
        if ids is not None and (
            len(ids) != len(set(ids)) or any(not re.fullmatch(r"[1-9][0-9]{0,19}", value) for value in ids)
        ):
            raise ValueError("Select up to 100 unique active courses")
        return ids

    @field_validator("expectedAccountId")
    @classmethod
    def valid_account(cls, value):
        if value is not None and not re.fullmatch(r"[1-9][0-9]{0,19}", value):
            raise ValueError("Invalid Canvas account identifier")
        return value


class CanvasCourse(BaseModel):
    id: str
    name: str
    code: str


class CanvasDiscovery(BaseModel):
    host: str
    accountId: str
    accountName: str
    courses: list[CanvasCourse]


class CanvasItem(BaseModel):
    id: str
    sourceIds: list[str]
    title: str
    course: str
    courseId: str
    dueAt: str | None
    url: str
    kind: Literal["assignment", "quiz", "discussion"]
    instructions: str | None
    submissionStatus: Literal[
        "submitted", "graded", "excused", "pending_review", "missing",
        "not_submitted", "not_applicable", "in_progress", "unknown",
    ]
    submitted: bool


class CanvasSnapshot(BaseModel):
    host: str
    accountId: str
    accountName: str
    courseIds: list[str]
    importedAt: str
    courses: list[CanvasCourse]
    assignments: list[CanvasItem]
    warnings: list[str]


def reply(data: dict, status: int = 200, retry_after: int | None = None) -> JSONResponse:
    headers = {"Cache-Control": "no-store", "Pragma": "no-cache"}
    if retry_after is not None:
        headers["Retry-After"] = str(retry_after)
    return JSONResponse(data, status_code=status, headers=headers)


COOKIE = "pace_canvas_connection"
COOKIE_PATH = "/v1/canvas/personal"
CONNECTION_TTL = 90 * 24 * 60 * 60
STREAM_MEDIA_TYPE = "application/x-ndjson"


def create_canvas_router(config: Settings, transport: httpx.AsyncBaseTransport | None = None) -> APIRouter:
    router = APIRouter(prefix="/v1/canvas", tags=["canvas"])

    cipher = Fernet(config.canvas_connection_key.encode()) if config.canvas_connection_key else None

    def approved_web(request: Request) -> bool:
        return request.headers.get("origin") in config.cors_origins

    async def run_snapshot(origin, token, body, on_course=None):
        # Dedicated credential/cookie jar and quota gate for each import.
        async with httpx.AsyncClient(
            timeout=httpx.Timeout(12.0), follow_redirects=False, transport=transport, trust_env=False,
        ) as http:
            client = CanvasClient(origin, token, http, max_concurrency=config.canvas_max_concurrency)
            started = perf_counter()
            outcome = "failed"
            try:
                data = await asyncio.wait_for(snapshot(client, body, on_course), timeout=120)
                outcome = "success"
                return data
            finally:
                logger.info("canvas.sync mode=%s outcome=%s courses=%d requests=%d throttles=%d duration_ms=%.1f",
                            "discovery" if body.courseIds is None else "snapshot", outcome,
                            len(body.courseIds or []), client.request_count, client.rate_limit_count,
                            (perf_counter() - started) * 1000)

    async def stream_snapshot(origin, token, body):
        queue: asyncio.Queue = asyncio.Queue()
        completed = 0

        def course_ready(host, account_id, course_id, items, total):
            nonlocal completed
            completed += 1
            queue.put_nowait({"type": "course", "host": host, "accountId": account_id,
                              "courseId": course_id, "completed": completed, "total": total,
                              "assignments": [CanvasItem.model_validate(item).model_dump() for item in items]})

        async def produce():
            try:
                data = CanvasSnapshot.model_validate(await run_snapshot(origin, token, body, course_ready)).model_dump()
                count = len(data.pop("assignments"))
                queue.put_nowait({"type": "complete", "snapshot": {**data, "assignments": []}, "count": count})
            except CanvasError as exc:
                queue.put_nowait({"type": "error", "error": str(exc), "status": exc.status,
                                  "code": exc.code, "retryAfter": exc.retry_after})
            except asyncio.TimeoutError:
                queue.put_nowait({"type": "error", "error": "Canvas took too long. Try refreshing fewer courses at a time.",
                                  "status": 504, "code": "CANVAS_TIMEOUT"})
            except Exception:
                # Do not log an exception body that could contain private coursework.
                logger.error("canvas.stream unexpected_failure")
                queue.put_nowait({"type": "error", "error": "Canvas sync failed. Try again.",
                                  "status": 502, "code": "CANVAS_SYNC_FAILED"})

        producer = asyncio.create_task(produce())
        try:
            while True:
                event = await queue.get()
                yield json.dumps(event, separators=(",", ":")) + "\n"
                if event["type"] in ("complete", "error"):
                    break
        finally:
            producer.cancel()
            await asyncio.gather(producer, return_exceptions=True)

    @router.post("/personal/disconnect")
    async def disconnect(request: Request):
        if not approved_web(request):
            return reply({"error": "This web origin is not approved.", "code": "CANVAS_ORIGIN"}, 403)
        response = reply({"disconnected": True})
        response.delete_cookie(COOKIE, path=COOKIE_PATH, httponly=True, samesite="strict",
                               secure=request.url.scheme == "https")
        return response

    @router.get("/personal")
    async def availability():
        return reply({"enabled": config.canvas_personal_enabled})

    if not config.canvas_personal_enabled:
        @router.post("/personal")
        async def disabled_import():
            return reply({"error": "Personal Canvas import is disabled.", "code": "CANVAS_PREVIEW_DISABLED"}, 403)
        return router

    @router.post("/personal", response_model=CanvasDiscovery | CanvasSnapshot)
    async def personal_import(body: PersonalImport, request: Request):
        if request.headers.get("content-type", "").split(";")[0].strip().lower() != "application/json":
            return reply({"error": "Send a JSON request from Pace.", "code": "CANVAS_INPUT"}, 400)
        origin_header = request.headers.get("origin")
        if origin_header is not None and origin_header not in config.cors_origins:
            return reply({"error": "This web origin is not approved.", "code": "CANVAS_ORIGIN"}, 403)
        try:
            origin = origin_for(body.site, config.canvas_hosts)
            if (body.remember or body.token is None) and approved_web(request) and not cipher:
                raise CanvasError("Pace can’t access saved connections. Configure the Canvas connection key and restart the API.", 503, "CANVAS_REMEMBER_UNAVAILABLE")
            if body.remember and (not approved_web(request) or not body.token or body.courseIds is None):
                raise CanvasError("Remembering Canvas requires the configured private web preview. Check the API connection settings.", 400, "CANVAS_REMEMBER_UNAVAILABLE")
            token = body.token.get_secret_value() if body.token else None
            if token is None:
                if not cipher or not approved_web(request) or not body.expectedAccountId:
                    raise CanvasError("Reconnect Canvas to continue syncing.", 401, "CANVAS_RECONNECT_REQUIRED")
                try:
                    saved = json.loads(cipher.decrypt(request.cookies.get(COOKIE, "").encode(), ttl=CONNECTION_TTL))
                    if (saved["origin"] != origin_header or saved["host"] != urlsplit(origin).hostname
                        or saved["accountId"] != body.expectedAccountId):
                        raise ValueError("Connection mismatch")
                    token = saved["token"]
                except (InvalidToken, ValueError, KeyError, TypeError):
                    raise CanvasError("Your saved Canvas connection is missing or expired. Reconnect Canvas.", 401, "CANVAS_RECONNECT_REQUIRED") from None
            if (STREAM_MEDIA_TYPE in [value.strip() for value in request.headers.get("accept", "").split(",")]
                    and body.refreshExisting and body.courseIds is not None and body.token is None):
                # Initial import, token replacement and iOS retain atomic JSON.
                return StreamingResponse(stream_snapshot(origin, token, body), media_type=STREAM_MEDIA_TYPE,
                                         headers={"Cache-Control": "no-store", "Pragma": "no-cache",
                                                  "X-Accel-Buffering": "no"})
            data = await run_snapshot(origin, token, body)
            result_type = CanvasDiscovery if body.courseIds is None else CanvasSnapshot
            response = reply(result_type.model_validate(data).model_dump())
            if body.remember:
                encrypted = cipher.encrypt(json.dumps({
                    "host": data["host"], "accountId": data["accountId"],
                    "origin": origin_header, "token": token,
                }).encode()).decode()
                response.set_cookie(COOKIE, encrypted, max_age=CONNECTION_TTL,
                                    path=COOKIE_PATH, httponly=True, samesite="strict",
                                    secure=request.url.scheme == "https")
            return response
        except CanvasError as exc:
            return reply({"error": str(exc), "code": exc.code}, exc.status, exc.retry_after)
        except asyncio.TimeoutError:
            return reply({"error": "Canvas took too long. Try refreshing fewer courses at a time.", "code": "CANVAS_TIMEOUT"}, 504)

    return router


async def snapshot(client: CanvasClient, body: PersonalImport,
                   on_course: Callable | None = None) -> dict:
    account = await client.profile()
    if body.expectedAccountId and body.expectedAccountId != account["accountId"]:
        raise CanvasError("This token belongs to a different Canvas account. Use the original account or create a new workspace.", 409, "CANVAS_ACCOUNT_MISMATCH")
    if body.courseIds is not None and body.expectedAccountId is None:
        raise CanvasError("Load your active courses before importing.", 400, "CANVAS_INPUT")
    courses = await client.active_courses()
    if body.courseIds is None:
        return {"host": client.host, **account, "courses": courses}

    selected = set(body.courseIds)
    chosen = [course for course in courses if course["id"] in selected]
    warnings: list[str] = []
    if len(chosen) != len(selected):
        if not body.refreshExisting:
            raise CanvasError("Your active courses changed. Reload the course list first.", 409, "CANVAS_COURSES_CHANGED")
        warnings.append("Some selected courses are no longer active. Existing coursework was kept; review your selection in Settings.")
    inventories = [asyncio.create_task(course_inventory(client, course)) for course in chosen]

    async def read_fallbacks():
        results = await asyncio.gather(*inventories)
        return await planner_rows(client, [course["id"] for course, inventory in zip(chosen, results)
                                          if inventory.quiz_denial is not None])

    fallback_task = asyncio.create_task(read_fallbacks())

    async def read_course(course, inventory_task):
        inventory = await inventory_task
        course_warnings: list[str] = []
        fallback = (await fallback_task).get(course["id"]) if inventory.quiz_denial is not None else None
        items = await course_items(client, course, account["accountId"], course_warnings,
                                   inventory, fallback)
        if on_course:
            on_course(client.host, account["accountId"], course["id"], items, len(chosen))
        return items, course_warnings

    try:
        results = await ordered_gather(*(read_course(course, inventory) for course, inventory in zip(chosen, inventories)),
                                       fallback_task)
    finally:
        for task in inventories:
            task.cancel()
        await asyncio.gather(*inventories, return_exceptions=True)
    items = []
    for course_records, course_warnings in results[:-1]:
        items.extend(course_records)
        warnings.extend(course_warnings)
    # No partially-written server state; the full response remains atomic.
    return {
        "host": client.host,
        **account,
        "courseIds": body.courseIds,
        "courses": courses,
        "importedAt": datetime.now(timezone.utc).isoformat().replace("+00:00", "Z"),
        "assignments": items,
        "warnings": list(dict.fromkeys(warnings)),
    }
