import type { CourseDetail, CourseSummary, HoleGeometry, LatLon } from "./types";

const BASE = "https://api.golfkit.dev/v1/tools";

interface GolfKitEnvelope {
  error?: { code?: string; message?: string };
  results?: Array<Record<string, unknown>>;
  courses?: Array<Record<string, unknown>>;
  course?: Record<string, unknown>;
  holes?: Array<Record<string, unknown>>;
  hole?: Record<string, unknown>;
  [key: string]: unknown;
}

async function callTool(key: string, tool: string, body: Record<string, unknown>): Promise<GolfKitEnvelope | null> {
  const res = await fetch(`${BASE}/${tool}`, {
    method: "POST",
    headers: {
      "content-type": "application/json",
      authorization: `Bearer ${key}`,
      "x-api-key": key,
    },
    body: JSON.stringify(body),
  });
  if (!res.ok) return null;
  return (await res.json()) as GolfKitEnvelope;
}

function asCoord(value: unknown): LatLon | null {
  if (!value || typeof value !== "object") return null;
  const rec = value as Record<string, unknown>;
  const lat = Number(rec.lat ?? rec.latitude);
  const lon = Number(rec.lon ?? rec.lng ?? rec.longitude);
  if (!Number.isFinite(lat) || !Number.isFinite(lon)) return null;
  return { lat, lon };
}

function holeFromGolfKit(raw: Record<string, unknown>, fallbackNumber: number): HoleGeometry | null {
  const number = Number(raw.hole ?? raw.number ?? fallbackNumber);
  const par = Number(raw.par ?? 4);
  const tee = asCoord(raw.tee) ?? asCoord(raw.teeLocation) ?? asCoord((raw.tee as Record<string, unknown> | undefined)?.location);
  const greenRaw = (raw.green ?? raw) as Record<string, unknown>;
  const front = asCoord(greenRaw.front) ?? asCoord(raw.front);
  const center = asCoord(greenRaw.center) ?? asCoord(raw.center) ?? asCoord(raw.pin);
  const back = asCoord(greenRaw.back) ?? asCoord(raw.back);
  if (!tee || !center) return null;
  return {
    number: Number.isFinite(number) ? number : fallbackNumber,
    par: Number.isFinite(par) ? par : 4,
    yards: Number(raw.yards ?? raw.yardage ?? raw.length) || undefined,
    tee,
    green: {
      front: front ?? center,
      center,
      back: back ?? center,
    },
  };
}

export async function searchGolfKit(key: string, query: string): Promise<CourseSummary[]> {
  const data = await callTool(key, "search_courses", { query, limit: 10 });
  if (!data || data.error) return [];
  const rows = (data.results ?? data.courses ?? []) as Array<Record<string, unknown>>;
  const out: CourseSummary[] = [];
  for (const row of rows) {
    const id = String(row.courseId ?? row.id ?? "");
    const name = String(row.name ?? "");
    const lat = Number(row.latitude ?? row.lat ?? (row.location as LatLon | undefined)?.lat);
    const lon = Number(row.longitude ?? row.lon ?? (row.location as LatLon | undefined)?.lon);
    if (!id || !name || !Number.isFinite(lat) || !Number.isFinite(lon)) continue;
    out.push({
      id: `golfkit:${id}`,
      name,
      city: typeof row.city === "string" ? row.city : undefined,
      location: { lat, lon },
      source: "golfkit",
      holeCount: Number(row.holes ?? row.holeCount ?? 18) || 18,
    });
  }
  return out;
}

export async function getGolfKitCourse(key: string, courseId: string): Promise<CourseDetail | null> {
  const id = courseId.replace(/^golfkit:/, "");
  const listed = await callTool(key, "list_holes", { courseId: id });
  const holesRaw = (listed?.holes ?? []) as Array<Record<string, unknown>>;
  const holes: HoleGeometry[] = [];
  const count = Math.max(holesRaw.length, 18);
  for (let n = 1; n <= Math.min(count, 18); n++) {
    const detail = await callTool(key, "get_hole", { courseId: id, hole: n });
    const raw = (detail?.hole ?? detail ?? holesRaw[n - 1]) as Record<string, unknown> | undefined;
    if (!raw) continue;
    const hole = holeFromGolfKit(raw, n);
    if (hole) holes.push(hole);
  }
  if (holes.length < 9) return null;
  const meta = await callTool(key, "get_course", { courseId: id });
  const course = (meta?.course ?? meta ?? {}) as Record<string, unknown>;
  const lat = Number(course.latitude ?? course.lat ?? holes[0].tee.lat);
  const lon = Number(course.longitude ?? course.lon ?? holes[0].tee.lon);
  return {
    id: `golfkit:${id}`,
    name: String(course.name ?? `Course ${id}`),
    city: typeof course.city === "string" ? course.city : undefined,
    location: { lat, lon },
    source: "golfkit",
    holeCount: holes.length,
    // GolfKit hole data carries a single yardage, so expose one "Course" tee
    // rather than Blue/White tees that would both show the same total.
    tees: [{ id: "course", name: "Course" }],
    holes,
  };
}
