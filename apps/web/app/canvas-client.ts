import type { CanvasCourseUpdate, CanvasDiscovery, CanvasSnapshot } from "./setup-data";

function canvasEndpoint() {
  const base = process.env.NEXT_PUBLIC_PACE_API_BASE_URL ??
    (process.env.NODE_ENV === "development" ? "http://127.0.0.1:8000" : "");
  try {
    const url = new URL(base);
    const local = ["localhost", "127.0.0.1"];
    if (url.username || url.password || url.search || url.hash ||
        (url.protocol !== "https:" && !(url.protocol === "http:" && local.includes(url.hostname)))) return null;
    // Loopback ports may differ, but cookie-backed requests must be same-site.
    if (typeof window !== "undefined" && local.includes(window.location.hostname) && local.includes(url.hostname)) {
      url.hostname = window.location.hostname;
    }
    return new URL("/v1/canvas/personal", url).href;
  } catch { return null; }
}

export class CanvasRequestError extends Error {
  constructor(message: string, public status: number, public code?: string) { super(message); }
}

type CanvasRequest = {
  site: string;
  token?: string;
  expectedAccountId?: string;
  courseIds?: string[];
  remember?: boolean;
  refreshExisting?: boolean;
};

async function requestResponse(path = "", body?: CanvasRequest, signal?: AbortSignal, accept?: string) {
  const endpoint = canvasEndpoint();
  if (!endpoint) throw new CanvasRequestError("Configure Pace’s API to connect with Canvas.", 0);
  let response: Response;
  try {
    response = await fetch(endpoint + path, {
      method: body || path ? "POST" : "GET", signal, cache: "no-store",
      credentials: "include", redirect: "error",
      ...(body ? { headers: { "Content-Type": "application/json", ...(accept ? { Accept: accept } : {}) }, body: JSON.stringify(body) } : {}),
    });
  } catch {
    throw new CanvasRequestError("Pace API is unavailable. Check that the backend is running and try again.", 0);
  }
  if (!response.ok) {
    const data = await response.json().catch(() => ({}));
    const retry = response.headers.get("Retry-After");
    throw new CanvasRequestError((data.error ?? "Canvas sync failed. Try again.") +
      (response.status === 429 && retry ? ` Retry after ${retry} seconds.` : ""), response.status, data.code);
  }
  return response;
}

async function request(path = "", body?: CanvasRequest, signal?: AbortSignal) {
  return (await requestResponse(path, body, signal)).json();
}

export async function canvasAvailability(signal?: AbortSignal): Promise<{ enabled: boolean }> {
  return request("", undefined, signal);
}
export async function discoverCanvas(body: CanvasRequest, signal?: AbortSignal): Promise<CanvasDiscovery> {
  return request("", body, signal);
}
export async function syncCanvas(body: CanvasRequest & { courseIds: string[] }, signal?: AbortSignal): Promise<CanvasSnapshot> {
  return request("", body, signal);
}

const STREAM = "application/x-ndjson";

export async function readCanvasStream(response: Response, onCourse: (update: CanvasCourseUpdate) => void):
  Promise<{ snapshot: CanvasSnapshot; count: number }> {
  // Old backend revisions may still return a single complete JSON snapshot.
  if (!response.headers.get("Content-Type")?.includes(STREAM)) {
    const snapshot: CanvasSnapshot = await response.json();
    return { snapshot, count: snapshot.assignments.length };
  }
  const reader = response.body?.getReader();
  if (!reader) throw new CanvasRequestError("Canvas sync did not return coursework. Try again.", 502);
  const decoder = new TextDecoder();
  let pending = "";
  let count = 0;
  let completed = 0;
  let total: number | undefined;
  const courses = new Set<string>();
  const incomplete = () => new CanvasRequestError("Canvas sync ended early. Try again.", 502);
  try {
    while (true) {
      const { value, done } = await reader.read();
      if (done) throw incomplete();
      pending += decoder.decode(value, { stream: true });
      let boundary: number;
      while ((boundary = pending.indexOf("\n")) !== -1) {
        const line = pending.slice(0, boundary);
        pending = pending.slice(boundary + 1);
        if (!line.trim()) continue;
        let event;
        try { event = JSON.parse(line); } catch { throw incomplete(); }
        if (!event || typeof event !== "object") throw incomplete();
        if (event.type === "error") {
          const retry = event.status === 429 && event.retryAfter ? ` Retry after ${event.retryAfter} seconds.` : "";
          throw new CanvasRequestError((event.error ?? "Canvas sync failed.") + retry, event.status, event.code);
        }
        if (event.type === "course") {
          if (typeof event.courseId !== "string" || courses.has(event.courseId) ||
              !Array.isArray(event.assignments) || !Number.isInteger(event.total) ||
              event.completed !== completed + 1 || event.completed > event.total ||
              (total !== undefined && total !== event.total)) throw incomplete();
          courses.add(event.courseId);
          completed = event.completed;
          total = event.total;
          onCourse(event);
          count += event.assignments.length;
        } else if (event.type === "complete") {
          if (event.count !== count || (total !== undefined && completed !== total) ||
              !event.snapshot || !Array.isArray(event.snapshot.assignments) || event.snapshot.assignments.length) throw incomplete();
          return { snapshot: event.snapshot, count };
        } else {
          throw incomplete();
        }
      }
    }
  } finally {
    try { await reader.cancel(); } catch { /* Stream may already be closed or aborted. */ }
    reader.releaseLock();
  }
}

export async function refreshCanvasStream(body: CanvasRequest & { courseIds: string[] },
  onCourse: (update: CanvasCourseUpdate) => void, signal?: AbortSignal) {
  return readCanvasStream(await requestResponse("", body, signal, STREAM), onCourse);
}
export async function disconnectCanvas() {
  await request("/disconnect");
}
