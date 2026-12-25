"use client";

import { createContext, useCallback, useContext, useEffect, useRef, useState, type ReactNode } from "react";
import { activeSessions, importCanvas, mergeCanvasCourse, loadWorkspace, newWorkspace, scopedWorkspaceKey, type Workspace } from "../planner";
import { CanvasRequestError, refreshCanvasStream } from "../canvas-client";
import { setupStorageKey, type CanvasSnapshot } from "../setup-data";
import { connectionKey, coversRefresh, withCanvasRefreshLock } from "../canvas-sync-lock";

export type InboxFilters = { filter: string; query: string; course: string };
export const defaultInboxFilters: InboxFilters = { filter: "Active", query: "", course: "" };

type SyncStatus = { status: "idle" | "syncing" | "success" | "error" | "reconnect"; message: string };
const idleSync: SyncStatus = { status: "idle", message: "" };

type WorkspaceContext = {
  workspace: Workspace | null;
  now: number;
  storageError: string;
  reminder: string;
  dismissReminder: () => void;
  inboxFilters: InboxFilters;
  setInboxFilters: (value: InboxFilters) => void;
  canvasSync: SyncStatus;
  refreshCanvas: () => Promise<void>;
  applyCanvas: (snapshot: CanvasSnapshot) => void;
  cancelCanvasRefresh: () => void;
  commit: (change: (value: Workspace) => Workspace) => void;
};

const Context = createContext<WorkspaceContext | null>(null);

export function useWorkspace() {
  const context = useContext(Context);
  if (!context) throw new Error("Workspace provider is missing");
  return context;
}

export function WorkspaceProvider({ children, accountId }: { children: ReactNode; accountId?: string }) {
  const workspaceKey = scopedWorkspaceKey(accountId);
  const [inboxFilters, setInboxFilters] = useState(defaultInboxFilters);
  const [workspace, setWorkspace] = useState<Workspace | null>(null);
  const current = useRef<Workspace | null>(null);
  const [storageError, setStorageError] = useState("");
  const [reminder, setReminder] = useState("");
  const [now, setNow] = useState(0);
  const [canvasSync, setCanvasSync] = useState<SyncStatus>(idleSync);
  const inFlight = useRef<AbortController | null>(null);
  const justImported = useRef("");

  const commit = useCallback((change: (value: Workspace) => Workspace) => {
    if (!current.current) return;
    const next = change(current.current);
    if (next === current.current) return;
    try {
      localStorage.setItem(workspaceKey, JSON.stringify(next));
      if (!accountId) localStorage.removeItem(setupStorageKey);
      setStorageError("");
    } catch {
      setStorageError("Pace couldn’t save changes in this browser. Changes are available until you close or reload this page.");
    }
    current.current = next;
    setWorkspace(next);
  }, [workspaceKey, accountId]);

  useEffect(() => {
    try {
      current.current = loadWorkspace(accountId);
    } catch {
      current.current = newWorkspace();
      setStorageError("Pace couldn’t read your saved workspace.");
    }
    setWorkspace(current.current);
    const onStorage = (event: StorageEvent) => {
      if (event.key !== workspaceKey) return;
      try {
        current.current = loadWorkspace(accountId);
        setWorkspace(current.current);
      } catch {
        setStorageError("Pace couldn’t read the latest workspace changes.");
      }
    };
    window.addEventListener("storage", onStorage);
    return () => window.removeEventListener("storage", onStorage);
  }, [workspaceKey, accountId]);

  const cancelCanvasRefresh = useCallback(() => {
    inFlight.current?.abort();
    inFlight.current = null;
    setCanvasSync(idleSync);
  }, []);

  const applyCanvas = useCallback((snapshot: CanvasSnapshot) => {
    inFlight.current?.abort();
    inFlight.current = null;
    justImported.current = connectionKey(snapshot);
    commit(value => importCanvas(value, snapshot));
    setInboxFilters(filters => ({ ...filters, course: "" }));
    setCanvasSync({ status: "success", message: `Canvas synced · ${snapshot.assignments.length} items read.` });
  }, [commit]);

  const refreshCanvas = useCallback(async () => {
    const connection = current.current?.import;
    if (accountId || !current.current?.ready || !connection || inFlight.current) return;
    if (!connection.accountId || !connection.courseIds?.length) {
      setCanvasSync({ status: "reconnect", message: "Reconnect Canvas once to enable automatic refresh." });
      return;
    }
    const key = connectionKey(connection);
    const requestedAt = Date.now();
    const controller = new AbortController();
    inFlight.current = controller;
    setCanvasSync({ status: "syncing", message: "" });
    try {
      await withCanvasRefreshLock(navigator.locks, controller.signal, async () => {
        if (controller.signal.aborted || connectionKey(current.current?.import) !== key) return;
        // An earlier check cannot satisfy a newer refresh, even if it finishes later.
        let saved: Workspace | null = null;
        try { saved = loadWorkspace(accountId); } catch { /* Refresh remains available without storage. */ }
        if (saved && coversRefresh(saved.import, key, requestedAt)) {
          current.current = saved;
          setWorkspace(saved);
          setCanvasSync({ status: "success", message: "Canvas synced in another tab." });
          return;
        }
        const startedAt = Date.now();
        const { snapshot, count } = await refreshCanvasStream({
          site: connection.host, expectedAccountId: connection.accountId, courseIds: connection.courseIds!,
          refreshExisting: true,
        }, update => {
          if (controller.signal.aborted || connectionKey(current.current?.import) !== key) return;
          commit(value => mergeCanvasCourse(value, update));
        }, controller.signal);
        if (controller.signal.aborted || connectionKey(current.current?.import) !== key) return;
        if (connectionKey(snapshot) !== key) {
          throw new Error("Canvas returned a different account. Reconnect your original account.");
        }
        commit(value => {
          const next = importCanvas(value, snapshot);
          return { ...next, import: { ...next.import!, syncStartedAt: startedAt } };
        });
        setCanvasSync({ status: "success", message: `Canvas synced · ${count} items read.` });
      });
    } catch (error) {
      if (controller.signal.aborted || connectionKey(current.current?.import) !== key) return;
      const reconnect = error instanceof CanvasRequestError && (error.status === 401 || error.code === "CANVAS_ACCOUNT_MISMATCH");
      setCanvasSync({ status: reconnect ? "reconnect" : "error", message:
        `${error instanceof Error ? error.message : "Canvas sync failed."} Saved coursework and any completed course updates are still available.` });
    } finally {
      if (inFlight.current === controller) inFlight.current = null;
    }
  }, [commit, accountId]);

  // The provider persists across client-side routes. A real page reload mounts it,
  // starts one fresh snapshot, and merges that snapshot into the latest local plan.
  const canvasKey = !accountId && workspace?.ready ? connectionKey(workspace.import) : "";
  useEffect(() => {
    if (!canvasKey) { setCanvasSync(idleSync); return; }
    if (justImported.current === canvasKey) justImported.current = "";
    else void refreshCanvas();
    return () => { inFlight.current?.abort(); inFlight.current = null; };
  }, [canvasKey, refreshCanvas]);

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
    inboxFilters, setInboxFilters, commit, canvasSync, refreshCanvas, applyCanvas, cancelCanvasRefresh,
  }}>{children}</Context.Provider>;
}
