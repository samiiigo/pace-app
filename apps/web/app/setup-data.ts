export type CanvasCourse = { id: number; name: string; code: string };
export type CanvasAssignment = {
  id: string;
  title: string;
  course: string;
  dueAt: string | null;
  url: string;
  submitted: boolean;
};

export type SetupData = {
  preferences: { start: string; end: string; cap: number; buffer: number };
  canvas: { host: string; importedAt: string; assignments: CanvasAssignment[] } | null;
};

export const setupStorageKey = "pace.setup.v1";
