"""Independently scalable Canvas worker and scheduled dispatcher.

No FastAPI BackgroundTasks: work survives API restarts and browser disconnects.
"""
import argparse
import asyncio
import logging
from datetime import datetime, timedelta, timezone
import random

import httpx
from cryptography.fernet import Fernet, InvalidToken
from dotenv import load_dotenv

from ..canvas.client import CanvasClient, logger, origin_for
from ..canvas.domain import CanvasError
from ..canvas.routes import CanvasSnapshot, PersonalImport, snapshot
from ..config import Settings
from .models import Claim, SyncWorkerStore
from .store import PostgresSyncStore


class CanvasFetcher:
    """Consumes only account-owned encrypted OAuth grants, never preview cookies."""

    def __init__(self, store: SyncWorkerStore, config: Settings, transport=None):
        self.store = store
        self.config = config
        self.cipher = Fernet(config.sync_credential_key.encode())
        self.transport = transport

    async def __call__(self, claim: Claim) -> CanvasSnapshot:
        grant = await self.store.grant(claim)
        # Refresh-token exchange is gated on institutional OAuth approval.
        # Never use an expired access token or fall back to a personal token.
        if grant is None or grant.expires_at <= datetime.now(timezone.utc) + timedelta(seconds=120):
            raise CanvasError("An approved OAuth grant is required.", 401, "OAUTH_GRANT_REQUIRED")
        try:
            token = self.cipher.decrypt(grant.access_ciphertext.encode()).decode()
        except (InvalidToken, UnicodeError):
            raise CanvasError("The OAuth grant cannot be decrypted.", 401, "OAUTH_GRANT_INVALID") from None
        origin = origin_for(claim.host, self.config.canvas_hosts)
        body = PersonalImport(site=claim.host, expectedAccountId=claim.account_id,
                              courseIds=claim.course_ids, refreshExisting=True)
        async with httpx.AsyncClient(timeout=httpx.Timeout(12), follow_redirects=False,
                                    trust_env=False, transport=self.transport) as http:
            client = CanvasClient(origin, token, http, max_concurrency=self.config.canvas_max_concurrency)
            return CanvasSnapshot.model_validate(await asyncio.wait_for(snapshot(client, body), timeout=120))


def retry_delay(attempts: int, retry_after: int | None = None) -> int:
    # Retry-After is a lower bound. Do not let retries synchronize across replicas.
    return max(retry_after or 0, min(300, 2 ** attempts * 5)) + random.randint(0, 5)


async def process_claim(store: SyncWorkerStore, claim: Claim, fetch) -> bool:
    try:
        result = await fetch(claim)
        return await store.complete(claim, result)
    except CanvasError as exc:
        reconnect = exc.status == 401 or exc.code == "CANVAS_ACCOUNT_MISMATCH"
        retry = retry_delay(claim.attempts, exc.retry_after) if exc.status in (408, 429, 500, 502, 503, 504) else None
        return await store.fail(claim, exc.code, retry, reconnect)
    except asyncio.TimeoutError:
        return await store.fail(claim, "CANVAS_TIMEOUT", retry_delay(claim.attempts), False)
    except Exception:
        logger.error("canvas.worker unexpected_failure")
        return await store.fail(claim, "SYNC_FAILED", retry_delay(claim.attempts), False)


async def work_loop(store, fetch, once: bool = False):
    while True:
        try:
            claim = await store.claim()
            if claim:
                await process_claim(store, claim, fetch)
            if once:
                return
            if claim:
                continue
        except Exception:
            logger.error("canvas.worker storage_unavailable")
            if once:
                raise RuntimeError("Canvas sync storage unavailable") from None
        await asyncio.sleep(2 + random.random())


async def scheduler_loop(store, once: bool = False):
    while True:
        try:
            await store.enqueue_due()
            if once:
                return
        except Exception:
            logger.error("canvas.dispatcher storage_unavailable")
            if once:
                raise RuntimeError("Canvas sync storage unavailable") from None
        await asyncio.sleep(30 + random.random() * 10)


async def main(args):
    config = Settings.from_env()
    if not config.sync_worker_dsn:
        raise SystemExit("Configure PACE_SYNC_WORKER_DSN with the restricted worker login.")
    if not args.scheduler and not config.sync_credential_key:
        raise SystemExit("Configure PACE_SYNC_CREDENTIAL_KEY with the server-only grant key.")
    async with PostgresSyncStore.connect(config.sync_worker_dsn, config.sync_pool_size) as store:
        if args.scheduler:
            await scheduler_loop(store, args.once)
        else:
            fetch = CanvasFetcher(store, config)
            await asyncio.gather(*(work_loop(store, fetch, args.once) for _ in range(args.slots)))


if __name__ == "__main__":
    load_dotenv()
    logging.basicConfig(level=logging.INFO)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--scheduler", action="store_true", help="Enqueue due connections instead of consuming jobs")
    parser.add_argument("--once", action="store_true", help="Run a single claim or dispatcher pass")
    parser.add_argument("--slots", type=int, default=2, choices=range(1, 9), help="Bound concurrent connections per worker process")
    asyncio.run(main(parser.parse_args()))
