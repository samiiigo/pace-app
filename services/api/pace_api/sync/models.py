"""Small contracts shared by API, storage and the standalone worker."""
from datetime import datetime
from typing import Literal, Protocol
from uuid import UUID

from pydantic import BaseModel, Field

from ..canvas.routes import CanvasCourse, CanvasItem, CanvasSnapshot


class Connection(BaseModel):
    id: UUID
    host: str
    account_id: str
    course_ids: list[str]
    state: Literal["active", "paused", "reconnect"]
    snapshot_revision: int
    last_synced_at: datetime | None


class Operation(BaseModel):
    id: UUID
    connection_id: UUID
    state: Literal["queued", "running", "succeeded", "failed", "canceled"]
    requested_at: datetime
    started_at: datetime | None = None
    finished_at: datetime | None = None
    error_code: str | None = None


class CourseworkPage(BaseModel):
    connection: Connection
    courses: list[CanvasCourse]
    warnings: list[str]
    items: list[CanvasItem]
    next_cursor: str | None = None


class Claim(BaseModel):
    id: UUID
    connection_id: UUID
    owner_id: UUID
    generation: int
    lease_token: UUID
    attempts: int
    host: str
    account_id: str
    course_ids: list[str]


class Grant(BaseModel):
    access_ciphertext: str = Field(repr=False)
    expires_at: datetime


class HiddenConnection(Exception):
    """Unknown or not owned; both return 404."""


class InactiveConnection(Exception):
    """Known connection cannot sync yet."""


class StalePage(Exception):
    """The snapshot changed while the client was paging."""


class SyncReader(Protocol):
    async def connections(self, owner: UUID) -> list[Connection]: ...
    async def enqueue(self, owner: UUID, connection: UUID) -> Operation: ...
    async def operation(self, owner: UUID, operation: UUID) -> Operation: ...
    async def coursework(self, owner: UUID, connection: UUID, limit: int,
                         after: str | None, revision: int | None) -> CourseworkPage: ...


class SyncWorkerStore(Protocol):
    async def enqueue_due(self) -> int: ...
    async def claim(self) -> Claim | None: ...
    async def grant(self, claim: Claim) -> Grant | None: ...
    async def complete(self, claim: Claim, snapshot: CanvasSnapshot) -> bool: ...
    async def fail(self, claim: Claim, code: str, retry_seconds: int | None, reconnect: bool) -> bool: ...
