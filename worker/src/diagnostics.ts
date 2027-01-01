
function sanitizeHealth(value: unknown): Record<string, unknown> | null {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return null;
  const src = value as Record<string, unknown>;
  const out: Record<string, unknown> = {};
  for (const [key, item] of Object.entries(src).slice(0, 40)) {
    if (typeof item === 'string') out[key] = item.slice(0, 500);
    else if (typeof item === 'number' || typeof item === 'boolean' || item === null) out[key] = item;
    else if (Array.isArray(item)) out[key] = item.slice(0, 80).map((entry) => (typeof entry === 'string' ? entry.slice(0, 120) : entry));
    else if (item && typeof item === 'object') {
      const nested: Record<string, unknown> = {};
      for (const [nk, nv] of Object.entries(item as Record<string, unknown>).slice(0, 40)) {
        if (typeof nv === 'string' || typeof nv === 'number' || typeof nv === 'boolean' || nv === null) nested[nk] = nv;
      }
      out[key] = nested;
    }
  }
  return out;
}

// Remote glasses diagnostics: phones upload PairingDiagnostics reports so the developer
// can read them later. Reports never include location coordinates or media.
import { clientKey, rateLimit } from "./rateLimit";
import type { Env } from "./types";

export const MAX_DIAGNOSTICS_BYTES = 64 * 1024;
const MAX_EVENTS = 300;
const MAX_LINE = 1000;
const MAX_NOTE = 2000;
const MAX_FIELD = 300;
// Per install (and per IP) upload budget.
const UPLOAD_LIMIT = 120;
const UPLOAD_WINDOW_MS = 10 * 60_000;
// Retention: keep at most this many days of reports.
const RETENTION_DAYS = 60;

const JSON_HEADERS = {
  "content-type": "application/json; charset=utf-8",
  "access-control-allow-origin": "*",
  "cache-control": "no-store",
};

function json(data: unknown, status = 200, extra: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(data), { status, headers: { ...JSON_HEADERS, ...extra } });
}

function str(value: unknown, max = MAX_FIELD): string | null {
  if (value == null) return null;
  if (typeof value === "number" || typeof value === "boolean") value = String(value);
  if (typeof value !== "string") return null;
  const trimmed = value.trim();
  if (!trimmed) return null;
  return trimmed.length > max ? trimmed.slice(0, max) : trimmed;
}

const COORD_KEY = /^(lat|lon|lng|latitude|longitude|coord|coords|coordinate|coordinates|location)$/i;
const COORD_TEXT = /\b(lat|lon|lng|latitude|longitude)\s*[:=]\s*-?\d{1,3}\.\d+/gi;
const COORD_PAIR = /-?\d{1,2}\.\d{4,}\s*,\s*-?\d{1,3}\.\d{4,}/g;

/** Defense in depth: strip anything that looks like GPS coordinates from free text. */
export function scrubCoordinates(text: string): string {
  return text.replace(COORD_TEXT, "$1=[removed]").replace(COORD_PAIR, "[coordinates removed]");
}

function shortId(): string {
  const alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
  const bytes = new Uint8Array(6);
  crypto.getRandomValues(bytes);
  return Array.from(bytes, (b) => alphabet[b % alphabet.length]).join("");
}

async function sha256Hex(value: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return Array.from(new Uint8Array(digest), (b) => b.toString(16).padStart(2, "0")).join("");
}

function constantTimeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

async function optionalUser(request: Request, env: Env): Promise<{ id: string; handle: string } | null> {
  if (!env.DB) return null;
  const auth = request.headers.get("authorization") || "";
  const match = /^Bearer\s+([A-Za-z0-9_-]{16,256})$/i.exec(auth.trim());
  if (!match) return null;
  try {
    const tokenHash = await sha256Hex(match[1]);
    const row = await env.DB.prepare(
      `SELECT u.id AS id, u.handle AS handle FROM sessions s
       JOIN users u ON u.id = s.user_id
       WHERE s.token_hash = ? AND s.expires_at > ?`,
    )
      .bind(tokenHash, new Date().toISOString())
      .first<{ id: string; handle: string }>();
    return row ?? null;
  } catch {
    return null;
  }
}

interface EventLine {
  at?: string;
  message: string;
}

function normalizeEvents(raw: unknown): EventLine[] {
  if (!Array.isArray(raw)) return [];
  const out: EventLine[] = [];
  for (const item of raw.slice(-MAX_EVENTS)) {
    if (typeof item === "string") {
      const message = str(item, MAX_LINE);
      if (message) out.push({ message: scrubCoordinates(message) });
    } else if (item && typeof item === "object") {
      const obj = item as Record<string, unknown>;
      // Drop coordinate-like keys if a client ever sends structured events.
      for (const key of Object.keys(obj)) if (COORD_KEY.test(key)) delete obj[key];
      const message = str(obj.message ?? obj.line, MAX_LINE);
      if (!message) continue;
      const at = str(obj.at ?? obj.date, 40) ?? undefined;
      out.push(at ? { at, message: scrubCoordinates(message) } : { message: scrubCoordinates(message) });
    }
  }
  return out;
}

async function readBodyCapped(request: Request): Promise<{ text: string } | { tooLarge: true }> {
  const declared = Number(request.headers.get("content-length") || "0");
  if (declared > MAX_DIAGNOSTICS_BYTES) return { tooLarge: true };
  if (!request.body) return { text: "" };
  const reader = request.body.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;
  while (true) {
    const { done, value } = await reader.read();
    if (done) break;
    if (value) {
      total += value.byteLength;
      if (total > MAX_DIAGNOSTICS_BYTES) {
        try { await reader.cancel(); } catch { /* ignore */ }
        return { tooLarge: true };
      }
      chunks.push(value);
    }
  }
  const all = new Uint8Array(total);
  let offset = 0;
  for (const c of chunks) { all.set(c, offset); offset += c.byteLength; }
  return { text: new TextDecoder().decode(all) };
}

async function handleUpload(request: Request, env: Env): Promise<Response> {
  if (request.method !== "POST") return json({ error: "method_not_allowed" }, 405);
  if (!env.DB) return json({ error: "diagnostics_not_configured" }, 503);

  const ipLimit = rateLimit(`diag-ip:${clientKey(request)}`, UPLOAD_LIMIT * 3, UPLOAD_WINDOW_MS);
  if (!ipLimit.ok) return json({ error: "rate_limited" }, 429, { "retry-after": String(ipLimit.retryAfterSec) });

  const body = await readBodyCapped(request);
  if ("tooLarge" in body) return json({ error: "payload_too_large", maxBytes: MAX_DIAGNOSTICS_BYTES }, 413);

  let parsed: Record<string, unknown>;
  try {
    const value = JSON.parse(body.text);
    if (!value || typeof value !== "object" || Array.isArray(value)) throw new Error("not object");
    parsed = value as Record<string, unknown>;
  } catch {
    return json({ error: "invalid_json" }, 400);
  }

  const installId = str(parsed.installId ?? parsed.install_id, 64);
  if (!installId || !/^[A-Za-z0-9._-]{8,64}$/.test(installId)) {
    return json({ error: "invalid_install_id" }, 400);
  }
  const installLimit = rateLimit(`diag-install:${installId}`, UPLOAD_LIMIT, UPLOAD_WINDOW_MS);
  if (!installLimit.ok) return json({ error: "rate_limited" }, 429, { "retry-after": String(installLimit.retryAfterSec) });

  const user = await optionalUser(request, env);
  const events = normalizeEvents(parsed.events ?? parsed.log);
  const glasses = parsed.glasses && typeof parsed.glasses === "object" ? (parsed.glasses as Record<string, unknown>) : {};

  const reason = str(parsed.reason, 80);
  const appVersion = str(parsed.appVersion, 40);
  const appBuild = str(parsed.appBuild, 40);
  const deviceModel = str(parsed.deviceModel, 80);
  const iosVersion = str(parsed.iosVersion, 40);
  const glassesState = str(parsed.glassesState ?? glasses.state ?? glasses.connection, MAX_FIELD);
  const sessionState = str(parsed.sessionState ?? glasses.session, MAX_FIELD);
  const inputAttachStatus = str(parsed.inputAttachStatus ?? glasses.inputs ?? glasses.inputAttachStatus, MAX_FIELD);
  const noteRaw = str(parsed.note, MAX_NOTE);
  const note = noteRaw ? scrubCoordinates(noteRaw) : null;
  const registration = str(parsed.registration ?? glasses.registration, MAX_FIELD);
  const lastFailureRaw = str(parsed.lastFailure ?? glasses.lastFailure, MAX_LINE);
  const lastFailure = lastFailureRaw ? scrubCoordinates(lastFailureRaw) : null;
  const devices = Array.isArray(parsed.devices)
    ? (parsed.devices as unknown[]).slice(0, 20).map((d) => str(d, MAX_FIELD)).filter((d): d is string => !!d)
    : [];
  const checklist = Array.isArray(parsed.checklist)
    ? (parsed.checklist as unknown[]).slice(0, 20).flatMap((item) => {
        if (!item || typeof item !== "object") return [];
        const obj = item as Record<string, unknown>;
        const cid = str(obj.id, 60);
        const label = str(obj.label, 120);
        if (!cid || !label) return [];
        const detail = str(obj.detail, MAX_FIELD);
        const fix = str(obj.fix, MAX_FIELD);
        return [{
          id: cid,
          label,
          ok: Boolean(obj.ok),
          detail: detail ? scrubCoordinates(detail) : null,
          fix: fix ? scrubCoordinates(fix) : null,
        }];
      })
    : [];
  const crashReportRaw = str(parsed.crashReport, 4000);
  const crashReport = crashReportRaw ? scrubCoordinates(crashReportRaw) : null;
  const permissions: Record<string, string> = {};
  if (parsed.permissions && typeof parsed.permissions === "object" && !Array.isArray(parsed.permissions)) {
    for (const [k, v] of Object.entries(parsed.permissions as Record<string, unknown>).slice(0, 30)) {
      if (COORD_KEY.test(k)) continue;
      const value = str(v, MAX_FIELD);
      if (value) permissions[k.slice(0, 80)] = value;
    }
  }
  const clientTime = str(parsed.clientTime, 40);
  const glassesMode = str(parsed.glassesMode, 40);

  const payload = {
    reason, appVersion, appBuild, deviceModel, iosVersion, glassesState, sessionState, inputAttachStatus,
    registration, lastFailure, glassesMode, devices, permissions, checklist, crashReport, note, clientTime, events,
    glassesHealth: sanitizeHealth(parsed.glassesHealth),
  };
  const payloadJson = JSON.stringify(payload);
  const id = shortId();
  const receivedAt = new Date().toISOString();

  await env.DB.prepare(
    `INSERT INTO diagnostics_reports
      (id, install_id, user_id, handle, received_at, reason, app_version, app_build, device_model, ios_version,
       glasses_state, session_state, input_attach_status, note, event_count, payload_json, size_bytes)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
  )
    .bind(
      id, installId, user?.id ?? null, user?.handle ?? null, receivedAt, reason, appVersion, appBuild, deviceModel,
      iosVersion, glassesState, sessionState, inputAttachStatus, note, events.length, payloadJson,
      new TextEncoder().encode(body.text).byteLength,
    )
    .run();

  // Opportunistic retention cleanup.
  if (Math.random() < 0.05) {
    const cutoff = new Date(Date.now() - RETENTION_DAYS * 86_400_000).toISOString();
    try { await env.DB.prepare("DELETE FROM diagnostics_reports WHERE received_at < ?").bind(cutoff).run(); } catch { /* ignore */ }
  }

  return json({ ok: true, reportId: id, receivedAt }, 201);
}

/** Accepts ISO timestamps, epoch seconds/ms, or relative values like "2h", "30m", "1d". */
export function parseSince(value: string | null, now = Date.now()): string | null | undefined {
  if (value == null || value === "") return undefined;
  const rel = /^(\d+)\s*(m|h|d)$/i.exec(value.trim());
  if (rel) {
    const n = Number(rel[1]);
    const unit = rel[2].toLowerCase();
    const ms = unit === "m" ? 60_000 : unit === "h" ? 3_600_000 : 86_400_000;
    return new Date(now - n * ms).toISOString();
  }
  if (/^\d{9,13}$/.test(value)) {
    const n = Number(value);
    return new Date(value.length <= 10 ? n * 1000 : n).toISOString();
  }
  const t = Date.parse(value);
  if (Number.isNaN(t)) return null;
  return new Date(t).toISOString();
}

async function handleAdminList(request: Request, env: Env): Promise<Response> {
  if (request.method !== "GET") return json({ error: "method_not_allowed" }, 405);
  const expected = env.DIAG_ADMIN_TOKEN;
  if (!expected) return json({ error: "admin_not_configured" }, 503);
  const auth = request.headers.get("authorization") || "";
  const match = /^Bearer\s+(.+)$/i.exec(auth.trim());
  const headerToken = match ? match[1].trim() : (request.headers.get("x-admin-token") || "").trim();
  if (!headerToken || !constantTimeEqual(headerToken, expected)) return json({ error: "unauthorized" }, 401);
  if (!env.DB) return json({ error: "diagnostics_not_configured" }, 503);

  const url = new URL(request.url);
  const since = parseSince(url.searchParams.get("since"));
  if (since === null) return json({ error: "invalid_since" }, 400);
  const install = str(url.searchParams.get("install"), 64);
  const handleRaw = str(url.searchParams.get("handle"), 40);
  const handle = handleRaw ? handleRaw.replace(/^@/, "").toLowerCase() : null;
  const limitRaw = Number(url.searchParams.get("limit") || "50");
  const limit = Number.isFinite(limitRaw) ? Math.min(200, Math.max(1, Math.floor(limitRaw))) : 50;

  const where: string[] = [];
  const binds: unknown[] = [];
  if (since) { where.push("received_at >= ?"); binds.push(since); }
  if (install) { where.push("install_id = ?"); binds.push(install); }
  if (handle) { where.push("LOWER(handle) = ?"); binds.push(handle); }
  const sql = `SELECT * FROM diagnostics_reports ${where.length ? "WHERE " + where.join(" AND ") : ""} ORDER BY received_at DESC LIMIT ?`;
  const rows = await env.DB.prepare(sql).bind(...binds, limit).all<Record<string, unknown>>();

  const reports = (rows.results ?? []).map((r) => {
    let payload: unknown = null;
    try { payload = JSON.parse(String(r.payload_json ?? "null")); } catch { payload = null; }
    return {
      id: r.id,
      installId: r.install_id,
      userId: r.user_id,
      handle: r.handle,
      receivedAt: r.received_at,
      reason: r.reason,
      sizeBytes: r.size_bytes,
      ...(payload && typeof payload === "object" ? (payload as Record<string, unknown>) : {}),
    };
  });
  return json({ ok: true, count: reports.length, reports });
}

async function handleAdminDelete(request: Request, env: Env, id: string): Promise<Response> {
  if (request.method !== "DELETE") return json({ error: "method_not_allowed" }, 405);
  const expected = env.DIAG_ADMIN_TOKEN?.trim();
  if (!expected) return json({ error: "diagnostics_admin_not_configured" }, 503);
  const auth = request.headers.get("authorization") ?? "";
  const token = auth.startsWith("Bearer ") ? auth.slice(7).trim() : "";
  if (!token || !constantTimeEqual(token, expected)) return json({ error: "unauthorized" }, 401);
  if (!env.DB) return json({ error: "diagnostics_not_configured" }, 503);
  const cleanId = str(id, 32);
  if (!cleanId || !/^[A-Za-z0-9_-]{4,32}$/.test(cleanId)) return json({ error: "invalid_id" }, 400);
  await env.DB.prepare("DELETE FROM diagnostics_reports WHERE id = ?").bind(cleanId).run();
  return json({ ok: true, deletedId: cleanId });
}

export async function handleDiagnosticsRoute(request: Request, env: Env): Promise<Response | null> {
  const path = new URL(request.url).pathname;
  if (path === "/v1/diagnostics") return handleUpload(request, env);
  if (path === "/v1/admin/diagnostics") return handleAdminList(request, env);
  const delMatch = /^\/v1\/admin\/diagnostics\/([^/]+)$/.exec(path);
  if (delMatch) return handleAdminDelete(request, env, delMatch[1]);
  return null;
}
