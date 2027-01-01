import { isAdmin } from "./adminPush";
import type { Env } from "./types";

const DEFAULT_TESTFLIGHT_URL = "https://testflight.apple.com";

const DEFAULT_HEALTH = {
  max_device_drops_per_10_min: 0,
  min_display_uptime_percent: 99,
  max_p95_hud_latency_seconds: 2,
  max_unintended_score_entries: 0,
};

function json(data: unknown, status = 200): Response {
  return new Response(JSON.stringify(data), {
    status,
    headers: {
      "content-type": "application/json; charset=utf-8",
      "cache-control": "no-store",
      "access-control-allow-origin": "*",
    },
  });
}

async function ensureTable(db: D1Database) {
  await db.prepare(
    "CREATE TABLE IF NOT EXISTS app_config (id INTEGER PRIMARY KEY CHECK (id = 1), min_build INTEGER NOT NULL, testflight_url TEXT NOT NULL, updated_at TEXT NOT NULL)",
  ).run();
  try {
    await db.prepare("ALTER TABLE app_config ADD COLUMN glasses_health TEXT").run();
  } catch {
    // Column already exists.
  }
}

function validTestflightURL(value: unknown): value is string {
  if (typeof value !== "string" || value.length > 300) return false;
  try {
    const u = new URL(value);
    return u.protocol === "https:" && u.hostname === "testflight.apple.com";
  } catch {
    return false;
  }
}

function parseHealth(raw: string | null | undefined) {
  if (!raw) return { ...DEFAULT_HEALTH };
  try {
    const parsed = JSON.parse(raw) as Record<string, unknown>;
    return {
      max_device_drops_per_10_min: num(parsed.max_device_drops_per_10_min, DEFAULT_HEALTH.max_device_drops_per_10_min),
      min_display_uptime_percent: num(parsed.min_display_uptime_percent, DEFAULT_HEALTH.min_display_uptime_percent),
      max_p95_hud_latency_seconds: num(parsed.max_p95_hud_latency_seconds, DEFAULT_HEALTH.max_p95_hud_latency_seconds),
      max_unintended_score_entries: num(parsed.max_unintended_score_entries, DEFAULT_HEALTH.max_unintended_score_entries),
    };
  } catch {
    return { ...DEFAULT_HEALTH };
  }
}

function num(value: unknown, fallback: number): number {
  return typeof value === "number" && Number.isFinite(value) && value >= 0 ? value : fallback;
}

function validHealth(value: unknown): value is Record<string, number> {
  if (!value || typeof value !== "object" || Array.isArray(value)) return false;
  const obj = value as Record<string, unknown>;
  for (const key of Object.keys(DEFAULT_HEALTH)) {
    if (key in obj && (typeof obj[key] !== "number" || !Number.isFinite(obj[key] as number) || (obj[key] as number) < 0)) return false;
  }
  return true;
}

type ConfigRow = { min_build: number; testflight_url: string; glasses_health: string | null };

async function readRow(db: D1Database): Promise<ConfigRow | null> {
  const table = await db.prepare("SELECT 1 AS found FROM sqlite_master WHERE type = 'table' AND name = 'app_config'").first();
  if (!table) return null;
  try {
    return await db.prepare("SELECT min_build, testflight_url, glasses_health FROM app_config WHERE id = 1").first<ConfigRow>();
  } catch {
    const row = await db.prepare("SELECT min_build, testflight_url FROM app_config WHERE id = 1").first<{ min_build: number; testflight_url: string }>();
    return row ? { ...row, glasses_health: null } : null;
  }
}

export async function handleConfigRoute(request: Request, env: Env): Promise<Response | null> {
  const path = new URL(request.url).pathname;
  if (path !== "/v1/config" && path !== "/v1/admin/config") return null;

  if (path === "/v1/config") {
    if (request.method !== "GET") return json({ error: "method_not_allowed" }, 405);
    if (!env.DB) return json({ error: "config_unavailable" }, 503);
    try {
      const row = await readRow(env.DB);
      return json({
        min_build: row?.min_build ?? 0,
        testflight_url: row?.testflight_url ?? DEFAULT_TESTFLIGHT_URL,
        testflight_app_url: "itms-beta://",
        glasses_health: parseHealth(row?.glasses_health),
      });
    } catch {
      return json({ error: "config_unavailable" }, 503);
    }
  }

  if (!env.DIAG_ADMIN_TOKEN?.trim()) return json({ error: "admin_not_configured" }, 503);
  if (!(await isAdmin(request, env))) return json({ error: "unauthorized" }, 401);
  if (request.method !== "POST") return json({ error: "method_not_allowed" }, 405);
  if (!env.DB) return json({ error: "config_unavailable" }, 503);
  let body: { min_build?: unknown; testflight_url?: unknown; glasses_health?: unknown };
  try {
    body = (await request.json()) as typeof body;
  } catch {
    return json({ error: "invalid_json" }, 400);
  }
  if (!body || typeof body !== "object") return json({ error: "invalid_json" }, 400);
  const hasMin = body.min_build !== undefined;
  const hasHealth = body.glasses_health !== undefined;
  if (!hasMin && !hasHealth) return json({ error: "invalid_min_build" }, 400);
  if (hasMin && (typeof body.min_build !== "number" || !Number.isSafeInteger(body.min_build) || body.min_build < 0)) {
    return json({ error: "invalid_min_build" }, 400);
  }
  if (hasHealth && !validHealth(body.glasses_health)) return json({ error: "invalid_glasses_health" }, 400);

  await ensureTable(env.DB);
  const existing = await readRow(env.DB);
  const minBuild = hasMin ? (body.min_build as number) : (existing?.min_build ?? 0);
  const link = body.testflight_url ?? existing?.testflight_url ?? DEFAULT_TESTFLIGHT_URL;
  if (!validTestflightURL(link)) return json({ error: "invalid_testflight_url" }, 400);
  const health = hasHealth
    ? { ...parseHealth(existing?.glasses_health), ...(body.glasses_health as Record<string, number>) }
    : parseHealth(existing?.glasses_health);
  await env.DB.prepare(
    `INSERT INTO app_config (id, min_build, testflight_url, glasses_health, updated_at) VALUES (1, ?, ?, ?, ?)
     ON CONFLICT(id) DO UPDATE SET min_build = excluded.min_build, testflight_url = excluded.testflight_url, glasses_health = excluded.glasses_health, updated_at = excluded.updated_at`,
  ).bind(minBuild, link, JSON.stringify(health), new Date().toISOString()).run();
  return json({ ok: true, min_build: minBuild, testflight_url: link, testflight_app_url: "itms-beta://", glasses_health: health });
}
