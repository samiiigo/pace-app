import type { CanvasConnection } from "./setup-data";

export function connectionKey(connection: CanvasConnection | null | undefined) {
  return connection ? JSON.stringify([connection.host, connection.accountId, [...(connection.courseIds ?? [])].sort()]) : "";
}

export function coversRefresh(connection: CanvasConnection | null, key: string, requestedAt: number) {
  return connectionKey(connection) === key && typeof connection?.syncStartedAt === "number" &&
    connection.syncStartedAt >= requestedAt;
}

// Same-origin tabs serialize refreshes. No credentials are shared.
export async function withCanvasRefreshLock<T>(locks: LockManager | undefined, signal: AbortSignal, work: () => Promise<T>): Promise<T> {
  if (signal.aborted) throw signal.reason;
  if (!locks) return work();
  return locks.request("pace.canvas.refresh.v1", { mode: "exclusive", signal }, work);
}
