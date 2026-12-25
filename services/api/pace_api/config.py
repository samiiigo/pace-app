"""Runtime configuration; no user sessions or secrets in source."""
import os
import re
from dataclasses import dataclass, field
from pathlib import Path
from urllib.parse import urlsplit

from dotenv import dotenv_values

from cryptography.fernet import Fernet


@dataclass(frozen=True)
class Settings:
    supabase_url: str
    publishable_key: str = ""
    cors_origins: tuple[str, ...] = ()
    canvas_personal_enabled: bool = False
    canvas_hosts: tuple[str, ...] = ("canvas.txstate.edu",)

    canvas_connection_key: str = field(default="", repr=False)
    canvas_max_concurrency: int = 4
    sync_api_dsn: str = field(default="", repr=False)
    sync_worker_dsn: str = field(default="", repr=False)
    sync_credential_key: str = field(default="", repr=False)
    sync_pool_size: int = 4
    openrouter_key: str = field(default="", repr=False)
    openrouter_model: str = "openai/gpt-4.1-mini"
    local_ai: bool = False

    def __post_init__(self) -> None:
        if not 1 <= self.canvas_max_concurrency <= 4:
            raise ValueError("PACE_CANVAS_MAX_CONCURRENCY must be between 1 and 4")
        if not 1 <= self.sync_pool_size <= 20:
            raise ValueError("PACE_SYNC_POOL_SIZE must be between 1 and 20")
        if self.sync_credential_key:
            try:
                Fernet(self.sync_credential_key.encode())
            except (ValueError, TypeError):
                raise ValueError("PACE_SYNC_CREDENTIAL_KEY must be a Fernet key") from None
        if self.canvas_connection_key:
            try:
                Fernet(self.canvas_connection_key.encode())
            except (ValueError, TypeError):
                raise ValueError("PACE_CANVAS_CONNECTION_KEY must be a Fernet key") from None
        url = urlsplit(self.supabase_url)
        if (
            url.scheme != "https" or not url.hostname
            or url.username or url.password or url.path not in ("", "/")
            or url.query or url.fragment
        ):
            raise ValueError("SUPABASE_URL must be an HTTPS project origin")
        if self.publishable_key and not self.publishable_key.startswith("sb_publishable_"):
            raise ValueError("SUPABASE_PUBLISHABLE_KEY must be a publishable key")
        for host in self.canvas_hosts:
            if not re.fullmatch(r"[a-z0-9](?:[a-z0-9.-]*[a-z0-9])?", host) or "." not in host:
                raise ValueError("PACE_CANVAS_HOSTS must contain exact DNS hostnames")
        for origin in self.cors_origins:
            parsed = urlsplit(origin)
            if (
                parsed.scheme not in ("https", "http") or not parsed.hostname
                or parsed.path or parsed.query or parsed.fragment
                or parsed.username or parsed.password or "*" in origin
                or (parsed.scheme == "http" and parsed.hostname not in ("localhost", "127.0.0.1"))
            ):
                raise ValueError("PACE_CORS_ORIGINS must contain exact HTTPS or local origins")

    @property
    def issuer(self) -> str:
        return self.supabase_url.rstrip("/") + "/auth/v1"

    @classmethod
    def from_env(cls) -> "Settings":
        connection_key = os.environ.get("PACE_CANVAS_CONNECTION_KEY", "").strip()
        # Uvicorn's reload parent may predate a newly generated local key.
        if not connection_key and os.environ.get("PACE_PERSONAL_CANVAS_IMPORT") == "1":
            local_env = Path(__file__).resolve().parents[1] / ".env"
            connection_key = (dotenv_values(local_env).get("PACE_CANVAS_CONNECTION_KEY") or "").strip()
        return cls(
            supabase_url=os.environ.get("SUPABASE_URL", "").strip(),
            openrouter_key=os.environ.get("OPENROUTER_API_KEY", "").strip(),
            openrouter_model=os.environ.get("OPENROUTER_MODEL", "").strip() or "openai/gpt-4.1-mini",
            local_ai=os.environ.get("PACE_LOCAL_AI") == "1",
            publishable_key=os.environ.get("SUPABASE_PUBLISHABLE_KEY", "").strip(),
            canvas_connection_key=connection_key,
            sync_api_dsn=os.environ.get("PACE_SYNC_API_DSN", "").strip(),
            sync_worker_dsn=os.environ.get("PACE_SYNC_WORKER_DSN", "").strip(),
            sync_credential_key=os.environ.get("PACE_SYNC_CREDENTIAL_KEY", "").strip(),
            sync_pool_size=int(os.environ.get("PACE_SYNC_POOL_SIZE", "4")),
            canvas_max_concurrency=int(os.environ.get("PACE_CANVAS_MAX_CONCURRENCY", "4")),
            canvas_personal_enabled=os.environ.get("PACE_PERSONAL_CANVAS_IMPORT", "0") == "1",
            canvas_hosts=tuple(
                host.strip().lower()
                for host in os.environ.get("PACE_CANVAS_HOSTS", "canvas.txstate.edu").split(",")
                if host.strip()
            ),
            cors_origins=tuple(
                origin.strip()
                for origin in os.environ.get("PACE_CORS_ORIGINS", "").split(",")
                if origin.strip()
            ),
        )
