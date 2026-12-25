"""Web and native sessions backed by Supabase Auth; no Pace session store."""
import base64
import hashlib
import re
import secrets
from typing import Annotated, Literal
from urllib.parse import urlencode

import httpx
from fastapi import APIRouter, Depends, HTTPException, Request
from fastapi.responses import JSONResponse
from pydantic import BaseModel, Field, SecretStr

from .analysis import AssignmentText, analyze
from .auth import unavailable
from .config import Settings

ACCESS = "pace_auth_access"
REFRESH = "pace_auth_refresh"
COOKIE_PATH = "/v1/auth"
PKCE = "pace_auth_pkce"
NATIVE_REDIRECT = "app.pace.planner://auth/callback"
REFRESH_LIFETIME = 30 * 24 * 3600


class Email(BaseModel):
    email: Annotated[str, Field(min_length=3, max_length=254, pattern=r"^[^\s@]+@[^\s@]+\.[^\s@]+$")]


class Credentials(Email):
    password: Annotated[SecretStr, Field(min_length=1, max_length=256)]


class NewCredentials(Email):
    password: Annotated[SecretStr, Field(min_length=8, max_length=256)]


class Verification(Email):
    code: Annotated[SecretStr, Field(min_length=6, max_length=10)]


class Recovery(Verification, NewCredentials):
    pass


class OAuthStart(BaseModel):
    provider: Literal["google", "azure"]
    challenge: Annotated[str | None, Field(pattern=r"^[A-Za-z0-9_-]{43}$")] = None


class OAuthFinish(BaseModel):
    code: Annotated[SecretStr, Field(min_length=1, max_length=1024)]
    verifier: Annotated[SecretStr | None, Field(min_length=43, max_length=128)] = None


class NativeTokens(BaseModel):
    accessToken: Annotated[SecretStr | None, Field(min_length=1, max_length=16384)] = None
    refreshToken: Annotated[SecretStr | None, Field(min_length=1, max_length=3500)] = None


def reply(data: dict, status: int = 200) -> JSONResponse:
    return JSONResponse(data, status_code=status, headers={"Cache-Control": "no-store", "Pragma": "no-cache"})


def create_web_auth_router(config: Settings, *, native: bool = False) -> APIRouter:
    async def approved_origin(request: Request):
        # Cookies are only accepted via explicit same-site web origins.
        # Check even endpoints that are otherwise anonymous (login CSRF).
        if native:
            # Native token responses must never be served to browser fetches.
            if request.headers.get("origin") is not None or request.headers.get("content-type", "").split(";")[0] != "application/json":
                raise HTTPException(403, "Use the native Pace client", headers={"Cache-Control": "no-store"})
        elif request.headers.get("origin") not in config.cors_origins:
            raise HTTPException(403, "This web origin is not approved", headers={"Cache-Control": "no-store"})
        if not config.publishable_key and not request.url.path.endswith("/assignment-plan"):
            raise HTTPException(503, "Pace sign-in is not configured yet", headers={"Cache-Control": "no-store"})

    router = APIRouter(prefix="/v1/native-auth" if native else COOKIE_PATH, tags=["native auth" if native else "web auth"], dependencies=[Depends(approved_origin)])

    @router.post("/assignment-plan")
    async def assignment_plan(request: Request, assignment: AssignmentText):
        if native:
            scheme, _, token = request.headers.get("authorization", "").partition(" ")
            if scheme.lower() != "bearer":
                token = ""
        else:
            token = request.cookies.get(ACCESS)
        if token:
            user = await request.app.state.verifier.verify(token)
            owner = str(user.id)
        elif (config.local_ai and request.client and request.client.host in ("127.0.0.1", "::1")
              and request.url.hostname in ("localhost", "127.0.0.1", "::1")
              and (native or request.headers.get("origin", "").startswith(("http://localhost:", "http://127.0.0.1:")))):
            owner = "local-preview"
        else:
            return reply({"detail": "Sign in to generate a plan or enable local AI preview on the server."}, 401)
        return reply(await analyze(request, config, owner, assignment))

    async def provider(request: Request, path: str, *, body=None, token=None, method="POST"):
        headers = {"apikey": config.publishable_key, "Cookie": ""}
        if token:
            headers["Authorization"] = f"Bearer {token}"
        try:
            result = await request.app.state.auth_http.request(
                method, config.issuer + path, json=body, headers=headers
            )
        except httpx.HTTPError:
            raise unavailable() from None
        if result.status_code == 429:
            raise HTTPException(429, "Too many attempts. Please wait and try again.",
                                headers={"Cache-Control": "no-store"})
        if result.status_code >= 500 or 300 <= result.status_code < 400:
            raise unavailable()
        return result

    def data(result):
        try:
            value = result.json()
            if isinstance(value, dict):
                return value
        except ValueError:
            pass
        raise unavailable()

    def secure(request):
        return request.headers["origin"].startswith("https://")

    def clear(request, response):
        if native:
            return response
        for name in (ACCESS, REFRESH, PKCE):
            response.delete_cookie(name, path=COOKIE_PATH, httponly=True,
                                   secure=secure(request), samesite="strict")
        return response

    async def session(request, result):
        payload = data(result)
        access, refresh, expires = (payload.get(k) for k in ("access_token", "refresh_token", "expires_in"))
        if (not isinstance(access, str) or not isinstance(refresh, str) or
            not isinstance(expires, int) or not 0 < expires <= 86400 or
            not access or not refresh or len(access) > 3500 or len(refresh) > 3500):
            raise unavailable()
        # Never authorize using provider-supplied profile metadata or a decoded JWT.
        user = await request.app.state.verifier.verify(access)
        if native:
            return reply({"user": user.model_dump(mode="json"), "accessToken": access, "refreshToken": refresh, "expiresIn": expires})
        response = reply({"user": user.model_dump(mode="json"), "expiresIn": expires})
        for name, value, lifetime in ((ACCESS, access, expires), (REFRESH, refresh, REFRESH_LIFETIME)):
            response.set_cookie(name, value, max_age=lifetime, path=COOKIE_PATH,
                                httponly=True, secure=secure(request), samesite="strict")
        return response

    @router.post("/login")
    async def login(request: Request, credentials: Credentials):
        result = await provider(request, "/token?grant_type=password", body={
            "email": credentials.email, "password": credentials.password.get_secret_value(),
        })
        if not result.is_success:
            if data(result).get("error_code") == "email_not_confirmed":
                return reply({"detail": "Verify your email before signing in.", "code": "EMAIL_UNCONFIRMED"}, 403)
            return reply({"detail": "Incorrect email or password."}, 401)
        return await session(request, result)

    @router.post("/signup")
    async def signup(request: Request, credentials: NewCredentials):
        result = await provider(request, "/signup", body={
            "email": credentials.email, "password": credentials.password.get_secret_value(),
        })
        if not result.is_success:
            code = data(result).get("error_code")
            if code == "weak_password":
                return reply({"detail": "Choose a stronger password."}, 400)
            if code not in ("user_already_exists", "email_exists"):
                return reply({"detail": "Unable to create an account. Check your details and try again."}, 400)
        elif data(result).get("access_token"):
            # Honors the project's confirmation settings.
            return await session(request, result)
        return reply({"verificationRequired": True})

    @router.post("/verify")
    async def verify(request: Request, verification: Verification):
        result = await provider(request, "/verify", body={
            "email": verification.email, "token": verification.code.get_secret_value(), "type": "email",
        })
        if not result.is_success:
            return reply({"detail": "That code is invalid or expired. Request another code."}, 400)
        return await session(request, result)

    @router.post("/resend")
    async def resend(request: Request, details: Email):
        await provider(request, "/resend", body={"email": details.email, "type": "signup"})
        return reply({"sent": True})

    @router.post("/recover")
    async def recover(request: Request, details: Email):
        await provider(request, "/recover", body={"email": details.email})
        return reply({"sent": True})

    @router.post("/reset")
    async def reset(request: Request, details: Recovery):
        result = await provider(request, "/verify", body={
            "email": details.email, "token": details.code.get_secret_value(), "type": "recovery",
        })
        if not result.is_success:
            return reply({"detail": "That recovery code is invalid or expired. Request another code."}, 400)
        access = data(result).get("access_token")
        if not isinstance(access, str):
            raise unavailable()
        await request.app.state.verifier.verify(access)
        try:
            updated = await provider(request, "/user", method="PUT", token=access,
                                     body={"password": details.password.get_secret_value()})
        finally:
            # Never persist a recovery session. Revoke it after use.
            await provider(request, "/logout?scope=local", token=access)
        if not updated.is_success:
            return reply({"detail": "Unable to update password. Request a new code and choose a stronger password."}, 400)
        return clear(request, reply({"reset": True}))

    async def refresh(request, token):
        return await provider(request, "/token?grant_type=refresh_token", body={"refresh_token": token})

    @router.post("/oauth/start")
    async def oauth_start(request: Request, details: OAuthStart):
        if native:
            if not details.challenge:
                return reply({"detail": "PKCE challenge is required."}, 400)
            challenge = details.challenge
            redirect = NATIVE_REDIRECT
        else:
            verifier = secrets.token_urlsafe(48)
            challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).decode().rstrip("=")
            redirect = request.headers["origin"] + "/login"
        params = {"provider": details.provider, "redirect_to": redirect,
                  "code_challenge": challenge, "code_challenge_method": "s256"}
        if details.provider == "azure":
            params["scopes"] = "email"
        response = reply({"url": config.issuer + "/authorize?" + urlencode(params)})
        if not native:
            response.set_cookie(PKCE, verifier, path=COOKIE_PATH, max_age=600,
                                httponly=True, secure=secure(request), samesite="strict")
        return response

    @router.post("/oauth/finish")
    async def oauth_finish(request: Request, details: OAuthFinish):
        verifier = details.verifier.get_secret_value() if native and details.verifier else request.cookies.get(PKCE) if not native else None
        if not verifier or not re.fullmatch(r"[A-Za-z0-9._~-]{43,128}", verifier):
            return reply({"detail": "Sign-in expired. Start again."}, 400)
        result = await provider(request, "/token?grant_type=pkce", body={
            "auth_code": details.code.get_secret_value(), "code_verifier": verifier,
        })
        response = await session(request, result) if result.is_success else reply({"detail": "Could not complete sign-in. Start again."}, 400)
        if not native:
            response.delete_cookie(PKCE, path=COOKIE_PATH, httponly=True,
                                   secure=secure(request), samesite="strict")
        return response

    @router.post("/session")
    async def restore(request: Request, tokens: NativeTokens | None = None):
        if native and (tokens is None or not tokens.accessToken or not tokens.refreshToken):
            return reply({"user": None})
        access = tokens.accessToken.get_secret_value() if native and tokens and tokens.accessToken else None if native else request.cookies.get(ACCESS)
        if access:
            try:
                user = await request.app.state.verifier.verify(access)
                return reply({"user": user.model_dump(mode="json")})
            except HTTPException as exc:
                if exc.status_code != 401:
                    raise
        token = tokens.refreshToken.get_secret_value() if native and tokens and tokens.refreshToken else None if native else request.cookies.get(REFRESH)
        if token and len(token) <= 3500:
            result = await refresh(request, token)
            if result.is_success:
                return await session(request, result)
        return clear(request, reply({"user": None}))

    @router.post("/logout")
    async def logout(request: Request, tokens: NativeTokens | None = None):
        access = tokens.accessToken.get_secret_value() if native and tokens and tokens.accessToken else None if native else request.cookies.get(ACCESS)
        refresh_token = tokens.refreshToken.get_secret_value() if native and tokens and tokens.refreshToken else None if native else request.cookies.get(REFRESH)
        if access:
            try:
                await request.app.state.verifier.verify(access)
            except HTTPException as exc:
                if exc.status_code != 401:
                    raise
                access = None
        if not access and refresh_token and len(refresh_token) <= 3500:
            result = await refresh(request, refresh_token)
            if result.is_success:
                access = data(result).get("access_token")
        if access:
            result = await provider(request, "/logout?scope=local", token=access)
            if not result.is_success and result.status_code not in (401, 403):
                raise unavailable()
        return clear(request, reply({"signedOut": True}))

    return router
