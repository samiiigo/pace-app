export type CanvasCourse = { id: string; name: string; code: string };
export type CanvasKind = "assignment" | "quiz" | "discussion";
export type CanvasSubmissionStatus = "submitted" | "graded" | "excused" | "pending_review" | "missing" |
  "not_submitted" | "not_applicable" | "in_progress" | "unknown";

export type CanvasAssignment = {
  id: string;
  title: string;
  course: string;
  dueAt: string | null;
  url: string;
  submitted: boolean;
  // Optional to support workspaces saved by the previous importer.
  instructions?: string | null;
  courseId?: string;
  sourceIds?: string[];
  kind?: CanvasKind;
  submissionStatus?: CanvasSubmissionStatus;
};

export type CanvasConnection = {
  host: string;
  importedAt: string;
  // Browser clock at the start of the last successful live refresh.
  syncStartedAt?: number;
  accountId?: string;
  courseIds?: string[];
  courses?: CanvasCourse[];
  warnings?: string[];
};

export type CanvasSnapshot = CanvasConnection & { assignments: CanvasAssignment[] };
export type CanvasCourseUpdate = {
  type: "course"; host: string; accountId: string; courseId: string;
  completed: number; total: number; assignments: CanvasAssignment[];
};
export type CanvasDiscovery = { host: string; accountId: string; accountName: string; courses: CanvasCourse[] };

export const canvasStatusLabel = (status: CanvasSubmissionStatus | undefined, submitted: boolean) => ({
  submitted: "Submitted", graded: "Graded", excused: "Excused", pending_review: "Pending review",
  missing: "Missing", not_submitted: "Not submitted", not_applicable: "Not graded",
  in_progress: "In progress", unknown: "Status unavailable",
}[status ?? (submitted ? "submitted" : "not_submitted")]);

export const canvasKindLabel = (kind?: CanvasKind) => ({
  assignment: "Assignment", quiz: "Quiz", discussion: "Discussion",
}[kind ?? "assignment"]);

export type SetupData = {
  preferences: { start: string; end: string; cap: number; buffer: number };
  canvas: CanvasSnapshot | null;
};

export const setupStorageKey = "pace.setup.v1";
