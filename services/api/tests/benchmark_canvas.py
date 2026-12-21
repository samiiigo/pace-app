"""Reproducible synthetic Canvas sync benchmark (no network or credentials).

Run from services/api:
    python tests/benchmark_canvas.py --delay-ms 100 --runs 3
    python tests/benchmark_canvas.py --delay-ms 100 --runs 3 --concurrency 1
"""
import argparse
import asyncio
import inspect
import statistics
from time import perf_counter

import httpx

from pace_api.canvas.client import CanvasClient
from pace_api.canvas.routes import PersonalImport, snapshot

HOST = "canvas.example.edu"
USER = "7"


async def run_once(delay, restricted, concurrency, course_count, quota):
    courses = [str(100 + i) for i in range(course_count)]
    requests = active = peak = 0
    first_course = None

    async def handler(request):
        nonlocal requests, active, peak
        requests += 1
        active += 1
        peak = max(peak, active)
        try:
            await asyncio.sleep(delay)
            path = request.url.path
            if path == "/api/v1/users/self/profile":
                return httpx.Response(200, json={"id": int(USER), "name": "Synthetic student"})
            if path == "/api/v1/courses":
                return httpx.Response(200, json=[{"id": int(c), "name": f"Course {c}"} for c in courses])
            if path == "/api/v1/planner/items":
                contexts = request.url.params.get_list("context_codes[]")
                return httpx.Response(200, json=[
                    {"course_id": int(ctx.removeprefix("course_")), "plannable_type": "quiz", "plannable_id": 21,
                     "plannable": {"id": 21, "title": "Practice quiz", "quiz_type": "practice_quiz"},
                     "submissions": {"submitted": True}}
                    for ctx in contexts
                ])
            if path.endswith("/assignments"):
                return httpx.Response(200, json=[
                    {"id": i, "name": f"Assignment {i}", "description": "<p>Read and write.</p>"}
                    for i in range(1, 11)
                ])
            if path.endswith("/quizzes"):
                if restricted:
                    return httpx.Response(403)
                return httpx.Response(200, json=[{"id": 21, "title": "Practice quiz", "quiz_type": "practice_quiz"}])
            if path.endswith("/submissions"):
                return httpx.Response(200, json={"quiz_submissions": [{"user_id": int(USER), "workflow_state": "complete"}]})
            if path.endswith("/discussion_topics"):
                return httpx.Response(200, json=[{"id": 31, "title": "Discussion", "message": "<p>Discuss.</p>"}])
            raise AssertionError(f"Unexpected mock request: {path}")
        finally:
            active -= 1

    async def mock_handler(request):
        response = await handler(request)
        if quota is not None:
            response.headers.update({"X-Rate-Limit-Remaining": str(quota), "X-Request-Cost": "2"})
        return response

    async with httpx.AsyncClient(transport=httpx.MockTransport(mock_handler)) as http:
        kwargs = {} if concurrency is None else {"max_concurrency": concurrency}
        client = CanvasClient(f"https://{HOST}", "synthetic-token", http, **kwargs)
        body = PersonalImport(site=HOST, expectedAccountId=USER, courseIds=courses)
        started = perf_counter()

        def on_course(*_):
            nonlocal first_course
            if first_course is None:
                first_course = perf_counter() - started

        kwargs = {"on_course": on_course} if "on_course" in inspect.signature(snapshot).parameters else {}
        result = await snapshot(client, body, **kwargs)
        elapsed = perf_counter() - started
    assert len(result["assignments"]) == course_count * 12
    assert len({item["id"] for item in result["assignments"]}) == course_count * 12
    assert active == 0
    return elapsed, first_course, requests, peak


async def main(args):
    for restricted in (False, True):
        results = [await run_once(args.delay_ms / 1000, restricted, args.concurrency, args.courses, args.remaining_quota)
                   for _ in range(args.runs)]
        elapsed = statistics.median(row[0] for row in results)
        firsts = [row[1] for row in results if row[1] is not None]
        first = f"{statistics.median(firsts):.3f}s" if firsts else "not available"
        print(f"{'restricted quiz lists' if restricted else 'accessible quiz lists'}: "
              f"median={elapsed:.3f}s first_course={first} requests={results[0][2]} "
              f"peak_concurrency={max(row[3] for row in results)}", flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--delay-ms", type=float, default=100)
    parser.add_argument("--runs", type=int, default=3)
    parser.add_argument("--concurrency", type=int, choices=range(1, 5))
    parser.add_argument("--courses", type=int, default=5, choices=range(1, 101))
    parser.add_argument("--remaining-quota", type=float, help="Simulate Canvas rate-limit remaining headers")
    args = parser.parse_args()
    if args.delay_ms < 0 or args.runs < 1:
        parser.error("Delay must be nonnegative and runs must be positive")
    asyncio.run(main(args))
