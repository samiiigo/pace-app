import type { CanvasAssignment, CanvasCourse } from "../../setup-data";

type Course = { id: number; name: string; course_code: string };
type Assignment = {
  id: number;
  name: string;
  due_at: string | null;
  submission?: { workflow_state?: string; submitted_at?: string | null; excused?: boolean };
};

class CanvasError extends Error {
  readonly status: number;

  constructor(message: string, status = 502) {
    super(message);
    this.status = status;
  }
}

function reply(data: object, status = 200) {
  return Response.json(data, { status, headers: { "Cache-Control": "no-store" } });
}

function canvasOrigin(value: unknown) {
  if (typeof value !== "string" || value.length > 300) return null;
  const input = value.trim();
  try {
    const url = new URL(input.includes("://") ? input : `https://${input}`);
    if (url.protocol !== "https:" || url.port || url.username || url.password ||
        (url.hostname !== "canvas.txstate.edu" && !/^[a-z0-9][a-z0-9-]*\.instructure\.com$/.test(url.hostname))) {
      return null;
    }
    return url.origin;
  } catch {
    return null;
  }
}

async function pages<T>(origin: string, path: string, token: string, signal: AbortSignal) {
  let url: URL | null = new URL(path, origin);
  url.searchParams.set("per_page", "100");
  const pathname = url.pathname;
  const visited = new Set<string>();
  const items: T[] = [];
  while (url) {
    if (url.origin !== origin || url.pathname !== pathname || url.username || url.password ||
        visited.has(url.href) || visited.size >= 30) {
      throw new CanvasError("Canvas returned an unsupported pagination link.");
    }
    visited.add(url.href);
    const response: Response = await fetch(url, {
      headers: { Authorization: `Bearer ${token}`, Accept: "application/json" },
      cache: "no-store",
      redirect: "error",
      signal,
    });
    if (response.status === 401 || response.status === 403) {
      throw new CanvasError("Canvas denied access. Check the site and use a valid token with access to these courses.", 403);
    }
    if (response.status === 429) {
      throw new CanvasError("Canvas is rate limiting requests. Wait a moment and try again.", 429);
    }
    if (!response.ok) throw new CanvasError("Canvas couldn’t load the requested data.");
    const page = await response.json();
    if (!Array.isArray(page)) throw new CanvasError("Canvas returned an unexpected response.");
    items.push(...page);
    const next: string | undefined = response.headers.get("link")?.match(/<([^>]+)>\s*;\s*rel="?next"?(?=\s*[,;]|\s*$)/i)?.[1];
    url = next ? new URL(next, url) : null;
  }
  return items;
}

function personalImportEnabled() {
  return process.env.NODE_ENV === "development" || process.env.PACE_PERSONAL_CANVAS_IMPORT === "1";
}

export function GET() {
  return reply({ enabled: personalImportEnabled() });
}

export async function POST(request: Request) {
  if (!personalImportEnabled()) {
    return reply({ error: "Personal token import is available in the personal testing preview." }, 403);
  }
  if (request.headers.get("sec-fetch-site") === "cross-site" ||
      !request.headers.get("content-type")?.startsWith("application/json")) {
    return reply({ error: "Send a JSON request from Pace." }, 400);
  }

  try {
    const body = await request.json().catch(() => null);
    const origin = canvasOrigin(body?.site);
    const token = typeof body?.token === "string" ? body.token.trim() : "";
    if (!origin) return reply({ error: "Use canvas.txstate.edu or your school’s instructure.com Canvas address." }, 400);
    if (!/^[\x21-\x7E]{1,512}$/.test(token)) return reply({ error: "Enter a valid Canvas access token." }, 400);

    const ids: unknown = body.courseIds;
    if (ids !== undefined && (!Array.isArray(ids) || !ids.length || ids.length > 100 ||
        ids.some(id => !Number.isSafeInteger(id) || id <= 0))) {
      return reply({ error: "Select between 1 and 100 active courses." }, 400);
    }

    const signal = AbortSignal.any([request.signal, AbortSignal.timeout(45_000)]);
    const courses = await pages<Course>(origin, "/api/v1/courses?enrollment_state=active&enrollment_type=student", token, signal);
    if (!Array.isArray(ids)) {
      const result: CanvasCourse[] = courses.map(course => ({
        id: course.id, name: course.name, code: course.course_code,
      }));
      return reply({ courses: result });
    }

    const selected = new Set(ids);
    const chosen = courses.filter(course => selected.has(course.id));
    if (chosen.length !== selected.size) {
      return reply({ error: "Your active courses changed. Go back and reload them." }, 409);
    }
    const assignments: CanvasAssignment[] = [];
    for (const course of chosen) {
      const path = `/api/v1/courses/${course.id}/assignments?include[]=submission`;
      const list = await pages<Assignment>(origin, path, token, signal);
      for (const item of list) {
        assignments.push({
          id: `${new URL(origin).hostname}:${course.id}:${item.id}`,
          title: item.name,
          course: course.course_code || course.name,
          dueAt: item.due_at ?? null,
          url: `${origin}/courses/${course.id}/assignments/${item.id}`,
          submitted: Boolean(item.submission?.submitted_at || item.submission?.excused ||
            ["submitted", "graded", "pending_review"].includes(item.submission?.workflow_state ?? "")),
        });
      }
    }
    return reply({
      host: new URL(origin).hostname,
      importedAt: new Date().toISOString(),
      assignments: [...new Map(assignments.map(item => [item.id, item])).values()],
    });
  } catch (error) {
    if (error instanceof CanvasError) return reply({ error: error.message }, error.status);
    return reply({ error: "Pace couldn’t reach Canvas. Check your Canvas address and try again." }, 502);
  }
}
