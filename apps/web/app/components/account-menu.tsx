"use client";

import Link from "next/link";
import { createPortal } from "react-dom";
import { useId, useLayoutEffect, useRef, useState } from "react";
import type { Profile } from "../planner";
import { settingsPath, tabPaths } from "../routes";
import { useAuth } from "./auth";
import { Icon } from "./icons";

export function AccountMenu({ profile, compact = false }: { profile: Profile; compact?: boolean }) {
  const { user, preview, signOut } = useAuth();
  const name = profile.name.trim() || user?.email?.split("@")[0] || "Local workspace";
  const subtitle = preview ? "Local preview" : user?.email || "Pace account";
  const initials = (profile.name.trim() || user?.email?.split("@")[0] || "Pace")
    .split(/\s+/).slice(0, 2).map(part => Array.from(part)[0]).join("").toUpperCase();
  const id = useId();
  const trigger = useRef<HTMLButtonElement>(null);
  const panel = useRef<HTMLDivElement>(null);
  const [open, setOpen] = useState(false);
  const [pending, setPending] = useState(false);
  const [error, setError] = useState("");

  useLayoutEffect(() => {
    if (!open) return;
    const button = trigger.current;
    const popup = panel.current;
    if (!button || !popup) return;

    // Render outside the scrollable sidebar and fixed mobile navigation. Keep
    // the popover anchored to its trigger, even when the viewport is resized.
    const position = () => {
      const anchor = button.getBoundingClientRect();
      if (!anchor.width || !anchor.height) { setOpen(false); return; }
      const { clientWidth: width, clientHeight: height } = document.documentElement;
      const gap = 10;
      const left = compact ? anchor.right - popup.offsetWidth : anchor.left;
      const above = anchor.top - popup.offsetHeight - gap;
      const below = anchor.bottom + gap;
      const top = above >= gap ? above : below + popup.offsetHeight <= height - gap ? below : above;
      popup.style.left = Math.max(gap, Math.min(left, width - popup.offsetWidth - gap)) + "px";
      popup.style.top = Math.max(gap, Math.min(top, height - popup.offsetHeight - gap)) + "px";
      popup.style.visibility = "visible";
    };
    const outside = (event: Event) => {
      if (event.target instanceof Node && !button.contains(event.target) && !popup.contains(event.target)) setOpen(false);
    };
    const keyboard = (event: KeyboardEvent) => {
      if (event.key === "Escape") {
        event.preventDefault();
        setOpen(false);
        button.focus({ preventScroll: true });
      }
    };

    position();
    // Focus a real action so the popover is usable without a pointer.
    popup.querySelector<HTMLElement>("a")?.focus({ preventScroll: true });
    const observer = new ResizeObserver(position);
    observer.observe(popup);
    document.addEventListener("pointerdown", outside);
    document.addEventListener("focusin", outside);
    document.addEventListener("keydown", keyboard);
    window.addEventListener("resize", position);
    window.addEventListener("scroll", position, true);
    return () => {
      observer.disconnect();
      document.removeEventListener("pointerdown", outside);
      document.removeEventListener("focusin", outside);
      document.removeEventListener("keydown", keyboard);
      window.removeEventListener("resize", position);
      window.removeEventListener("scroll", position, true);
    };
  }, [open, compact]);

  async function logout() {
    if (pending) return;
    setPending(true);
    setError("");
    try {
      await signOut();
      setOpen(false);
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : "Couldn’t log out. Try again.");
    } finally { setPending(false); }
  }

  const avatar = <span className="account-avatar" aria-hidden="true">{initials || "P"}</span>;
  return <>
    <button ref={trigger} type="button" className={compact ? "mobile-tab account-mobile-trigger" : "sidebar-profile account-trigger"}
      aria-label="Account menu" aria-haspopup="dialog" aria-expanded={open} aria-controls={open ? id : undefined}
      onClick={() => { setError(""); setOpen(value => !value); }}>
      {avatar}
      {compact ? <span>Account</span> : <>
        <span className="account-copy"><strong>{name}</strong><span className="muted">{profile.institution || subtitle}</span></span>
        <Icon name="chevron" className="account-chevron muted" width={15} height={15} />
      </>}
    </button>
    {open && createPortal(<div className="account-popover" id={id} ref={panel} role="dialog" aria-label="Account">
      <div className="account-preview">
        {avatar}
        <div className="account-copy">
          <strong>{name}</strong>
          <span className="muted">{subtitle}</span>
          {profile.institution && <span className="muted">{profile.institution}</span>}
        </div>
      </div>
      <div className="account-actions">
        <Link href={settingsPath("Profile & account")} className="account-action" onClick={() => setOpen(false)}><Icon name="user" width={18} height={18} />Profile</Link>
        <Link href={tabPaths.Settings} className="account-action" onClick={() => setOpen(false)}><Icon name="settings" width={18} height={18} />Settings</Link>
      </div>
      <div className="account-actions account-exit">
        <button type="button" className="account-action destructive" disabled={pending} onClick={() => void logout()}>
          <Icon name="logout" width={18} height={18} />{pending ? "Logging out…" : "Log out"}
        </button>
        {error && <p role="alert" className="account-error">{error}</p>}
      </div>
    </div>, document.body)}
  </>;
}
