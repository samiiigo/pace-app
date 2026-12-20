"""Personal preview HTTP boundary; future OAuth grants use the same adapter."""
import asyncio
import re
from datetime import datetime, timezone
from typing import Literal

import httpx
from fastapi import APIRouter, Request
from fastapi.responses import JSONResponse
from pydantic import BaseModel, ConfigDict, Field, SecretStr, field_validator

from ..config import Settings
from .client import CanvasClient, origin_for
from .domain import CanvasError
from .coursework import course_items


class PersonalImport(BaseModel):
    model_config = ConfigDict(extra="forbid")
    site: str = Field(min_length=1, max_length=300)
    token: SecretStr = Field(min_length=1, max_length=512)
    courseIds: list[str] | None = Field(default=None, min_length=1, max_length=100)
    expectedAccountId: str | None = None

    @field_validator("token")
    @classmethod
    def valid_token(cls, token):
        if not re.fullmatch(r"[\x21-\x7e]{1,512}", token.get_secret_value()):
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
    assignments: list[CanvasItem]
    warnings: list[str]


def reply(data: dict, status: int = 200, retry_after: int | None = None) -> JSONResponse:
    headers = {"Cache-Control": "no-store", "Pragma": "no-cache"}
    if retry_after is not None:
        headers["Retry-After"] = str(retry_after)
    return JSONResponse(data, status_code=status, headers=headers)


def create_canvas_router(config: Settings, transport: httpx.AsyncBaseTransport | None = None) -> APIRouter:
    router = APIRouter(prefix="/v1/canvas", tags=["canvas"])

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
            # A dedicated client per import prevents cookie/credential sharing.
            # Sequential calls avoid Canvas's concurrent-request quota penalty.
            async with httpx.AsyncClient(
                timeout=httpx.Timeout(12.0),
                follow_redirects=False,
                transport=transport,
                trust_env=False,
            ) as http:
                data = await asyncio.wait_for(
                    snapshot(CanvasClient(origin, body.token.get_secret_value(), http), body),
                    timeout=120,
                )
                result_type = CanvasDiscovery if body.courseIds is None else CanvasSnapshot
                return reply(result_type.model_validate(data).model_dump())
        except CanvasError as exc:
            return reply({"error": str(exc), "code": exc.code}, exc.status, exc.retry_after)
        except asyncio.TimeoutError:
            return reply({"error": "Canvas took too long. Try refreshing fewer courses at a time.", "code": "CANVAS_TIMEOUT"}, 504)

    return router


async def snapshot(client: CanvasClient, body: PersonalImport) -> dict:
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
    if len(chosen) != len(selected):
        raise CanvasError("Your active courses changed. Reload the course list first.", 409, "CANVAS_COURSES_CHANGED")
    warnings: list[str] = []
    items = []
    for course in chosen:
        items.extend(await course_items(client, course, account["accountId"], warnings))
    # No partially-written server state. Only a finished snapshot is returned.
    return {
        "host": client.host,
        **account,
        "courseIds": [course["id"] for course in chosen],
        "importedAt": datetime.now(timezone.utc).isoformat().replace("+00:00", "Z"),
        "assignments": items,
        "warnings": list(dict.fromkeys(warnings)),
    }
