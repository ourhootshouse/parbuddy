import { sendApnsAlert, type ApnsFetcher } from "./apns";
import type { Env } from "./types";

function json(data: unknown, status = 200): Response {
  return new Response(JSON.stringify(data), {
    status,
    headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store" },
  });
}

export async function isAdmin(request: Request, env: Env): Promise<boolean> {
  const expected = env.DIAG_ADMIN_TOKEN?.trim();
  if (!expected) return false;
  const auth = request.headers.get("authorization") ?? "";
  const match = /^Bearer\s+(.+)$/i.exec(auth.trim());
  const token = match ? match[1].trim() : "";
  if (!token) return false;
  const enc = new TextEncoder();
  const [a, b] = await Promise.all([
    crypto.subtle.digest("SHA-256", enc.encode(token)),
    crypto.subtle.digest("SHA-256", enc.encode(expected)),
  ]);
  const x = new Uint8Array(a);
  const y = new Uint8Array(b);
  let diff = 0;
  for (let i = 0; i < x.length; i++) diff |= x[i] ^ y[i];
  return diff === 0;
}

interface PushBody {
  handle?: unknown;
  installId?: unknown;
  title?: unknown;
  body?: unknown;
  environment?: unknown;
  requestId?: unknown;
}

export async function handleAdminPush(
  request: Request,
  env: Env,
  fetcher?: ApnsFetcher,
): Promise<Response | null> {
  if (new URL(request.url).pathname !== "/v1/admin/push") return null;
  if (!env.DIAG_ADMIN_TOKEN?.trim()) return json({ error: "admin_not_configured" }, 503);
  if (!(await isAdmin(request, env))) return json({ error: "unauthorized" }, 401);
  if (request.method !== "POST") return json({ error: "method_not_allowed" }, 405);
  if (!env.DB) return json({ error: "database_not_configured" }, 503);
  const db = env.DB;

  let input: PushBody;
  try {
    input = (await request.json()) as PushBody;
  } catch {
    return json({ error: "invalid_json" }, 400);
  }
  if (!input || typeof input !== "object") return json({ error: "invalid_json" }, 400);

  const handle = typeof input.handle === "string" ? input.handle.trim().replace(/^@/, "").toLowerCase() : "";
  const title = typeof input.title === "string" ? input.title.trim() : "";
  const body = typeof input.body === "string" ? input.body.trim() : "";
  const requestId = typeof input.requestId === "string" ? input.requestId.trim() : "";
  const environment = input.environment ?? "production";
  if (!handle || handle.length > 40) return json({ error: "handle_required" }, 400);
  if (!title || title.length > 120 || !body || body.length > 500) return json({ error: "invalid_message" }, 400);
  if (!/^[A-Za-z0-9_-]{8,100}$/.test(requestId)) return json({ error: "request_id_required" }, 400);
  if (environment !== "production" && environment !== "sandbox") return json({ error: "invalid_environment" }, 400);

  const user = await db.prepare("SELECT id, handle FROM users WHERE LOWER(handle) = ?").bind(handle)
    .first<{ id: string; handle: string }>();
  if (!user) return json({ error: "user_not_found", sent: false }, 404);

  if (input.installId !== undefined) {
    if (typeof input.installId !== "string" || !input.installId.trim()) return json({ error: "invalid_install" }, 400);
    const install = await db.prepare(
      "SELECT 1 AS found FROM diagnostics_reports WHERE install_id = ? AND user_id = ? LIMIT 1",
    ).bind(input.installId, user.id).first<{ found: number }>();
    if (!install) return json({ error: "install_mismatch", sent: false }, 409);
  }

  const tokens = await db.prepare(
    "SELECT token, sandbox, updated_at FROM device_tokens WHERE user_id = ? ORDER BY updated_at DESC",
  ).bind(user.id).all<{ token: string; sandbox: number; updated_at: string }>();
  const rows = tokens.results ?? [];
  if (rows.length === 0) return json({ error: "no_device_token", sent: false }, 404);

  const sandbox = environment === "sandbox";
  const matching = rows.filter((r) => (r.sandbox !== 0) === sandbox);
  if (matching.length === 0) return json({ error: "no_device_token_for_environment", sent: false }, 409);
  // Send exactly one notification: only the most recently updated matching device.
  const target = matching[0];

  await db.prepare(
    `CREATE TABLE IF NOT EXISTS admin_push_requests (
       request_id TEXT PRIMARY KEY,
       user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
       created_at TEXT NOT NULL,
       result_json TEXT
     )`,
  ).run();
  const inserted = await db.prepare(
    "INSERT OR IGNORE INTO admin_push_requests (request_id, user_id, created_at) VALUES (?, ?, ?) RETURNING request_id",
  ).bind(requestId, user.id, new Date().toISOString()).first<{ request_id: string }>();
  if (!inserted) {
    const previous = await db.prepare("SELECT result_json FROM admin_push_requests WHERE request_id = ?")
      .bind(requestId).first<{ result_json: string | null }>();
    return json({
      error: "duplicate_request",
      sent: false,
      previous: previous?.result_json ? JSON.parse(previous.result_json) : null,
    }, 409);
  }

  let apnsId: string | null = null;
  let apnsStatus = 0;
  let result: Record<string, unknown>;
  try {
    const send = fetcher ?? ((url: string, init: RequestInit) => fetch(url, init));
    const res = await sendApnsAlert(env, target.token, sandbox, {
      aps: { alert: { title, body }, sound: "default", "thread-id": "app-updates" },
      kind: "admin_message",
    }, async (url, init) => {
      const response = await send(url, init);
      apnsId = response.headers.get("apns-id");
      apnsStatus = response.status;
      return response;
    });
    result = {
      sent: res.ok,
      handle: user.handle,
      environment,
      apnsStatus: res.status || apnsStatus,
      apnsId,
      ...(res.reason ? { reason: res.reason } : {}),
    };
  } catch {
    result = { sent: false, handle: user.handle, environment, apnsStatus, apnsId, reason: "apns_request_failed" };
  }
  await db.prepare("UPDATE admin_push_requests SET result_json = ? WHERE request_id = ?")
    .bind(JSON.stringify(result), requestId).run();
  return json(result, result.sent ? 200 : 502);
}
