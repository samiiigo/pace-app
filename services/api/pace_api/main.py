"""Pace's centralized HTTP API."""
from contextlib import AsyncExitStack, asynccontextmanager

import httpx
from fastapi import Depends, FastAPI, HTTPException, Request, Response
from fastapi.exceptions import RequestValidationError
from fastapi.exception_handlers import request_validation_exception_handler
from fastapi.middleware.cors import CORSMiddleware

from .auth import Principal, TokenVerifier, current_user
from .web_auth import create_web_auth_router
from .config import Settings
from .canvas.routes import create_canvas_router, reply
from .sync.routes import create_sync_router
from .sync.store import PostgresSyncStore


def create_app(
    settings: Settings | None = None,
    transport: httpx.AsyncBaseTransport | None = None,
    sync_store=None,
) -> FastAPI:
    config = settings or Settings.from_env()

    @asynccontextmanager
    async def lifespan(app: FastAPI):
        async with httpx.AsyncClient(
            timeout=httpx.Timeout(5.0),
            limits=httpx.Limits(max_connections=50, max_keepalive_connections=20),
            follow_redirects=False,
            transport=transport,
        ) as client:
            app.state.analysis_usage = {}
            app.state.verifier = TokenVerifier(config, client)
            app.state.auth_http = client
            async with AsyncExitStack() as stack:
                app.state.analysis_http = await stack.enter_async_context(
                    httpx.AsyncClient(timeout=30, transport=transport)
                )
                app.state.sync_store = sync_store
                if sync_store is None and config.sync_api_dsn:
                    app.state.sync_store = await stack.enter_async_context(
                        PostgresSyncStore.connect(config.sync_api_dsn, config.sync_pool_size)
                    )
                yield

    app = FastAPI(title="Pace API", version="0.1.0", lifespan=lifespan)
    app.add_middleware(
        CORSMiddleware,
        allow_origins=list(config.cors_origins),
        allow_credentials=True,
        allow_methods=["GET", "POST"],
        allow_headers=["Authorization", "Content-Type"],
        expose_headers=["Retry-After", "Location"],
    )

    @app.exception_handler(RequestValidationError)
    async def validation_error(request: Request, exc: RequestValidationError):
        # Pydantic's normal validation errors can echo raw token inputs.
        if request.url.path.endswith("/assignment-plan"):
            return reply({"detail": "Use a title up to 500 characters and instructions up to 12,000 characters."}, 422)
        if request.url.path.startswith(("/v1/auth/", "/v1/native-auth/")):
            return reply({"detail": "Check your email, password and verification code."}, 422)
        if request.url.path.startswith("/v1/canvas/"):
            return reply({"error": "Check the Canvas site, token and selected courses.", "code": "CANVAS_INPUT"}, 422)
        return await request_validation_exception_handler(request, exc)

    app.include_router(create_web_auth_router(config))
    app.include_router(create_web_auth_router(config, native=True))
    app.include_router(create_canvas_router(config, transport))
    app.include_router(create_sync_router())

    @app.get("/health/live", tags=["health"])
    async def live():
        return {"status": "ok"}

    @app.get("/health/ready", tags=["health"])
    async def ready():
        if config.sync_api_dsn:
            try:
                await app.state.sync_store.ready()
            except Exception:
                raise HTTPException(503, "Synchronization storage unavailable") from None
        return {"status": "ready"}

    @app.get("/v1/me", response_model=Principal, tags=["auth"])
    async def me(response: Response, user: Principal = Depends(current_user)):
        response.headers["Cache-Control"] = "no-store"
        return user

    return app
