"use client";

import { createContext, useCallback, useContext, useEffect, useRef, useState, type ReactNode } from "react";
import { activeSessions, loadWorkspace, newWorkspace, workspaceKey, type Workspace } from "../planner";
import { setupStorageKey } from "../setup-data";

export type InboxFilters = { filter: string; query: string; course: string };
export const defaultInboxFilters: InboxFilters = { filter: "Active", query: "", course: "" };

type WorkspaceContext = {
  workspace: Workspace | null;
  now: number;
  storageError: string;
  reminder: string;
  dismissReminder: () => void;
  inboxFilters: InboxFilters;
  setInboxFilters: (value: InboxFilters) => void;
  commit: (change: (value: Workspace) => Workspace) => void;
};

const Context = createContext<WorkspaceContext | null>(null);

export function useWorkspace() {
  const context = useContext(Context);
  if (!context) throw new Error("Workspace provider is missing");
  return context;
}

export function WorkspaceProvider({ children }: { children: ReactNode }) {
  const [inboxFilters, setInboxFilters] = useState(defaultInboxFilters);
  const [workspace, setWorkspace] = useState<Workspace | null>(null);
  const current = useRef<Workspace | null>(null);
  const [storageError, setStorageError] = useState("");
  const [reminder, setReminder] = useState("");
  const [now, setNow] = useState(0);

  const commit = useCallback((change: (value: Workspace) => Workspace) => {
    if (!current.current) return;
    const next = change(current.current);
    if (next === current.current) return;
    try {
      localStorage.setItem(workspaceKey, JSON.stringify(next));
      localStorage.removeItem(setupStorageKey);
      setStorageError("");
    } catch {
      setStorageError("Pace couldn’t save changes in this browser. Changes are available until you close or reload this page.");
    }
    current.current = next;
    setWorkspace(next);
  }, []);

  useEffect(() => {
    try {
      current.current = loadWorkspace();
    } catch {
      current.current = newWorkspace();
      setStorageError("Pace couldn’t read your saved workspace.");
    }
    setWorkspace(current.current);
    const onStorage = (event: StorageEvent) => {
      if (event.key !== workspaceKey) return;
      try {
        current.current = loadWorkspace();
        setWorkspace(current.current);
      } catch {
        setStorageError("Pace couldn’t read the latest workspace changes.");
      }
    };
    window.addEventListener("storage", onStorage);
    return () => window.removeEventListener("storage", onStorage);
  }, []);

  useEffect(() => {
    document.documentElement.dataset.theme = workspace?.appearance ?? "system";
  }, [workspace?.appearance]);

  useEffect(() => {
    function tick() {
      const date = Date.now();
      setNow(date);
      const value = current.current;
      if (!value?.reminders) return;
      const due = activeSessions(value).filter(session =>
        !session.done && session.start > date && session.start - date <= 600_000 && value.reminded[session.id] !== session.start);
      if (!due.length) return;
      setReminder("Study session soon. Open Week to see what’s planned.");
      try {
        if ("Notification" in window && Notification.permission === "granted") {
          new Notification("Study session soon", { body: "Open Pace to see what’s planned.", tag: "pace-study-reminder" });
        }
      } catch { /* The in-app reminder is available on browsers without desktop notifications. */ }
      commit(previous => ({ ...previous, reminded: {
        ...previous.reminded, ...Object.fromEntries(due.map(session => [session.id, session.start])),
      } }));
    }
    tick();
    const interval = window.setInterval(tick, 15_000);
    document.addEventListener("visibilitychange", tick);
    return () => { window.clearInterval(interval); document.removeEventListener("visibilitychange", tick); };
  }, [commit, workspace?.reminders, workspace?.sessions, workspace?.assignments]);


  return <Context.Provider value={{
    workspace, now, storageError, reminder, dismissReminder: () => setReminder(""),
    inboxFilters, setInboxFilters, commit,
  }}>{children}</Context.Provider>;
}
