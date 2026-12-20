"""Verify Supabase access tokens and construct a trusted Pace principal."""
import asyncio
import time
from typing import Any
from uuid import UUID

import httpx
import jwt
from fastapi import Depends, HTTPException, Request
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from pydantic import BaseModel

from .config import Settings

ALGORITHMS = ("ES256", "RS256")
REQUIRED = ["iss", "aud", "exp", "iat", "sub", "role", "session_id"]
bearer = HTTPBearer(auto_error=False)


class Principal(BaseModel):
    id: UUID
    email: str | None = None


def unauthorized() -> HTTPException:
    return HTTPException(
        status_code=401,
        detail="Invalid or missing access token",
        headers={"WWW-Authenticate": "Bearer", "Cache-Control": "no-store"},
    )


def unavailable() -> HTTPException:
    return HTTPException(
        status_code=503,
        detail="Authentication provider temporarily unavailable",
        headers={"Cache-Control": "no-store"},
    )


class TokenVerifier:
    """Cache only public signing keys, never user sessions.

    Each replica has its own short-lived cache. A lock and refresh cooldown
    prevent concurrent requests or unrecognized key IDs from flooding Auth.
    """

    def __init__(self, settings: Settings, client: httpx.AsyncClient):
        self.settings = settings
        self.client = client
        self._keys: dict[str, jwt.PyJWK] = {}
        self._expires_at = 0.0
        self._retry_at = 0.0
        self._lock = asyncio.Lock()

    async def _key(self, kid: str, alg: str) -> jwt.PyJWK:
        async with self._lock:
            now = time.monotonic()
            key = self._keys.get(kid)
            if now < self._expires_at and key is not None:
                if key.algorithm_name != alg:
                    raise unauthorized()
                return key
            if now < self._retry_at:
                if now >= self._expires_at:
                    raise unavailable()
                raise unauthorized()
            self._retry_at = now + 10
            try:
                response = await self.client.get(
                    self.settings.issuer + "/.well-known/jwks.json"
                )
                response.raise_for_status()
                keys = response.json()["keys"]
                if not isinstance(keys, list):
                    raise ValueError("Invalid JWKS")
                new_keys = {}
                for item in keys:
                    if not isinstance(item, dict):
                        raise ValueError("Invalid JWK")
                    if item.get("alg") not in ALGORITHMS or item.get("use", "sig") != "sig":
                        continue
                    if not isinstance(item.get("kid"), str) or item["kid"] in new_keys:
                        raise ValueError("Invalid signing key ID")
                    new_keys[item["kid"]] = jwt.PyJWK.from_dict(item)
            except (httpx.HTTPError, ValueError, TypeError, KeyError, jwt.PyJWTError):
                raise unavailable() from None
            self._keys = new_keys
            self._expires_at = time.monotonic() + 300
            key = new_keys.get(kid)
            if key is None or key.algorithm_name != alg:
                raise unauthorized()
            return key

    async def verify(self, token: str) -> Principal:
        if not token or len(token) > 16384:
            raise unauthorized()
        try:
            header = jwt.get_unverified_header(token)
            alg = header.get("alg")
            if alg in ALGORITHMS:
                kid = header.get("kid")
                if not isinstance(kid, str) or not kid or len(kid) > 256:
                    raise unauthorized()
                key = await self._key(kid, alg)
                claims = jwt.decode(
                    token, key.key, algorithms=[alg],
                    audience="authenticated", issuer=self.settings.issuer,
                    options={"require": REQUIRED},
                )
            elif alg == "HS256":
                # Never import a shared signing secret. Let the trusted Auth
                # service validate legacy tokens, then check their user claims.
                claims = await self._verify_legacy(token)
            else:
                raise unauthorized()
            if claims["role"] != "authenticated" or claims.get("is_anonymous", False) is not False:
                raise unauthorized()
            user_id = UUID(claims["sub"])
            UUID(claims["session_id"])
            email = claims.get("email")
            return Principal(id=user_id, email=email if isinstance(email, str) else None)
        except (jwt.PyJWTError, ValueError, TypeError, KeyError, AttributeError, OverflowError):
            raise unauthorized() from None

    async def _verify_legacy(self, token: str) -> dict[str, Any]:
        if not self.settings.publishable_key:
            raise unauthorized()
        # Reject malformed or obviously invalid claims before contacting Auth.
        # These claims are NOT trusted unless the provider confirms this token.
        claims = jwt.decode(
            token, algorithms=["HS256"], audience="authenticated",
            issuer=self.settings.issuer,
            options={
                "verify_signature": False, "verify_exp": True,
                "verify_iat": True, "verify_nbf": True, "verify_aud": True,
                "verify_iss": True, "verify_sub": True, "require": REQUIRED,
            },
        )
        try:
            response = await self.client.get(
                self.settings.issuer + "/user",
                headers={
                    "apikey": self.settings.publishable_key,
                    "Authorization": f"Bearer {token}",
                },
            )
            if response.status_code in (400, 401, 403):
                raise unauthorized()
            if response.status_code != 200:
                raise unavailable()
            user = response.json()
            if not isinstance(user, dict) or user.get("id") != claims["sub"]:
                raise unauthorized()
        except (httpx.HTTPError, ValueError):
            raise unavailable() from None
        return claims


async def current_user(
    request: Request,
    credentials: HTTPAuthorizationCredentials | None = Depends(bearer),
) -> Principal:
    """Require authentication on any future account-owned route."""
    if credentials is None:
        raise unauthorized()
    return await request.app.state.verifier.verify(credentials.credentials)
