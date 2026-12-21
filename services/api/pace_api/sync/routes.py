"""Account-authenticated, cache-only reads and durable synchronization commands."""
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, Query, Request, Response

from ..auth import Principal, current_user
from ..canvas.client import logger
from .models import Connection, CourseworkPage, HiddenConnection, InactiveConnection, Operation, StalePage


def get_store(request: Request):
    store = getattr(request.app.state, "sync_store", None)
    if store is None:
        raise HTTPException(503, "Account synchronization is not configured", headers={"Cache-Control": "no-store"})
    return store


async def storage_call(awaitable):
    try:
        return await awaitable
    except HiddenConnection:
        raise HTTPException(404, "Connection or operation not found", headers={"Cache-Control": "no-store"}) from None
    except InactiveConnection:
        raise HTTPException(409, "Canvas connection is not ready to sync", headers={"Cache-Control": "no-store"}) from None
    except StalePage:
        raise HTTPException(409, "Coursework changed; restart pagination", headers={"Cache-Control": "no-store"}) from None
    except Exception:
        # Database exception details may include SQL parameters or credentials.
        logger.error("canvas.sync_store unavailable")
        raise HTTPException(503, "Synchronization storage is temporarily unavailable", headers={"Cache-Control": "no-store"}) from None


def create_sync_router() -> APIRouter:
    router = APIRouter(prefix="/v1", tags=["account-sync"])

    @router.get("/connections", response_model=list[Connection])
    async def connections(response: Response, user: Principal = Depends(current_user), store=Depends(get_store)):
        response.headers["Cache-Control"] = "no-store"
        return await storage_call(store.connections(user.id))

    @router.post("/connections/{connection_id}/sync", status_code=202, response_model=Operation)
    async def enqueue(connection_id: UUID, response: Response, user: Principal = Depends(current_user), store=Depends(get_store)):
        response.headers["Cache-Control"] = "no-store"
        operation = await storage_call(store.enqueue(user.id, connection_id))
        response.headers["Location"] = f"/v1/operations/{operation.id}"
        return operation

    @router.get("/operations/{operation_id}", response_model=Operation)
    async def operation(operation_id: UUID, response: Response, user: Principal = Depends(current_user), store=Depends(get_store)):
        response.headers["Cache-Control"] = "no-store"
        return await storage_call(store.operation(user.id, operation_id))

    @router.get("/connections/{connection_id}/coursework", response_model=CourseworkPage)
    async def coursework(connection_id: UUID, response: Response, user: Principal = Depends(current_user),
                         store=Depends(get_store), limit: int = Query(100, ge=1, le=200),
                         after: str | None = Query(None, max_length=600), revision: int | None = Query(None, ge=0)):
        response.headers["Cache-Control"] = "no-store"
        if after is not None and revision is None:
            raise HTTPException(422, "Provide the snapshot revision when requesting the next page")
        return await storage_call(store.coursework(user.id, connection_id, limit, after, revision))

    return router
