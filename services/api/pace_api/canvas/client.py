"""Read-only Canvas HTTP adapter. One credential and cookie jar per import."""
import asyncio
import logging
import math
import random
from contextlib import asynccontextmanager
from time import perf_counter
from datetime import datetime, timezone
from email.utils import parsedate_to_datetime
from typing import Any
from urllib.parse import parse_qsl, urljoin, urlsplit

import httpx

from .domain import CanvasError, parse_id

logger = logging.getLogger("uvicorn.error.pace.canvas")


def quota_header(response: httpx.Response, name: str) -> float | None:
    try:
        value = float(response.headers[name])
        return value if math.isfinite(value) else None
    except (KeyError, ValueError):
        return None


def endpoint_kind(url: str) -> str:
    # Never log the actual URL, query, course/user identifiers or credentials.
    path = urlsplit(url).path.removesuffix(".json")
    if path == "/api/v1/planner/items":
        return "planner"
    return path.rsplit("/", 1)[-1] if path.rsplit("/", 1)[-1] in {
        "profile", "courses", "assignments", "quizzes", "discussion_topics", "submissions",
    } else "other"


def origin_for(site: str, allowed_hosts: tuple[str, ...]) -> str:
    try:
        url = urlsplit(site.strip() if "://" in site else "https://" + site.strip())
        if (
            url.scheme == "https" and url.hostname in allowed_hosts
            and url.netloc == url.hostname and url.path in ("", "/")
            and not url.query and not url.fragment
        ):
            return f"https://{url.hostname}"
    except ValueError:
        pass
    raise CanvasError("Use an approved Canvas site (for example canvas.txstate.edu).", 400, "CANVAS_SITE")


def retry_seconds(response: httpx.Response, attempt: int) -> int:
    value = response.headers.get("retry-after")
    if value:
        try:
            return max(1, int(value))
        except ValueError:
            try:
                when = parsedate_to_datetime(value)
                return max(1, int((when - datetime.now(timezone.utc)).total_seconds()) + 1)
            except (ValueError, TypeError, OverflowError):
                pass
    return 2 ** attempt


class RequestGate:
    """One adaptive concurrency window shared by all requests in a snapshot."""

    def __init__(self, maximum: int):
        self.maximum = maximum
        self.window = min(2, maximum)
        self.active = 0
        self.priority_waiting = 0
        self.healthy = 0
        self.blocked_until = 0.0
        self.changed = asyncio.Condition()

    @asynccontextmanager
    async def slot(self, priority: bool = False):
        async with self.changed:
            if priority:
                self.priority_waiting += 1
            try:
                while True:
                    delay = self.blocked_until - asyncio.get_running_loop().time()
                    if delay > 0:
                        try:
                            await asyncio.wait_for(self.changed.wait(), timeout=delay)
                        except asyncio.TimeoutError:
                            pass
                    elif self.active < self.window and (priority or not self.priority_waiting):
                        self.active += 1
                        break
                    else:
                        await self.changed.wait()
            finally:
                if priority:
                    self.priority_waiting -= 1
                    self.changed.notify_all()
        try:
            yield
        finally:
            async with self.changed:
                self.active -= 1
                self.changed.notify_all()

    async def observe(self, response: httpx.Response, attempt: int) -> None:
        remaining = quota_header(response, "x-rate-limit-remaining")
        cost = quota_header(response, "x-request-cost") or 0
        throttled = response.status_code == 429 or (
            response.status_code == 403 and remaining is not None and remaining <= 0
        )
        async with self.changed:
            if throttled or (remaining is not None and remaining < max(100, 10 * cost)):
                self.window = 1
                self.healthy = 0
                if throttled:
                    wait = retry_seconds(response, attempt)
                    self.blocked_until = max(self.blocked_until, asyncio.get_running_loop().time() + wait + random.uniform(0, 0.25))
            elif (response.is_success or response.status_code in (403, 404)) and remaining is not None and remaining >= max(200, 20 * cost):
                # Grow slowly only when Canvas actually reports healthy quota.
                self.healthy += 1
                if self.healthy >= 5:
                    self.healthy = 0
                    self.window = min(self.maximum, self.window + 1)
            else:
                self.healthy = 0
            self.changed.notify_all()


async def ordered_gather(*awaitables):
    """Preserve ordering and cancel/drain sibling work on failure or cancellation."""
    tasks = [asyncio.ensure_future(value) for value in awaitables]
    try:
        return await asyncio.gather(*tasks)
    except BaseException:
        for task in tasks:
            task.cancel()
        await asyncio.gather(*tasks, return_exceptions=True)
        raise


class CanvasClient:
    def __init__(self, origin: str, token: str, http: httpx.AsyncClient, max_concurrency: int = 4):
        self.origin = origin
        self.host = urlsplit(origin).hostname
        self._http = http
        self._headers = {"Authorization": f"Bearer {token}", "Accept": "application/json"}
        self.request_count = 0
        self.rate_limit_count = 0
        self.gate = RequestGate(max_concurrency)

    async def get(self, url: str) -> httpx.Response:
        for attempt in range(3):
            # Finish courses whose inventories are already available rather than
            # queueing their final quiz-status reads behind every other course.
            async with self.gate.slot(priority=endpoint_kind(url) == "submissions"):
                start = perf_counter()
                self.request_count += 1
                try:
                    response = await self._http.get(url, headers=self._headers)
                except httpx.HTTPError:
                    logger.info("canvas.request endpoint=%s status=transport_error duration_ms=%.1f attempt=%d",
                                endpoint_kind(url), (perf_counter() - start) * 1000, attempt + 1)
                    raise CanvasError("Pace could not reach Canvas. Try again.") from None
                await self.gate.observe(response, attempt)
            remaining = quota_header(response, "x-rate-limit-remaining")
            logger.info("canvas.request endpoint=%s status=%d duration_ms=%.1f attempt=%d cost=%s quota_remaining=%s",
                        endpoint_kind(url), response.status_code, (perf_counter() - start) * 1000,
                        attempt + 1, quota_header(response, "x-request-cost"), remaining)
            if response.status_code == 401:
                raise CanvasError("Your Canvas token is expired, revoked or invalid. Generate a new token.", 401, "CANVAS_TOKEN_INVALID")
            # Some installations report throttling as 403 with zero quota.
            exhausted = remaining is not None and remaining <= 0
            if response.status_code == 429 or (response.status_code == 403 and exhausted):
                self.rate_limit_count += 1
                wait = retry_seconds(response, attempt)
                if attempt < 2 and wait <= 8:
                    # All concurrent work shares the gate's Retry-After cooldown.
                    continue
                raise CanvasError("Canvas is rate limiting requests. Wait and refresh again.", 429, "CANVAS_RATE_LIMIT", wait)
            if response.status_code == 403:
                raise CanvasError("Canvas denied access to this resource.", 403, "CANVAS_PERMISSION")
            if response.status_code == 404:
                raise CanvasError("Canvas resource is unavailable.", 404, "CANVAS_NOT_FOUND")
            if not response.is_success:
                raise CanvasError("Canvas could not load the requested resource.")
            return response
        raise AssertionError("Unreachable")

    @staticmethod
    def json(response: httpx.Response) -> Any:
        try:
            return response.json()
        except ValueError:
            raise CanvasError("Canvas returned an unexpected response.") from None

    async def profile(self) -> dict:
        profile = self.json(await self.get(self.origin + "/api/v1/users/self/profile"))
        if not isinstance(profile, dict):
            raise CanvasError("Canvas returned an unexpected profile.")
        return {"accountId": parse_id(profile.get("id")), "accountName": str(profile.get("name") or "Canvas student")[:300]}

    async def pages(self, path: str, params: dict[str, str | list[str]] | None = None,
                    wrapper: str | None = None) -> list[dict]:
        url = str(httpx.URL(self.origin + path, params={"per_page": "100", **(params or {})}))
        visited: set[str] = set()
        result: list[dict] = []
        while url:
            try:
                parsed = urlsplit(url)
            except ValueError:
                raise CanvasError("Canvas returned an unsupported pagination link.", 502, "CANVAS_PAGINATION") from None
            # Never send the token to another host, a redirect destination, or
            # another API endpoint supplied by an upstream pagination link.
            if (
                parsed.scheme != "https" or parsed.netloc != self.host
                or parsed.path not in (path, path + ".json") or parsed.fragment
                or any(k in ("access_token", "as_user_id") for k, _ in parse_qsl(parsed.query))
                or url in visited or len(visited) >= 100
            ):
                raise CanvasError("Canvas returned an unsupported pagination link or too many pages.", 502, "CANVAS_PAGINATION")
            visited.add(url)
            response = await self.get(url)
            data = self.json(response)
            if wrapper and isinstance(data, dict):
                data = data.get(wrapper)
            if not isinstance(data, list) or any(not isinstance(item, dict) for item in data):
                raise CanvasError("Canvas returned an unexpected list.")
            result.extend(data)
            next_url = response.links.get("next", {}).get("url")
            try:
                url = urljoin(url, next_url) if next_url else ""
            except ValueError:
                raise CanvasError("Canvas returned an unsupported pagination link.", 502, "CANVAS_PAGINATION") from None
        return result

    async def active_courses(self) -> list[dict]:
        rows = await self.pages("/api/v1/courses", {
            "enrollment_state": "active", "enrollment_type": "student",
        })
        courses = {}
        for row in rows:
            if row.get("access_restricted_by_date") or row.get("workflow_state") in ("completed", "deleted", "unpublished"):
                continue
            if not row.get("id") or not row.get("name"):
                continue
            ident = parse_id(row["id"])
            courses[ident] = {
                "id": ident,
                "name": str(row["name"]),
                "code": str(row.get("course_code") or row["name"]),
            }
        return list(courses.values())
