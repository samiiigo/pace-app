export type PaceUser = { id: string; email: string | null };
export type AuthResult = { user?: PaceUser | null; verificationRequired?: boolean; url?: string };

export class AuthError extends Error {
  constructor(message: string, public code?: string) { super(message); }
}

export function authEndpoint() {
  const base = process.env.NEXT_PUBLIC_PACE_API_BASE_URL ??
    (process.env.NODE_ENV === "development" ? "http://127.0.0.1:8000" : "");
  try {
    const url = new URL(base);
    const local = ["localhost", "127.0.0.1"];
    if (url.username || url.password || url.search || url.hash ||
      url.pathname !== "/" || (url.protocol !== "https:" && !(url.protocol === "http:" && local.includes(url.hostname)))) return null;
    if (local.includes(window.location.hostname) && local.includes(url.hostname)) url.hostname = window.location.hostname;
    return new URL("/v1/auth/", url).href;
  } catch { return null; }
}

export async function authRequest(path: "login" | "signup" | "verify" | "resend" | "recover" | "reset" | "session" | "logout" | "oauth/start" | "oauth/finish",
  body?: Record<string, string>): Promise<AuthResult> {
  const endpoint = authEndpoint();
  if (!endpoint) throw new AuthError("Pace’s API is not configured.");
  const execute = async () => {
    let response: Response;
    try {
      response = await fetch(endpoint + path, {
        method: "POST", credentials: "include", redirect: "error", cache: "no-store",
        headers: { "Content-Type": "application/json" }, body: JSON.stringify(body ?? {}),
        signal: AbortSignal.timeout(15000),
      });
    } catch { throw new AuthError("Couldn’t reach Pace. Check your connection and try again."); }
    const data = await response.json().catch(() => ({}));
    if (!response.ok) throw new AuthError(typeof data.detail === "string" ? data.detail : "Couldn’t complete sign-in.", data.code);
    return data;
  };
  // Serialize browser cookie rotation with login/logout in other tabs.
  return navigator.locks ? navigator.locks.request("pace.auth.session.v1", execute) : execute();
}
