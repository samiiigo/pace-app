"""Runtime configuration; no user sessions or secrets in source."""
import os
import re
from dataclasses import dataclass
from urllib.parse import urlsplit


@dataclass(frozen=True)
class Settings:
    supabase_url: str
    publishable_key: str = ""
    cors_origins: tuple[str, ...] = ()
    canvas_personal_enabled: bool = False
    canvas_hosts: tuple[str, ...] = ("canvas.txstate.edu",)

    def __post_init__(self) -> None:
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
        return cls(
            supabase_url=os.environ.get("SUPABASE_URL", "").strip(),
            publishable_key=os.environ.get("SUPABASE_PUBLISHABLE_KEY", "").strip(),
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
