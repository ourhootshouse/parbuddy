import { isAdmin } from "./adminPush";
import type { Env } from "./types";

const DEFAULT_TESTFLIGHT_URL = "https://testflight.apple.com";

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

export async function handleConfigRoute(request: Request, env: Env): Promise<Response | null> {
  const path = new URL(request.url).pathname;
  if (path !== "/v1/config" && path !== "/v1/admin/config") return null;

  if (path === "/v1/config") {
    if (request.method !== "GET") return json({ error: "method_not_allowed" }, 405);
    if (!env.DB) return json({ error: "config_unavailable" }, 503);
    try {
      const table = await env.DB.prepare("SELECT 1 AS found FROM sqlite_master WHERE type = 'table' AND name = 'app_config'").first();
      const row = table
        ? await env.DB.prepare("SELECT min_build, testflight_url FROM app_config WHERE id = 1").first<{ min_build: number; testflight_url: string }>()
        : null;
      return json({
        min_build: row?.min_build ?? 0,
        testflight_url: row?.testflight_url ?? DEFAULT_TESTFLIGHT_URL,
        testflight_app_url: "itms-beta://",
      });
    } catch {
      return json({ error: "config_unavailable" }, 503);
    }
  }

  if (!env.DIAG_ADMIN_TOKEN?.trim()) return json({ error: "admin_not_configured" }, 503);
  if (!(await isAdmin(request, env))) return json({ error: "unauthorized" }, 401);
  if (request.method !== "POST") return json({ error: "method_not_allowed" }, 405);
  if (!env.DB) return json({ error: "config_unavailable" }, 503);
  let body: { min_build?: unknown; testflight_url?: unknown };
  try {
    body = (await request.json()) as typeof body;
  } catch {
    return json({ error: "invalid_json" }, 400);
  }
  if (!body || typeof body.min_build !== "number" || !Number.isSafeInteger(body.min_build) || body.min_build < 0) {
    return json({ error: "invalid_min_build" }, 400);
  }
  const link = body.testflight_url ?? DEFAULT_TESTFLIGHT_URL;
  if (!validTestflightURL(link)) return json({ error: "invalid_testflight_url" }, 400);
  await ensureTable(env.DB);
  await env.DB.prepare(
    `INSERT INTO app_config (id, min_build, testflight_url, updated_at) VALUES (1, ?, ?, ?)
     ON CONFLICT(id) DO UPDATE SET min_build = excluded.min_build, testflight_url = excluded.testflight_url, updated_at = excluded.updated_at`,
  ).bind(body.min_build, link, new Date().toISOString()).run();
  return json({ ok: true, min_build: body.min_build, testflight_url: link, testflight_app_url: "itms-beta://" });
}
