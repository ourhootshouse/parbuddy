import { sendApnsAlert, type ApnsFetcher, type ApnsPayload } from "./apns";
import {
  generateInviteCode,
  generateOpaqueToken,
  sha256Hex,
  verifyAppleIdentityToken,
  type AppleTokenVerifier,
} from "./appleAuth";
import { invitePage } from "./pages";
import type { Env, HighlightTag, LiveHoleScore, PublicUser, UserProfile } from "./types";

export interface SocialDeps {
  verifyApple?: AppleTokenVerifier;
  apnsFetch?: ApnsFetcher;
}

const API_ORIGIN = "https://parbuddy.ourhootshouse.workers.dev";
const MAX_CLIP_BYTES = 25 * 1024 * 1024;
const SESSION_TTL_MS = 90 * 24 * 60 * 60 * 1000;
const VALID_TAGS: ReadonlySet<string> = new Set(["hole_in_one", "eagle", "birdie", "great_shot"]);

const CORS_HEADERS = {
  "access-control-allow-origin": "*",
  "access-control-allow-methods": "GET, POST, PATCH, DELETE, OPTIONS",
  "access-control-allow-headers": "authorization, content-type, x-clip-meta, range",
};

function json(data: unknown, status = 200, extra: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(data), {
    status,
    headers: {
      "content-type": "application/json; charset=utf-8",
      "cache-control": "no-store",
      ...CORS_HEADERS,
      ...extra,
    },
  });
}

function nowIso(): string {
  return new Date().toISOString();
}

export function sanitizeHandle(raw: string): string | null {
  const cleaned = raw.trim().toLowerCase().replace(/^@+/, "");
  if (!/^[a-z0-9_]{3,24}$/.test(cleaned)) return null;
  return cleaned;
}

export function sanitizeDisplayName(raw: string): string | null {
  const cleaned = raw.trim().replace(/\s+/g, " ");
  if (cleaned.length < 1 || cleaned.length > 40) return null;
  return cleaned;
}

function deriveHandleBase(displayName: string, email?: string): string {
  const source = displayName || (email ? email.split("@")[0] : "") || "golfer";
  const base = source
    .toLowerCase()
    .replace(/[^a-z0-9_]+/g, "_")
    .replace(/^_+|_+$/g, "")
    .slice(0, 16);
  return base.length >= 3 ? base : "golfer";
}

export function formatToPar(toPar: number): string {
  if (toPar === 0) return "E";
  return toPar > 0 ? `+${toPar}` : `${toPar}`;
}

export function classifyHoleEvent(
  strokes: number,
  par: number,
): { kind: string; notable: boolean; label: string } {
  if (strokes === 1) return { kind: "hole_in_one", notable: true, label: "Hole-in-one!" };
  const diff = strokes - par;
  if (diff <= -3) return { kind: "albatross", notable: true, label: "Albatross" };
  if (diff === -2) return { kind: "eagle", notable: true, label: "Eagle" };
  if (diff === -1) return { kind: "birdie", notable: true, label: "Birdie" };
  return { kind: "par", notable: false, label: diff === 0 ? "Par" : `${strokes}` };
}

interface UserRow {
  id: string;
  apple_sub: string;
  handle: string;
  display_name: string;
  handicap: number | null;
  invite_code: string;
  notify_round_start: number;
  notify_birdie_or_better: number;
  notify_round_finish: number;
  notify_clips: number;
}

function toUserProfile(row: UserRow): UserProfile {
  return {
    id: row.id,
    handle: row.handle,
    displayName: row.display_name,
    handicap: row.handicap,
    inviteCode: row.invite_code,
    inviteUrl: `${API_ORIGIN}/invite/${row.invite_code}`,
    notifyRoundStart: row.notify_round_start !== 0,
    notifyBirdieOrBetter: row.notify_birdie_or_better !== 0,
    notifyRoundFinish: row.notify_round_finish !== 0,
    notifyClips: row.notify_clips !== 0,
  };
}

function toPublicUser(row: {
  id: string;
  handle: string;
  display_name: string;
  handicap: number | null;
}): PublicUser {
  return {
    id: row.id,
    handle: row.handle,
    displayName: row.display_name,
    handicap: row.handicap,
  };
}

async function readJson<T>(request: Request): Promise<T | null> {
  try {
    return (await request.json()) as T;
  } catch {
    return null;
  }
}

async function authenticate(request: Request, env: Env): Promise<UserRow | null> {
  if (!env.DB) return null;
  const auth = request.headers.get("authorization") || "";
  const match = /^Bearer\s+([A-Za-z0-9_-]{16,256})$/i.exec(auth.trim());
  if (!match) return null;
  const tokenHash = await sha256Hex(match[1]);
  const row = await env.DB.prepare(
    `SELECT u.* FROM sessions s
     JOIN users u ON u.id = s.user_id
     WHERE s.token_hash = ? AND s.expires_at > ?`,
  )
    .bind(tokenHash, nowIso())
    .first<UserRow>();
  return row ?? null;
}

async function isBlockedBetween(db: D1Database, a: string, b: string): Promise<boolean> {
  const row = await db
    .prepare(
      `SELECT id FROM friendships
       WHERE status = 'blocked'
         AND ((requester_id = ? AND addressee_id = ?) OR (requester_id = ? AND addressee_id = ?))`,
    )
    .bind(a, b, b, a)
    .first<{ id: string }>();
  return Boolean(row);
}

async function areFriends(db: D1Database, a: string, b: string): Promise<boolean> {
  if (a === b) return true;
  const row = await db
    .prepare(
      `SELECT id FROM friendships
       WHERE status = 'accepted'
         AND ((requester_id = ? AND addressee_id = ?) OR (requester_id = ? AND addressee_id = ?))`,
    )
    .bind(a, b, b, a)
    .first<{ id: string }>();
  return Boolean(row);
}

async function acceptedFriendIds(db: D1Database, userId: string): Promise<string[]> {
  const rows = await db
    .prepare(
      `SELECT CASE WHEN requester_id = ? THEN addressee_id ELSE requester_id END AS friend_id
       FROM friendships
       WHERE status = 'accepted' AND (requester_id = ? OR addressee_id = ?)`,
    )
    .bind(userId, userId, userId)
    .all<{ friend_id: string }>();
  return (rows.results ?? []).map((r) => r.friend_id);
}

type NotifyPrefColumn =
  | "notify_round_start"
  | "notify_birdie_or_better"
  | "notify_round_finish"
  | "notify_clips";

async function notifyFriends(
  env: Env,
  actorId: string,
  prefColumn: NotifyPrefColumn,
  payload: ApnsPayload,
  deps: SocialDeps,
): Promise<number> {
  if (!env.DB || !env.APNS_KEY || !env.APNS_KEY_ID || !env.APNS_TEAM_ID) return 0;

  // Select device tokens for accepted friends who have NOT muted actorId and have prefColumn = 1.
  const rows = await env.DB.prepare(
    `SELECT dt.token, dt.sandbox
     FROM friendships f
     JOIN users u ON u.id = CASE WHEN f.requester_id = ? THEN f.addressee_id ELSE f.requester_id END
     JOIN device_tokens dt ON dt.user_id = u.id
     WHERE f.status = 'accepted'
       AND (
         (f.requester_id = ? AND f.muted_by_addressee = 0)
         OR (f.addressee_id = ? AND f.muted_by_requester = 0)
       )
       AND u.${prefColumn} = 1`,
  )
    .bind(actorId, actorId, actorId)
    .all<{ token: string; sandbox: number }>();

  const targets = rows.results ?? [];
  let sent = 0;
  for (const target of targets) {
    try {
      const res = await sendApnsAlert(env, target.token, target.sandbox !== 0, payload, deps.apnsFetch);
      if (res.ok) {
        sent += 1;
      } else if (res.invalidToken) {
        await env.DB.prepare("DELETE FROM device_tokens WHERE token = ?").bind(target.token).run();
      }
    } catch {
      /* ignore transient APNs failure */
    }
  }
  return sent;
}

function schedulePush(ctx: ExecutionContext | undefined, work: Promise<unknown>): void {
  if (ctx) {
    ctx.waitUntil(work);
  }
}

export async function handleInvitePage(code: string, env: Env): Promise<Response> {
  const cleaned = code.trim().toLowerCase();
  let inviter: { displayName: string; handle: string } | null = null;
  if (env.DB && /^[a-z0-9]{4,20}$/.test(cleaned)) {
    const row = await env.DB.prepare("SELECT display_name, handle FROM users WHERE invite_code = ?")
      .bind(cleaned)
      .first<{ display_name: string; handle: string }>();
    if (row) inviter = { displayName: row.display_name, handle: row.handle };
  }
  return new Response(invitePage(cleaned, inviter), {
    status: 200,
    headers: { "content-type": "text/html; charset=utf-8", "cache-control": "no-store" },
  });
}

export async function handleSocialRoute(
  request: Request,
  env: Env,
  ctx?: ExecutionContext,
  deps: SocialDeps = {},
): Promise<Response | null> {
  const url = new URL(request.url);
  const path = url.pathname;

  if (path.startsWith("/invite/")) {
    if (request.method !== "GET" && request.method !== "HEAD") return json({ error: "method_not_allowed" }, 405);
    const code = decodeURIComponent(path.slice("/invite/".length).split("/")[0] || "");
    return handleInvitePage(code, env);
  }

  const isSocial =
    path === "/v1/auth/apple" ||
    path === "/v1/me" ||
    path === "/v1/devices" ||
    path.startsWith("/v1/devices/") ||
    path === "/v1/users/search" ||
    path === "/v1/friends" ||
    path.startsWith("/v1/friends/") ||
    path === "/v1/reports" ||
    path === "/v1/rounds" ||
    path.startsWith("/v1/rounds/") ||
    path === "/v1/feed" ||
    path === "/v1/clips" ||
    path.startsWith("/v1/clips/");

  if (!isSocial) return null;

  if (!env.DB) {
    return json({ error: "social_not_configured" }, 503);
  }
  const db = env.DB;

  // --- POST /v1/auth/apple ---
  if (path === "/v1/auth/apple") {
    if (request.method !== "POST") return json({ error: "method_not_allowed" }, 405);
    const body = await readJson<{
      identityToken?: string;
      displayName?: string;
      handle?: string;
      handicap?: number | null;
    }>(request);
    if (!body?.identityToken || typeof body.identityToken !== "string") {
      return json({ error: "missing_identity_token" }, 400);
    }

    const verifier = deps.verifyApple ?? verifyAppleIdentityToken;
    const audience = env.APNS_BUNDLE_ID || "com.ourhootshouse.parbuddy";
    let verified;
    try {
      verified = await verifier(body.identityToken, audience);
    } catch (err) {
      return json({ error: "invalid_apple_token", detail: err instanceof Error ? err.message : "verify_failed" }, 401);
    }

    let user = await db
      .prepare("SELECT * FROM users WHERE apple_sub = ?")
      .bind(verified.sub)
      .first<UserRow>();

    const now = nowIso();
    if (!user) {
      const displayName = sanitizeDisplayName(body.displayName || "") || "Golfer";
      let handle = body.handle ? sanitizeHandle(body.handle) : null;
      if (!handle) {
        const base = deriveHandleBase(displayName, verified.email);
        handle = base;
        for (let attempt = 0; attempt < 10; attempt += 1) {
          const exists = await db.prepare("SELECT id FROM users WHERE handle = ?").bind(handle).first();
          if (!exists) break;
          handle = `${base}_${generateInviteCode().slice(0, 4)}`.slice(0, 24);
        }
      } else {
        const taken = await db.prepare("SELECT id FROM users WHERE handle = ?").bind(handle).first();
        if (taken) return json({ error: "handle_taken" }, 409);
      }

      const handicap =
        typeof body.handicap === "number" && Number.isFinite(body.handicap) && body.handicap >= -10 && body.handicap <= 54
          ? Math.round(body.handicap * 10) / 10
          : null;

      const id = crypto.randomUUID();
      const inviteCode = generateInviteCode();
      await db
        .prepare(
          `INSERT INTO users (id, apple_sub, handle, display_name, handicap, invite_code, created_at, updated_at)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
        )
        .bind(id, verified.sub, handle, displayName, handicap, inviteCode, now, now)
        .run();

      user = await db.prepare("SELECT * FROM users WHERE id = ?").bind(id).first<UserRow>();
    }

    if (!user) return json({ error: "user_creation_failed" }, 500);

    const token = generateOpaqueToken(32);
    const tokenHash = await sha256Hex(token);
    const expiresAt = new Date(Date.now() + SESSION_TTL_MS).toISOString();
    await db
      .prepare("INSERT INTO sessions (token_hash, user_id, created_at, expires_at) VALUES (?, ?, ?, ?)")
      .bind(tokenHash, user.id, now, expiresAt)
      .run();

    return json({ token, user: toUserProfile(user) }, 200);
  }

  // All remaining social routes require authentication.
  const me = await authenticate(request, env);
  if (!me) return json({ error: "unauthorized" }, 401);

  // --- /v1/me ---
  if (path === "/v1/me") {
    if (request.method === "GET") {
      return json({ user: toUserProfile(me) });
    }
    if (request.method === "PATCH") {
      const body = await readJson<{
        displayName?: string;
        handle?: string;
        handicap?: number | null;
        notifyRoundStart?: boolean;
        notifyBirdieOrBetter?: boolean;
        notifyRoundFinish?: boolean;
        notifyClips?: boolean;
      }>(request);
      if (!body) return json({ error: "invalid_json" }, 400);

      let nextHandle = me.handle;
      if (body.handle !== undefined) {
        const cleaned = sanitizeHandle(body.handle);
        if (!cleaned) return json({ error: "invalid_handle" }, 400);
        if (cleaned !== me.handle) {
          const taken = await db
            .prepare("SELECT id FROM users WHERE handle = ? AND id != ?")
            .bind(cleaned, me.id)
            .first();
          if (taken) return json({ error: "handle_taken" }, 409);
          nextHandle = cleaned;
        }
      }

      let nextDisplay = me.display_name;
      if (body.displayName !== undefined) {
        const cleaned = sanitizeDisplayName(body.displayName);
        if (!cleaned) return json({ error: "invalid_display_name" }, 400);
        nextDisplay = cleaned;
      }

      let nextHandicap = me.handicap;
      if (body.handicap !== undefined) {
        if (body.handicap === null) {
          nextHandicap = null;
        } else if (
          typeof body.handicap === "number" &&
          Number.isFinite(body.handicap) &&
          body.handicap >= -10 &&
          body.handicap <= 54
        ) {
          nextHandicap = Math.round(body.handicap * 10) / 10;
        } else {
          return json({ error: "invalid_handicap" }, 400);
        }
      }

      const nStart = body.notifyRoundStart !== undefined ? (body.notifyRoundStart ? 1 : 0) : me.notify_round_start;
      const nBirdie =
        body.notifyBirdieOrBetter !== undefined ? (body.notifyBirdieOrBetter ? 1 : 0) : me.notify_birdie_or_better;
      const nFinish = body.notifyRoundFinish !== undefined ? (body.notifyRoundFinish ? 1 : 0) : me.notify_round_finish;
      const nClips = body.notifyClips !== undefined ? (body.notifyClips ? 1 : 0) : me.notify_clips;

      await db
        .prepare(
          `UPDATE users
           SET handle = ?, display_name = ?, handicap = ?,
               notify_round_start = ?, notify_birdie_or_better = ?, notify_round_finish = ?, notify_clips = ?,
               updated_at = ?
           WHERE id = ?`,
        )
        .bind(nextHandle, nextDisplay, nextHandicap, nStart, nBirdie, nFinish, nClips, nowIso(), me.id)
        .run();

      const updated = await db.prepare("SELECT * FROM users WHERE id = ?").bind(me.id).first<UserRow>();
      return json({ user: toUserProfile(updated!) });
    }
    if (request.method === "DELETE") {
      // Delete all user clips from R2 first, then purge all D1 rows for this user.
      const userClips = await db
        .prepare("SELECT r2_key FROM clips WHERE user_id = ?")
        .bind(me.id)
        .all<{ r2_key: string }>();
      if (env.CLIPS) {
        for (const c of userClips.results ?? []) {
          try {
            await env.CLIPS.delete(c.r2_key);
          } catch {
            /* continue cleanup */
          }
        }
      }
      await db.prepare("DELETE FROM clip_likes WHERE user_id = ? OR clip_id IN (SELECT id FROM clips WHERE user_id = ?)").bind(me.id, me.id).run();
      await db.prepare("DELETE FROM clips WHERE user_id = ?").bind(me.id).run();
      await db.prepare("DELETE FROM round_events WHERE user_id = ?").bind(me.id).run();
      await db.prepare("DELETE FROM live_rounds WHERE user_id = ?").bind(me.id).run();
      await db.prepare("DELETE FROM device_tokens WHERE user_id = ?").bind(me.id).run();
      await db.prepare("DELETE FROM friendships WHERE requester_id = ? OR addressee_id = ?").bind(me.id, me.id).run();
      await db.prepare("DELETE FROM reports WHERE reporter_id = ?").bind(me.id).run();
      await db.prepare("DELETE FROM sessions WHERE user_id = ?").bind(me.id).run();
      await db.prepare("DELETE FROM users WHERE id = ?").bind(me.id).run();
      return json({ deleted: true });
    }
    return json({ error: "method_not_allowed" }, 405);
  }

  // --- /v1/devices ---
  if (path === "/v1/devices" && request.method === "POST") {
    const body = await readJson<{ token?: string; sandbox?: boolean }>(request);
    const token = (body?.token || "").trim();
    if (!/^[a-fA-F0-9]{32,256}$/.test(token)) return json({ error: "invalid_device_token" }, 400);
    await db
      .prepare(
        `INSERT INTO device_tokens (token, user_id, sandbox, updated_at)
         VALUES (?, ?, ?, ?)
         ON CONFLICT(token) DO UPDATE SET user_id = excluded.user_id, sandbox = excluded.sandbox, updated_at = excluded.updated_at`,
      )
      .bind(token.toLowerCase(), me.id, body?.sandbox ? 1 : 0, nowIso())
      .run();
    return json({ registered: true });
  }
  const devMatch = /^\/v1\/devices\/([^/]+)$/.exec(path);
  if (devMatch && request.method === "DELETE") {
    const token = decodeURIComponent(devMatch[1]).toLowerCase();
    await db.prepare("DELETE FROM device_tokens WHERE token = ? AND user_id = ?").bind(token, me.id).run();
    return json({ deleted: true });
  }

  // --- GET /v1/users/search?q=... ---
  if (path === "/v1/users/search" && request.method === "GET") {
    const qRaw = (url.searchParams.get("q") || "").trim().replace(/^@+/, "");
    if (qRaw.length < 2) return json({ users: [] });
    const like = `%${qRaw.toLowerCase()}%`;
    const rows = await db
      .prepare(
        `SELECT u.id, u.handle, u.display_name, u.handicap
         FROM users u
         WHERE u.id != ?
           AND (lower(u.handle) LIKE ? OR lower(u.display_name) LIKE ?)
           AND NOT EXISTS (
             SELECT 1 FROM friendships b
             WHERE b.status = 'blocked'
               AND ((b.requester_id = ? AND b.addressee_id = u.id) OR (b.requester_id = u.id AND b.addressee_id = ?))
           )
         ORDER BY CASE WHEN lower(u.handle) = ? THEN 0 ELSE 1 END, u.handle ASC
         LIMIT 20`,
      )
      .bind(me.id, like, like, me.id, me.id, qRaw.toLowerCase())
      .all<{ id: string; handle: string; display_name: string; handicap: number | null }>();
    return json({ users: (rows.results ?? []).map(toPublicUser) });
  }

  // --- GET /v1/friends ---
  if (path === "/v1/friends" && request.method === "GET") {
    const rows = await db
      .prepare(
        `SELECT f.id, f.requester_id, f.addressee_id, f.status,
                f.muted_by_requester, f.muted_by_addressee, f.created_at,
                u.id AS other_id, u.handle, u.display_name, u.handicap
         FROM friendships f
         JOIN users u ON u.id = CASE WHEN f.requester_id = ? THEN f.addressee_id ELSE f.requester_id END
         WHERE (f.requester_id = ? OR f.addressee_id = ?) AND f.status != 'blocked'
         ORDER BY f.updated_at DESC`,
      )
      .bind(me.id, me.id, me.id)
      .all<{
        id: string;
        requester_id: string;
        addressee_id: string;
        status: string;
        muted_by_requester: number;
        muted_by_addressee: number;
        created_at: string;
        other_id: string;
        handle: string;
        display_name: string;
        handicap: number | null;
      }>();

    const friends = [];
    const incomingRequests = [];
    const outgoingRequests = [];
    for (const r of rows.results ?? []) {
      const user = { id: r.other_id, handle: r.handle, displayName: r.display_name, handicap: r.handicap };
      const muted = r.requester_id === me.id ? r.muted_by_requester !== 0 : r.muted_by_addressee !== 0;
      if (r.status === "accepted") {
        friends.push({ friendshipId: r.id, user, muted, since: r.created_at });
      } else if (r.status === "pending") {
        if (r.addressee_id === me.id) {
          incomingRequests.push({ friendshipId: r.id, user, createdAt: r.created_at });
        } else {
          outgoingRequests.push({ friendshipId: r.id, user, createdAt: r.created_at });
        }
      }
    }
    return json({ friends, incomingRequests, outgoingRequests });
  }

  // --- POST /v1/friends/request ---
  if (path === "/v1/friends/request" && request.method === "POST") {
    const body = await readJson<{ handle?: string; userId?: string; inviteCode?: string }>(request);
    if (!body) return json({ error: "invalid_json" }, 400);

    let target: UserRow | null = null;
    let viaInvite = false;
    if (body.inviteCode) {
      viaInvite = true;
      target = await db
        .prepare("SELECT * FROM users WHERE invite_code = ?")
        .bind(body.inviteCode.trim().toLowerCase())
        .first<UserRow>();
    } else if (body.handle) {
      const cleaned = sanitizeHandle(body.handle);
      if (!cleaned) return json({ error: "invalid_handle" }, 400);
      target = await db.prepare("SELECT * FROM users WHERE handle = ?").bind(cleaned).first<UserRow>();
    } else if (body.userId) {
      target = await db.prepare("SELECT * FROM users WHERE id = ?").bind(body.userId).first<UserRow>();
    } else {
      return json({ error: "missing_target" }, 400);
    }

    if (!target) return json({ error: "user_not_found" }, 404);
    if (target.id === me.id) return json({ error: "cannot_add_self" }, 400);
    if (await isBlockedBetween(db, me.id, target.id)) return json({ error: "blocked" }, 403);

    const existing = await db
      .prepare(
        `SELECT * FROM friendships
         WHERE (requester_id = ? AND addressee_id = ?) OR (requester_id = ? AND addressee_id = ?)`,
      )
      .bind(me.id, target.id, target.id, me.id)
      .first<{ id: string; requester_id: string; addressee_id: string; status: string }>();

    const now = nowIso();
    if (existing) {
      if (existing.status === "accepted") {
        return json({ friendshipId: existing.id, status: "accepted", user: toPublicUser(target) });
      }
      if (existing.status === "pending" && (existing.addressee_id === me.id || viaInvite)) {
        await db
          .prepare("UPDATE friendships SET status = 'accepted', updated_at = ? WHERE id = ?")
          .bind(now, existing.id)
          .run();
        return json({ friendshipId: existing.id, status: "accepted", user: toPublicUser(target) });
      }
      return json({ friendshipId: existing.id, status: existing.status, user: toPublicUser(target) });
    }

    const id = crypto.randomUUID();
    const initialStatus = viaInvite ? "accepted" : "pending";
    await db
      .prepare(
        `INSERT INTO friendships (id, requester_id, addressee_id, status, created_at, updated_at)
         VALUES (?, ?, ?, ?, ?, ?)`,
      )
      .bind(id, me.id, target.id, initialStatus, now, now)
      .run();

    return json({ friendshipId: id, status: initialStatus, user: toPublicUser(target) }, 201);
  }

  // --- POST /v1/friends/block ---
  if (path === "/v1/friends/block" && request.method === "POST") {
    const body = await readJson<{ userId?: string }>(request);
    if (!body?.userId || body.userId === me.id) return json({ error: "invalid_user_id" }, 400);
    const now = nowIso();
    await db
      .prepare(
        `DELETE FROM friendships
         WHERE (requester_id = ? AND addressee_id = ?) OR (requester_id = ? AND addressee_id = ?)`,
      )
      .bind(me.id, body.userId, body.userId, me.id)
      .run();
    await db
      .prepare(
        `INSERT INTO friendships (id, requester_id, addressee_id, status, created_at, updated_at)
         VALUES (?, ?, ?, 'blocked', ?, ?)`,
      )
      .bind(crypto.randomUUID(), me.id, body.userId, now, now)
      .run();
    return json({ blocked: true });
  }

  // --- /v1/friends/:id/(accept|decline|mute) and DELETE /v1/friends/:id ---
  const friendAction = /^\/v1\/friends\/([^/]+)\/(accept|decline|mute)$/.exec(path);
  if (friendAction) {
    const fid = friendAction[1];
    const action = friendAction[2];
    const row = await db
      .prepare("SELECT * FROM friendships WHERE id = ? AND (requester_id = ? OR addressee_id = ?)")
      .bind(fid, me.id, me.id)
      .first<{ id: string; requester_id: string; addressee_id: string; status: string }>();
    if (!row) return json({ error: "friendship_not_found" }, 404);

    if (action === "accept" && request.method === "POST") {
      if (row.addressee_id !== me.id) return json({ error: "forbidden" }, 403);
      await db
        .prepare("UPDATE friendships SET status = 'accepted', updated_at = ? WHERE id = ?")
        .bind(nowIso(), fid)
        .run();
      return json({ friendshipId: fid, status: "accepted" });
    }
    if (action === "decline" && request.method === "POST") {
      await db.prepare("DELETE FROM friendships WHERE id = ?").bind(fid).run();
      return json({ deleted: true });
    }
    if (action === "mute" && request.method === "PATCH") {
      const body = await readJson<{ muted?: boolean }>(request);
      const val = body?.muted ? 1 : 0;
      const col = row.requester_id === me.id ? "muted_by_requester" : "muted_by_addressee";
      await db
        .prepare(`UPDATE friendships SET ${col} = ?, updated_at = ? WHERE id = ?`)
        .bind(val, nowIso(), fid)
        .run();
      return json({ friendshipId: fid, muted: val === 1 });
    }
    return json({ error: "method_not_allowed" }, 405);
  }

  const friendDelete = /^\/v1\/friends\/([^/]+)$/.exec(path);
  if (friendDelete && request.method === "DELETE") {
    await db
      .prepare("DELETE FROM friendships WHERE id = ? AND (requester_id = ? OR addressee_id = ?)")
      .bind(friendDelete[1], me.id, me.id)
      .run();
    return json({ deleted: true });
  }

  // --- POST /v1/reports ---
  if (path === "/v1/reports" && request.method === "POST") {
    const body = await readJson<{ targetUserId?: string; targetClipId?: string; reason?: string }>(request);
    const reason = (body?.reason || "").trim().slice(0, 300);
    if (!reason || (!body?.targetUserId && !body?.targetClipId)) {
      return json({ error: "invalid_report" }, 400);
    }
    const id = crypto.randomUUID();
    await db
      .prepare(
        `INSERT INTO reports (id, reporter_id, target_user_id, target_clip_id, reason, created_at)
         VALUES (?, ?, ?, ?, ?, ?)`,
      )
      .bind(id, me.id, body.targetUserId ?? null, body.targetClipId ?? null, reason, nowIso())
      .run();
    return json({ reportId: id, received: true }, 201);
  }

  // --- POST /v1/rounds (start live round) ---
  if (path === "/v1/rounds" && request.method === "POST") {
    const body = await readJson<{ id?: string; courseName?: string; teeName?: string; holeCount?: number }>(request);
    const courseName = (body?.courseName || "").trim().slice(0, 120);
    if (!courseName) return json({ error: "missing_course_name" }, 400);
    const holeCount = Math.min(Math.max(Math.trunc(body?.holeCount ?? 18), 1), 18);
    const id = body?.id && /^[a-zA-Z0-9-]{8,64}$/.test(body.id) ? body.id : crypto.randomUUID();
    const now = nowIso();
    const summary = `${me.display_name} teed off at ${courseName}`;

    await db
      .prepare(
        `INSERT INTO live_rounds (id, user_id, course_name, tee_name, hole_count, status, thru, total_strokes, total_par, to_par, scores_json, last_event_text, started_at, updated_at)
         VALUES (?, ?, ?, ?, ?, 'active', 0, 0, 0, 0, '[]', ?, ?, ?)
         ON CONFLICT(id) DO UPDATE SET course_name = excluded.course_name, status = 'active', updated_at = excluded.updated_at`,
      )
      .bind(id, me.id, courseName, body?.teeName?.slice(0, 40) ?? null, holeCount, summary, now, now)
      .run();

    await db
      .prepare(
        `INSERT INTO round_events (id, round_id, user_id, kind, summary, created_at)
         VALUES (?, ?, ?, 'round_started', ?, ?)`,
      )
      .bind(crypto.randomUUID(), id, me.id, summary, now)
      .run();

    const pushPromise = notifyFriends(
      env,
      me.id,
      "notify_round_start",
      {
        aps: {
          alert: { title: `${me.display_name} teed off`, body: `Live round at ${courseName}` },
          sound: "default",
          "thread-id": `round-${id}`,
        },
        kind: "round_started",
        roundId: id,
        userId: me.id,
      },
      deps,
    );
    schedulePush(ctx, pushPromise);
    if (!ctx) await pushPromise;

    return json({ round: { id, courseName, status: "active", thru: 0, toPar: 0 } }, 201);
  }

  // --- POST /v1/rounds/:id/hole ---
  const holeMatch = /^\/v1\/rounds\/([^/]+)\/hole$/.exec(path);
  if (holeMatch && request.method === "POST") {
    const roundId = holeMatch[1];
    const round = await db
      .prepare("SELECT * FROM live_rounds WHERE id = ? AND user_id = ?")
      .bind(roundId, me.id)
      .first<{
        id: string;
        course_name: string;
        scores_json: string;
        status: string;
      }>();
    if (!round) return json({ error: "round_not_found" }, 404);

    const body = await readJson<{ hole?: number; par?: number; strokes?: number }>(request);
    const hole = Math.trunc(body?.hole ?? 0);
    const par = Math.trunc(body?.par ?? 0);
    const strokes = Math.trunc(body?.strokes ?? 0);
    if (hole < 1 || hole > 18 || par < 3 || par > 6 || strokes < 1 || strokes > 20) {
      return json({ error: "invalid_hole_score" }, 400);
    }

    let scores: LiveHoleScore[] = [];
    try {
      scores = JSON.parse(round.scores_json) as LiveHoleScore[];
    } catch {
      scores = [];
    }
    const prev = scores.find((s) => s.hole === hole);
    const filtered = scores.filter((s) => s.hole !== hole);
    filtered.push({ hole, par, strokes });
    filtered.sort((a, b) => a.hole - b.hole);

    const thru = filtered.length;
    const totalStrokes = filtered.reduce((acc, s) => acc + s.strokes, 0);
    const totalPar = filtered.reduce((acc, s) => acc + s.par, 0);
    const toPar = totalStrokes - totalPar;
    const classification = classifyHoleEvent(strokes, par);
    const summary = classification.notable
      ? `${me.display_name} made ${classification.label} on #${hole} (${formatToPar(toPar)} thru ${thru})`
      : `${me.display_name} scored ${strokes} on #${hole} (${formatToPar(toPar)} thru ${thru})`;
    const now = nowIso();

    await db
      .prepare(
        `UPDATE live_rounds
         SET thru = ?, total_strokes = ?, total_par = ?, to_par = ?, scores_json = ?, last_event_text = ?, updated_at = ?
         WHERE id = ?`,
      )
      .bind(thru, totalStrokes, totalPar, toPar, JSON.stringify(filtered), summary, now, roundId)
      .run();

    const shouldRecordAndPush = classification.notable && (!prev || prev.strokes !== strokes);
    if (shouldRecordAndPush) {
      await db
        .prepare(
          `INSERT INTO round_events (id, round_id, user_id, kind, hole, strokes, par, to_par, summary, created_at)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
        )
        .bind(crypto.randomUUID(), roundId, me.id, classification.kind, hole, strokes, par, toPar, summary, now)
        .run();

      const pushPromise = notifyFriends(
        env,
        me.id,
        "notify_birdie_or_better",
        {
          aps: {
            alert: {
              title: `${classification.label} · ${me.display_name}`,
              body: `Hole #${hole} at ${round.course_name} · ${formatToPar(toPar)} thru ${thru}`,
            },
            sound: "default",
            "thread-id": `round-${roundId}`,
          },
          kind: classification.kind,
          roundId,
          userId: me.id,
        },
        deps,
      );
      schedulePush(ctx, pushPromise);
      if (!ctx) await pushPromise;
    }

    return json({
      round: {
        id: roundId,
        thru,
        totalStrokes,
        totalPar,
        toPar,
        eventKind: classification.kind,
        notable: classification.notable,
      },
    });
  }

  // --- POST /v1/rounds/:id/finish ---
  const finishMatch = /^\/v1\/rounds\/([^/]+)\/finish$/.exec(path);
  if (finishMatch && request.method === "POST") {
    const roundId = finishMatch[1];
    const round = await db
      .prepare("SELECT * FROM live_rounds WHERE id = ? AND user_id = ?")
      .bind(roundId, me.id)
      .first<{
        id: string;
        course_name: string;
        thru: number;
        total_strokes: number;
        to_par: number;
        status: string;
      }>();
    if (!round) return json({ error: "round_not_found" }, 404);

    const now = nowIso();
    const scoreText =
      round.thru > 0 ? `${round.total_strokes} (${formatToPar(round.to_par)})` : "round complete";
    const summary = `${me.display_name} finished at ${round.course_name}: ${scoreText}`;

    await db
      .prepare(
        `UPDATE live_rounds
         SET status = 'finished', ended_at = ?, last_event_text = ?, updated_at = ?
         WHERE id = ?`,
      )
      .bind(now, summary, now, roundId)
      .run();

    await db
      .prepare(
        `INSERT INTO round_events (id, round_id, user_id, kind, to_par, summary, created_at)
         VALUES (?, ?, ?, 'round_finished', ?, ?, ?)`,
      )
      .bind(crypto.randomUUID(), roundId, me.id, round.to_par, summary, now)
      .run();

    const pushPromise = notifyFriends(
      env,
      me.id,
      "notify_round_finish",
      {
        aps: {
          alert: {
            title: `${me.display_name} finished · ${scoreText}`,
            body: round.course_name,
          },
          sound: "default",
          "thread-id": `round-${roundId}`,
        },
        kind: "round_finished",
        roundId,
        userId: me.id,
      },
      deps,
    );
    schedulePush(ctx, pushPromise);
    if (!ctx) await pushPromise;

    return json({ round: { id: roundId, status: "finished", totalStrokes: round.total_strokes, toPar: round.to_par } });
  }

  // --- POST /v1/clips (stream video upload to R2) ---
  if (path === "/v1/clips" && request.method === "POST") {
    if (!env.CLIPS) return json({ error: "clips_storage_not_configured" }, 503);
    const contentType = (request.headers.get("content-type") || "video/mp4").split(";")[0].trim().toLowerCase();
    if (contentType !== "video/mp4" && contentType !== "video/quicktime") {
      return json({ error: "unsupported_media_type" }, 415);
    }
    const lenHeader = request.headers.get("content-length");
    const declaredLen = lenHeader ? Number(lenHeader) : 0;
    if (declaredLen > MAX_CLIP_BYTES) {
      return json({ error: "clip_too_large", maxBytes: MAX_CLIP_BYTES }, 413);
    }
    if (!request.body) return json({ error: "empty_body" }, 400);

    let meta: {
      caption?: string;
      courseName?: string;
      hole?: number;
      club?: string;
      highlightTag?: string;
      roundId?: string;
    } = {};
    const metaHeader = request.headers.get("x-clip-meta");
    if (metaHeader) {
      try {
        const bin = atob(metaHeader);
        const bytes = new Uint8Array(bin.length);
        for (let i = 0; i < bin.length; i += 1) bytes[i] = bin.charCodeAt(i);
        meta = JSON.parse(new TextDecoder().decode(bytes));
      } catch {
        return json({ error: "invalid_clip_metadata" }, 400);
      }
    } else {
      meta = {
        caption: url.searchParams.get("caption") ?? undefined,
        courseName: url.searchParams.get("courseName") ?? undefined,
        hole: url.searchParams.get("hole") ? Number(url.searchParams.get("hole")) : undefined,
        club: url.searchParams.get("club") ?? undefined,
        highlightTag: url.searchParams.get("highlightTag") ?? undefined,
        roundId: url.searchParams.get("roundId") ?? undefined,
      };
    }

    const highlightTag: HighlightTag = VALID_TAGS.has(meta.highlightTag || "")
      ? (meta.highlightTag as HighlightTag)
      : "great_shot";
    const caption = (meta.caption || "").trim().slice(0, 200);
    const courseName = meta.courseName ? meta.courseName.trim().slice(0, 120) : null;
    const hole = meta.hole && Number.isInteger(meta.hole) && meta.hole >= 1 && meta.hole <= 18 ? meta.hole : null;
    const club = meta.club ? meta.club.trim().slice(0, 32) : null;

    const clipId = crypto.randomUUID();
    const ext = contentType === "video/quicktime" ? "mov" : "mp4";
    const r2Key = `clips/${me.id}/${clipId}.${ext}`;

    const putResult = await env.CLIPS.put(r2Key, request.body, {
      httpMetadata: { contentType },
      customMetadata: { userId: me.id, clipId, highlightTag },
    });
    const sizeBytes = putResult?.size ?? declaredLen;
    if (sizeBytes > MAX_CLIP_BYTES) {
      await env.CLIPS.delete(r2Key);
      return json({ error: "clip_too_large", maxBytes: MAX_CLIP_BYTES }, 413);
    }

    const now = nowIso();
    await db
      .prepare(
        `INSERT INTO clips (id, user_id, round_id, r2_key, content_type, size_bytes, caption, course_name, hole, club, highlight_tag, created_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
      )
      .bind(clipId, me.id, meta.roundId ?? null, r2Key, contentType, sizeBytes, caption, courseName, hole, club, highlightTag, now)
      .run();

    if (highlightTag === "hole_in_one") {
      const holePart = hole ? ` on #${hole}` : "";
      const coursePart = courseName ? ` at ${courseName}` : "";
      const pushPromise = notifyFriends(
        env,
        me.id,
        "notify_clips",
        {
          aps: {
            alert: {
              title: `HOLE IN ONE! · ${me.display_name}`,
              body: caption || `Watch the shot tracer clip${holePart}${coursePart}!`,
            },
            sound: "default",
            "thread-id": `clip-${clipId}`,
          },
          kind: "hole_in_one_clip",
          clipId,
          userId: me.id,
        },
        deps,
      );
      schedulePush(ctx, pushPromise);
      if (!ctx) await pushPromise;
    }

    return json(
      {
        clip: {
          id: clipId,
          videoPath: `/v1/clips/${clipId}/video`,
          caption,
          courseName,
          hole,
          club,
          highlightTag,
          sizeBytes,
          createdAt: now,
        },
      },
      201,
    );
  }

  // --- GET /v1/clips/:id/video (friends-only R2 streaming with Range support) ---
  const clipVideoMatch = /^\/v1\/clips\/([^/]+)\/video$/.exec(path);
  if (clipVideoMatch && (request.method === "GET" || request.method === "HEAD")) {
    if (!env.CLIPS) return json({ error: "clips_storage_not_configured" }, 503);
    const clip = await db
      .prepare("SELECT id, user_id, r2_key, content_type, size_bytes FROM clips WHERE id = ?")
      .bind(clipVideoMatch[1])
      .first<{ id: string; user_id: string; r2_key: string; content_type: string; size_bytes: number }>();
    if (!clip) return json({ error: "clip_not_found" }, 404);
    if (!(await areFriends(db, me.id, clip.user_id))) {
      return json({ error: "forbidden" }, 403);
    }

    const rangeHeader = request.headers.get("range");
    const obj = await env.CLIPS.get(clip.r2_key, rangeHeader ? { range: request.headers } : undefined);
    if (!obj) return json({ error: "clip_file_missing" }, 404);

    const headers = new Headers({
      "content-type": obj.httpMetadata?.contentType || clip.content_type || "video/mp4",
      "accept-ranges": "bytes",
      "cache-control": "private, max-age=3600",
      ...CORS_HEADERS,
    });

    if (rangeHeader && obj.range && "offset" in obj.range && "length" in obj.range) {
      const start = obj.range.offset ?? 0;
      const len = obj.range.length ?? obj.size - start;
      const end = start + len - 1;
      headers.set("content-range", `bytes ${start}-${end}/${obj.size}`);
      headers.set("content-length", String(len));
      return new Response(request.method === "HEAD" ? null : obj.body, { status: 206, headers });
    }
    headers.set("content-length", String(obj.size));
    return new Response(request.method === "HEAD" ? null : obj.body, { status: 200, headers });
  }

  // --- POST /v1/clips/:id/like ---
  const clipLikeMatch = /^\/v1\/clips\/([^/]+)\/like$/.exec(path);
  if (clipLikeMatch && request.method === "POST") {
    const clipId = clipLikeMatch[1];
    const clip = await db.prepare("SELECT id, user_id FROM clips WHERE id = ?").bind(clipId).first<{ id: string; user_id: string }>();
    if (!clip) return json({ error: "clip_not_found" }, 404);
    if (!(await areFriends(db, me.id, clip.user_id))) return json({ error: "forbidden" }, 403);

    const existing = await db
      .prepare("SELECT clip_id FROM clip_likes WHERE clip_id = ? AND user_id = ?")
      .bind(clipId, me.id)
      .first();
    let liked = false;
    if (existing) {
      await db.prepare("DELETE FROM clip_likes WHERE clip_id = ? AND user_id = ?").bind(clipId, me.id).run();
    } else {
      await db
        .prepare("INSERT INTO clip_likes (clip_id, user_id, created_at) VALUES (?, ?, ?)")
        .bind(clipId, me.id, nowIso())
        .run();
      liked = true;
    }
    const countRow = await db
      .prepare("SELECT COUNT(*) AS cnt FROM clip_likes WHERE clip_id = ?")
      .bind(clipId)
      .first<{ cnt: number }>();
    return json({ clipId, liked, likeCount: Number(countRow?.cnt ?? 0) });
  }

  // --- DELETE /v1/clips/:id ---
  const clipDeleteMatch = /^\/v1\/clips\/([^/]+)$/.exec(path);
  if (clipDeleteMatch && request.method === "DELETE") {
    const clip = await db
      .prepare("SELECT id, user_id, r2_key FROM clips WHERE id = ?")
      .bind(clipDeleteMatch[1])
      .first<{ id: string; user_id: string; r2_key: string }>();
    if (!clip) return json({ error: "clip_not_found" }, 404);
    if (clip.user_id !== me.id) return json({ error: "forbidden" }, 403);
    if (env.CLIPS) {
      try {
        await env.CLIPS.delete(clip.r2_key);
      } catch {
        /* ignore */
      }
    }
    await db.prepare("DELETE FROM clip_likes WHERE clip_id = ?").bind(clip.id).run();
    await db.prepare("DELETE FROM clips WHERE id = ?").bind(clip.id).run();
    return json({ deleted: true });
  }

  // --- GET /v1/feed ---
  if (path === "/v1/feed" && request.method === "GET") {
    const friendIds = await acceptedFriendIds(db, me.id);
    const visibleIds = [me.id, ...friendIds];
    const placeholders = visibleIds.map(() => "?").join(", ");

    const roundsRes = await db
      .prepare(
        `SELECT r.*, u.handle, u.display_name, u.handicap
         FROM live_rounds r
         JOIN users u ON u.id = r.user_id
         WHERE r.user_id IN (${placeholders})
         ORDER BY CASE WHEN r.status = 'active' THEN 0 ELSE 1 END, r.updated_at DESC
         LIMIT 25`,
      )
      .bind(...visibleIds)
      .all<{
        id: string;
        user_id: string;
        course_name: string;
        tee_name: string | null;
        hole_count: number;
        status: string;
        thru: number;
        total_strokes: number;
        total_par: number;
        to_par: number;
        scores_json: string;
        last_event_text: string | null;
        started_at: string;
        ended_at: string | null;
        updated_at: string;
        handle: string;
        display_name: string;
        handicap: number | null;
      }>();

    const clipsRes = await db
      .prepare(
        `SELECT c.*, u.handle, u.display_name, u.handicap,
                (SELECT COUNT(*) FROM clip_likes l WHERE l.clip_id = c.id) AS like_count,
                (SELECT COUNT(*) FROM clip_likes l WHERE l.clip_id = c.id AND l.user_id = ?) AS liked_by_me
         FROM clips c
         JOIN users u ON u.id = c.user_id
         WHERE c.user_id IN (${placeholders})
         ORDER BY c.created_at DESC
         LIMIT 30`,
      )
      .bind(me.id, ...visibleIds)
      .all<{
        id: string;
        user_id: string;
        round_id: string | null;
        content_type: string;
        size_bytes: number;
        caption: string;
        course_name: string | null;
        hole: number | null;
        club: string | null;
        highlight_tag: HighlightTag;
        created_at: string;
        handle: string;
        display_name: string;
        handicap: number | null;
        like_count: number;
        liked_by_me: number;
      }>();

    const liveRounds = [];
    const recentRounds = [];
    for (const r of roundsRes.results ?? []) {
      let scores: LiveHoleScore[] = [];
      try {
        scores = JSON.parse(r.scores_json) as LiveHoleScore[];
      } catch {
        scores = [];
      }
      const item = {
        id: r.id,
        user: { id: r.user_id, handle: r.handle, displayName: r.display_name, handicap: r.handicap },
        courseName: r.course_name,
        teeName: r.tee_name,
        holeCount: r.hole_count,
        status: r.status,
        thru: r.thru,
        totalStrokes: r.total_strokes,
        totalPar: r.total_par,
        toPar: r.to_par,
        scores,
        lastEventText: r.last_event_text,
        startedAt: r.started_at,
        endedAt: r.ended_at,
        updatedAt: r.updated_at,
      };
      if (r.status === "active") liveRounds.push(item);
      else recentRounds.push(item);
    }

    const clips = (clipsRes.results ?? []).map((c) => ({
      id: c.id,
      user: { id: c.user_id, handle: c.handle, displayName: c.display_name, handicap: c.handicap },
      isMine: c.user_id === me.id,
      roundId: c.round_id,
      videoPath: `/v1/clips/${c.id}/video`,
      caption: c.caption,
      courseName: c.course_name,
      hole: c.hole,
      club: c.club,
      highlightTag: c.highlight_tag,
      sizeBytes: c.size_bytes,
      likeCount: Number(c.like_count ?? 0),
      likedByMe: Number(c.liked_by_me ?? 0) > 0,
      createdAt: c.created_at,
    }));

    return json({ liveRounds, recentRounds, clips });
  }

  return json({ error: "not_found" }, 404);
}
