"use client";

import { createContext, useCallback, useContext, useEffect, useRef, useState, type FormEvent, type ReactNode } from "react";
import { usePathname, useRouter } from "next/navigation";
import { AuthError, authRequest, type PaceUser } from "../auth-client";
import { WorkspaceProvider } from "./workspace";
import { Icon } from "./icons";

const previewEnabled = process.env.NODE_ENV === "development";
const previewKey = "pace.auth.local-preview";
const changeKey = "pace.auth.changed";
const nextKey = "pace.auth.oauth.next";
type Identity = { user: PaceUser | null; preview: boolean; signOut: () => Promise<void> };
const AuthContext = createContext<Identity | null>(null);
export function useAuth() {
  const value = useContext(AuthContext);
  if (!value) throw new Error("Authentication provider is missing");
  return value;
}
function announceChange() {
  try { localStorage.setItem(changeKey, crypto.randomUUID()); } catch { /* Session remains on the server. */ }
}
function Brand() {
  return <div className="auth-brand"><span className="brand-mark"><Icon name="clock" width={23} height={23} /></span>Pace</div>;
}
function Frame({ children, footer }: { children: ReactNode; footer?: ReactNode }) {
  return <main className={footer ? "auth-shell auth-shell-preview" : "auth-shell"}>
    <section className="auth-panel"><Brand />{children}</section>
    {footer && <footer className="auth-footer">{footer}</footer>}
  </main>;
}

function safeDestination() {
  try {
    const next = new URLSearchParams(window.location.search).get("next") || sessionStorage.getItem(nextKey);
    if (!next || !next.startsWith("/") || /^\/[/\\]/.test(next)) return "/today";
    const url = new URL(next, window.location.origin);
    if (url.origin !== window.location.origin || !/^\/(today|inbox(?:\/[^/]+)?|week|settings(?:\/[^/]+)?|activity|focus|setup)$/.test(url.pathname)) return "/today";
    return url.pathname + url.search;
  } catch { return "/today"; }
}

export function AuthGate({ children }: { children: ReactNode }) {
  const router = useRouter();
  const pathname = usePathname();
  const [user, setUser] = useState<PaceUser | null>(null);
  const [preview, setPreview] = useState(false);
  const [loading, setLoading] = useState(true);
  const [problem, setProblem] = useState("");
  const [checked, setChecked] = useState(false);
  const restoreVersion = useRef(0);
  const started = useRef(false);

  const restore = useCallback(async () => {
    const version = ++restoreVersion.current;
    try {
      const result = await authRequest("session");
      if (version !== restoreVersion.current) return;
      setUser(result.user ?? null);
      setProblem("");
    } catch (error) {
      if (version !== restoreVersion.current) return;
      setUser(null);
      setProblem(error instanceof Error ? error.message : "Unable to check your session.");
    } finally { if (version === restoreVersion.current) { setLoading(false); setChecked(true); } }
  }, []);

  useEffect(() => {
    if (started.current) return;
    started.current = true;
    const query = new URLSearchParams(window.location.search);
    const code = pathname === "/login" ? query.get("code") : null;
    if (code || (pathname === "/login" && (query.has("error") || window.location.hash))) {
      // Remove the one-time code/error from the address bar before any requests.
      window.history.replaceState(null, "", "/login");
      if (!code) { setProblem("Social sign-in was not completed. Try again."); setLoading(false); setChecked(true); return; }
      void (async () => {
        try {
          const result = await authRequest("oauth/finish", { code });
          const restored = await authRequest("session");
          if (!result.user || restored.user?.id !== result.user.id) throw new AuthError("Unable to restore the new session.");
          setUser(restored.user); announceChange();
        } catch (error) { setProblem(error instanceof Error ? error.message : "Social sign-in failed."); }
        finally { setChecked(true); setLoading(false); }
      })();
      return;
    }
    try {
      if (previewEnabled && sessionStorage.getItem(previewKey) === "1") {
        setPreview(true); setLoading(false); setChecked(true); return;
      }
    } catch { /* Local preview is optional. */ }
    void restore();
  }, [restore, pathname]);

  useEffect(() => {
    if (preview) return;
    const onStorage = (event: StorageEvent) => {
      if (event.key === changeKey) {
        // Hide old account data immediately while checking the new session.
        setUser(null); setLoading(true); void restore();
      }
    };
    const onVisible = () => { if (user && document.visibilityState === "visible") void restore(); };
    window.addEventListener("storage", onStorage);
    document.addEventListener("visibilitychange", onVisible);
    const interval = window.setInterval(() => { if (user && document.visibilityState === "visible") void restore(); }, 5 * 60_000);
    return () => {
      window.removeEventListener("storage", onStorage);
      document.removeEventListener("visibilitychange", onVisible);
      clearInterval(interval);
    };
  }, [restore, preview, user]);

  useEffect(() => {
    if (!checked || loading) return;
    if (user || preview) {
      if (pathname === "/login") { const destination = safeDestination(); try { sessionStorage.removeItem(nextKey); } catch {} router.replace(destination); }
    } else if (pathname !== "/login") {
      router.replace("/login?next=" + encodeURIComponent(window.location.pathname + window.location.search));
    }
  }, [user, preview, checked, loading, pathname, router]);

  function accept(next: PaceUser) {
    ++restoreVersion.current;
    setLoading(false);
    try { sessionStorage.removeItem(previewKey); } catch {}
    setPreview(false); setUser(next); setProblem(""); announceChange();
  }
  function enterPreview() {
    ++restoreVersion.current;
    setLoading(false);
    try { sessionStorage.setItem(previewKey, "1"); } catch {}
    setPreview(true); setProblem("");
  }
  async function signOut() {
    if (preview) {
      try { sessionStorage.removeItem(previewKey); } catch {}
      setPreview(false); setUser(null); router.replace("/login"); return;
    }
    await authRequest("logout");
    ++restoreVersion.current;
    setLoading(false);
    setUser(null); announceChange(); router.replace("/login");
  }

  if (loading) return <Frame><p className="muted" role="status">Opening Pace…</p></Frame>;
  if (!user && !preview) return <Login onSuccess={accept} problem={problem} retry={restore} preview={previewEnabled ? enterPreview : undefined} />;
  if (pathname === "/login") return <Frame><p className="muted" role="status">Opening your planner…</p></Frame>;
  return <AuthContext.Provider value={{ user, preview, signOut }}>
    <WorkspaceProvider key={user?.id ?? "preview"} accountId={user?.id}>{children}</WorkspaceProvider>
  </AuthContext.Provider>;
}

type Mode = "login" | "signup" | "verify" | "recover" | "reset";
const copy: Record<Mode, { heading: string; description: string; button: string }> = {
  login: { heading: "Sign in", description: "", button: "Sign in" },
  signup: { heading: "Create an account", description: "", button: "Create account" },
  verify: { heading: "Verify your email", description: "Enter the verification code sent to your email.", button: "Verify email" },
  recover: { heading: "Forgot your password?", description: "Enter your email to request a password reset code.", button: "Send reset code" },
  reset: { heading: "Reset your password", description: "Enter the code from your email and choose a new password.", button: "Reset password" },
};

function Login({ onSuccess, preview, problem, retry }: { onSuccess: (user: PaceUser) => void; preview?: () => void; problem: string; retry: () => Promise<void> }) {
  const [mode, setMode] = useState<Mode>("login");
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [code, setCode] = useState("");
  const [showPassword, setShowPassword] = useState(false);
  const [pending, setPending] = useState(false);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const passwordField = mode === "login" || mode === "signup" || mode === "reset";
  const codeField = mode === "verify" || mode === "reset";
  function switchTo(next: Mode) {
    setMode(next); setError(""); setNotice(""); setPassword(""); setCode(""); setShowPassword(false);
  }
  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (pending) return;
    setPending(true); setError(""); setNotice("");
    try {
      const body = { email: email.trim(), ...(passwordField ? { password } : {}), ...(codeField ? { code: code.trim() } : {}) };
      const result = await authRequest(mode, body);
      if (result.user) {
        // Confirm the browser accepted the API's HttpOnly session cookie.
        const restored = await authRequest("session");
        if (restored.user?.id !== result.user.id) throw new AuthError("Session cookies are blocked. Use a same-site Pace API and allow cookies.");
        onSuccess(restored.user);
      } else if (mode === "signup" && result.verificationRequired) switchTo("verify");
      else if (mode === "recover") switchTo("reset");
      else if (mode === "reset") { switchTo("login"); setNotice("Password updated. Sign in with your new password."); }
      else throw new AuthError("Couldn’t open your session. Try again.");
    } catch (err) {
      if (err instanceof AuthError && err.code === "EMAIL_UNCONFIRMED") {
        switchTo("verify"); setNotice("Request a new verification code if you need one.");
      } else setError(err instanceof Error ? err.message : "Something went wrong. Try again.");
    } finally { setPending(false); setPassword(""); }
  }
  async function social(provider: "google" | "azure") {
    setPending(true); setError(""); setNotice("");
    try {
      sessionStorage.setItem(nextKey, safeDestination());
      const result = await authRequest("oauth/start", { provider });
      if (!result.url || new URL(result.url).protocol !== "https:") throw new AuthError("Social sign-in is not configured.");
      window.location.assign(result.url);
    } catch (err) {
      setError(err instanceof Error ? err.message : "Couldn’t start sign-in."); setPending(false);
    }
  }
  async function resendCode() {
    setPending(true); setError(""); setNotice("");
    try {
      await authRequest(mode === "reset" ? "recover" : "resend", { email: email.trim() });
      setNotice("If the address is eligible, a new code will arrive shortly.");
    } catch (err) { setError(err instanceof Error ? err.message : "Couldn’t resend the code."); }
    finally { setPending(false); }
  }

  return <Frame footer={preview && <button className="secondary-button auth-preview" type="button" disabled={pending} onClick={preview} title="Development only">
    <Icon name="code" width={16} height={16} />Continue to local preview
  </button>}>
    <header className="auth-heading">
      <h1>{copy[mode].heading}</h1>
      {copy[mode].description && <p className="muted">{copy[mode].description}</p>}
    </header>
    <form className="auth-form form-fields" onSubmit={submit}>
      <fieldset className="form-fields" disabled={pending}>
        <label>Email address<input type="email" autoComplete="email" autoCapitalize="none" spellCheck={false} required maxLength={254} placeholder="you@example.com" value={email} onChange={e => setEmail(e.target.value)} /></label>
        {codeField && <label>Verification code<input autoComplete="one-time-code" inputMode="numeric" required pattern="[0-9]{6,10}" maxLength={10} value={code} onChange={e => setCode(e.target.value)} /></label>}
        {passwordField && <div className="auth-field">
          <div className="auth-field-heading">
            <label htmlFor="auth-password">{mode === "reset" ? "New password" : "Password"}</label>
            {mode === "login" && <button className="text-button auth-forgot" type="button" disabled={pending} onClick={() => switchTo("recover")}>Forgot password?</button>}
          </div>
          <div className="auth-password">
            <input id="auth-password" type={showPassword ? "text" : "password"} autoComplete={mode === "login" ? "current-password" : "new-password"} required minLength={mode === "login" ? 1 : 8} maxLength={256}
              placeholder={mode === "login" ? "Enter your password" : "At least 8 characters"} value={password} onChange={e => setPassword(e.target.value)} />
            <button type="button" className="text-button" onClick={() => setShowPassword(v => !v)} aria-label={showPassword ? "Hide password" : "Show password"}>{showPassword ? "Hide" : "Show"}</button>
          </div>
        </div>}
      </fieldset>
      {error && <p className="auth-feedback warning" role="alert">{error}</p>}
      {!error && notice && <p className="auth-feedback muted" role="status">{notice}</p>}
      <button className="primary-button" disabled={pending}>{pending ? "Please wait…" : copy[mode].button}</button>
    </form>
    {(mode === "login" || mode === "signup") && <div className="auth-social">
      <div className="auth-divider"><span>or continue with</span></div>
      <div className="auth-social-buttons">
        <button type="button" className="secondary-button" aria-label="Continue with Google" disabled={pending} onClick={() => void social("google")}>Google</button>
        <button type="button" className="secondary-button" aria-label="Continue with Microsoft" disabled={pending} onClick={() => void social("azure")}>Microsoft</button>
      </div>
    </div>}
    {codeField && <button className="text-button" disabled={pending || !email.includes("@")} onClick={() => void resendCode()}>Resend code</button>}
    <p className="auth-switch muted">{mode === "login" ? <>New to Pace? <button className="text-button" disabled={pending} onClick={() => switchTo("signup")}>Create an account</button></> :
      <button className="text-button" disabled={pending} onClick={() => switchTo("login")}>Back to sign in</button>}</p>
    {problem && <p className="auth-status muted small" role="status">{problem} <button className="text-button" type="button" disabled={pending} onClick={() => void retry()}>Retry</button></p>}
  </Frame>;
}
