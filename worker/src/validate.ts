const ID_RE = /^[a-zA-Z0-9._:-]{1,80}$/;
const QUERY_RE = /^[\p{L}\p{N} .,'&+-]{1,80}$/u;

export function sanitizeQuery(raw: string | null): string | null {
  if (raw == null) return null;
  const q = raw.trim().replace(/\s+/g, " ");
  if (!q || q.length > 80 || !QUERY_RE.test(q)) return null;
  return q;
}

export function sanitizeCourseId(raw: string | null): string | null {
  if (!raw) return null;
  const id = decodeURIComponent(raw).trim();
  if (!ID_RE.test(id)) return null;
  return id;
}

export function parseOptionalCoord(raw: string | null, min: number, max: number): number | undefined {
  if (raw == null || raw === "") return undefined;
  const n = Number(raw);
  if (!Number.isFinite(n) || n < min || n > max) return undefined;
  return n;
}

export function looksLikeGpsBreadcrumb(body: unknown): boolean {
  if (!body || typeof body !== "object") return false;
  const rec = body as Record<string, unknown>;
  const keys = Object.keys(rec).map((k) => k.toLowerCase());
  const gpsKeys = ["lat", "latitude", "lon", "lng", "longitude", "breadcrumb", "breadcrumbs", "track", "gps"];
  return gpsKeys.some((k) => keys.includes(k));
}
