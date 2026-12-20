"""Pace's centralized HTTP API."""
from contextlib import asynccontextmanager

import httpx
from fastapi import Depends, FastAPI, Request, Response
from fastapi.exceptions import RequestValidationError
from fastapi.exception_handlers import request_validation_exception_handler
from fastapi.middleware.cors import CORSMiddleware

from .auth import Principal, TokenVerifier, current_user
from .config import Settings
from .canvas.routes import create_canvas_router, reply


def create_app(
    settings: Settings | None = None,
    transport: httpx.AsyncBaseTransport | None = None,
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
            app.state.verifier = TokenVerifier(config, client)
            yield

    app = FastAPI(title="Pace API", version="0.1.0", lifespan=lifespan)
    app.add_middleware(
        CORSMiddleware,
        allow_origins=list(config.cors_origins),
        allow_credentials=False,
        allow_methods=["GET", "POST"],
        allow_headers=["Authorization", "Content-Type"],
        expose_headers=["Retry-After"],
    )

    @app.exception_handler(RequestValidationError)
    async def validation_error(request: Request, exc: RequestValidationError):
        # Pydantic's normal validation errors can echo raw token inputs.
        if request.url.path.startswith("/v1/canvas/"):
            return reply({"error": "Check the Canvas site, token and selected courses.", "code": "CANVAS_INPUT"}, 422)
        return await request_validation_exception_handler(request, exc)

    app.include_router(create_canvas_router(config, transport))

    @app.get("/health/live", tags=["health"])
    async def live():
        return {"status": "ok"}

    @app.get("/health/ready", tags=["health"])
    async def ready():
        return {"status": "ready"}

    @app.get("/v1/me", response_model=Principal, tags=["auth"])
    async def me(response: Response, user: Principal = Depends(current_user)):
        response.headers["Cache-Control"] = "no-store"
        return user

    return app
