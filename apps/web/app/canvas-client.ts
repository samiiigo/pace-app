import type { CanvasDiscovery, CanvasSnapshot } from "./setup-data";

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

async function request(path = "", body?: CanvasRequest, signal?: AbortSignal) {
  const endpoint = canvasEndpoint();
  if (!endpoint) throw new CanvasRequestError("Configure Pace’s API to connect with Canvas.", 0);
  let response: Response;
  try {
    response = await fetch(endpoint + path, {
      method: body || path ? "POST" : "GET", signal, cache: "no-store",
      credentials: "include", redirect: "error",
      ...(body ? { headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) } : {}),
    });
  } catch {
    throw new CanvasRequestError("Pace API is unavailable. Check that the backend is running and try again.", 0);
  }
  const data = await response.json().catch(() => ({}));
  if (!response.ok) {
    const retry = response.headers.get("Retry-After");
    throw new CanvasRequestError((data.error ?? "Canvas sync failed. Try again.") +
      (response.status === 429 && retry ? ` Retry after ${retry} seconds.` : ""), response.status, data.code);
  }
  return data;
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
export async function disconnectCanvas() {
  await request("/disconnect");
}
