import { sendApnsAlert, type ApnsFetcher } from "./apns";
import { sha256Hex } from "./appleAuth";
import { detectMoments, type GState } from "./groupGames";
import type { Env } from "./types";

export interface GroupDeps {
  apnsFetch?: ApnsFetcher;
}

const CORS_HEADERS = {
  "access-control-allow-origin": "*",
  "access-control-allow-methods": "GET, POST, PATCH, DELETE, OPTIONS",
  "access-control-allow-headers": "authorization, content-type, x-clip-meta, range",
};

function json(data: unknown, status = 200): Response {
  return new Response(JSON.stringify(data), {
    status,
    headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store", ...CORS_HEADERS },
  });
}

const nowIso = () => new Date().toISOString();

interface UserRow {
  id: string;
  display_name: string;
}

interface GroupRow {
  id: string;
  host_user_id: string;
  join_code: string;
  course_name: string;
  status: string;
  version: number;
  state_json: string;
  created_at: string;
  updated_at: string;
  finished_at: string | null;
}

interface PlayerState {
  id: string;
  userId?: string | null;
  name: string;
  teeId: string;
  handicap: number;
  team: number;
  scores: Record<string, number>;
}

interface State extends GState {
  players: PlayerState[];
}

async function authenticate(request: Request, env: Env): Promise<UserRow | null> {
  if (!env.DB) return null;
  const auth = request.headers.get("authorization") || "";
  const match = /^Bearer\s+([A-Za-z0-9_-]{16,256})$/i.exec(auth.trim());
  if (!match) return null;
  const tokenHash = await sha256Hex(match[1]);
  return (
    (await env.DB.prepare(
      `SELECT u.id, u.display_name FROM sessions s JOIN users u ON u.id = s.user_id
       WHERE s.token_hash = ? AND s.expires_at > ?`,
    )
      .bind(tokenHash, nowIso())
      .first<UserRow>()) ?? null
  );
}

async function areFriends(db: D1Database, a: string, b: string): Promise<boolean> {
  if (a === b) return true;
  const row = await db
    .prepare(
      `SELECT id FROM friendships WHERE status = 'accepted'
       AND ((requester_id = ? AND addressee_id = ?) OR (requester_id = ? AND addressee_id = ?))`,
    )
    .bind(a, b, b, a)
    .first<{ id: string }>();
  return Boolean(row);
}

async function readJson<T>(request: Request): Promise<T | null> {
  try {
    return (await request.json()) as T;
  } catch {
    return null;
  }
}

const CODE_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
function newJoinCode(): string {
  const bytes = new Uint8Array(6);
  crypto.getRandomValues(bytes);
  return Array.from(bytes, (b) => CODE_ALPHABET[b % CODE_ALPHABET.length]).join("");
}

function cleanName(raw: unknown): string {
  const s = typeof raw === "string" ? raw.trim().replace(/\s+/g, " ") : "";
  return (s || "Player").slice(0, 30);
}

function sanitizePlayers(raw: unknown, existing?: PlayerState[]): PlayerState[] | null {
  if (!Array.isArray(raw) || raw.length < 1 || raw.length > 4) return null;
  const out: PlayerState[] = [];
  for (const item of raw as Record<string, unknown>[]) {
    if (!item || typeof item.id !== "string" || !/^[a-zA-Z0-9-]{8,64}$/.test(item.id)) return null;
    const id = item.id.toLowerCase();
    const prev = existing?.find((p) => p.id === id);
    const scores: Record<string, number> = {};
    if (prev) Object.assign(scores, prev.scores);
    else if (item.scores && typeof item.scores === "object") {
      for (const [h, v] of Object.entries(item.scores as Record<string, unknown>)) {
        const hole = Number(h);
        const strokes = Math.trunc(Number(v));
        if (hole >= 1 && hole <= 18 && strokes >= 1 && strokes <= 20) scores[String(hole)] = strokes;
      }
    }
    const handicap = Number(item.handicap ?? 0);
    out.push({
      id,
      userId: typeof item.userId === "string" && item.userId.length <= 64 ? item.userId : null,
      name: cleanName(item.name),
      teeId: typeof item.teeId === "string" ? item.teeId.slice(0, 40) : "",
      handicap: Number.isFinite(handicap) ? Math.max(-10, Math.min(54, handicap)) : 0,
      team: item.team === 1 ? 1 : 0,
      scores,
    });
  }
  if (new Set(out.map((p) => p.id)).size !== out.length) return null;
  return out;
}

function sanitizeHoles(raw: unknown): GState["holes"] {
  if (!Array.isArray(raw)) return [];
  const out: GState["holes"] = [];
  for (const h of raw as Record<string, unknown>[]) {
    const number = Math.trunc(Number(h?.number));
    const par = Math.trunc(Number(h?.par));
    const si = Math.trunc(Number(h?.strokeIndex));
    if (number >= 1 && number <= 18 && par >= 3 && par <= 6) {
      out.push({ number, par, strokeIndex: si >= 1 && si <= 18 ? si : number });
    }
  }
  return out;
}

function sanitizeOrder(raw: unknown, holes: GState["holes"]): number[] {
  const valid = new Set(holes.map((h) => h.number));
  if (Array.isArray(raw)) {
    const order = raw.map((n) => Math.trunc(Number(n))).filter((n) => valid.has(n));
    if (order.length) return Array.from(new Set(order));
  }
  return holes.map((h) => h.number).sort((a, b) => a - b);
}

function sanitizeGames(raw: unknown): GState["games"] {
  if (!Array.isArray(raw)) return [];
  const kinds = new Set(["skins", "nassau", "stableford", "matchPlay"]);
  return (raw as GState["games"]).filter((g) => g && typeof g.id === "string" && kinds.has(g.kind)).slice(0, 4);
}

async function loadGroup(db: D1Database, id: string): Promise<GroupRow | null> {
  return (await db.prepare("SELECT * FROM group_rounds WHERE id = ?").bind(id).first<GroupRow>()) ?? null;
}

async function isMember(db: D1Database, groupId: string, userId: string): Promise<boolean> {
  const row = await db
    .prepare("SELECT user_id FROM group_members WHERE group_id = ? AND user_id = ?")
    .bind(groupId, userId)
    .first<{ user_id: string }>();
  return Boolean(row);
}

async function toResponse(db: D1Database, row: GroupRow): Promise<Record<string, unknown>> {
  const state = JSON.parse(row.state_json) as State;
  const events = await db
    .prepare("SELECT id, kind, hole, text, created_at FROM group_events WHERE group_id = ? ORDER BY created_at ASC LIMIT 100")
    .bind(row.id)
    .all<{ id: string; kind: string; hole: number | null; text: string; created_at: string }>();
  return {
    id: row.id,
    joinCode: row.join_code,
    hostUserId: row.host_user_id,
    courseName: row.course_name,
    status: row.status,
    version: row.version,
    holeOrder: state.holeOrder,
    holes: state.holes,
    players: state.players,
    games: state.games,
    events: (events.results ?? []).map((e) => ({ id: e.id, kind: e.kind, hole: e.hole, text: e.text, createdAt: e.created_at })),
    updatedAt: row.updated_at,
  };
}

async function notifyMembers(
  env: Env,
  row: GroupRow,
  actorId: string,
  title: string,
  body: string,
  kind: string,
  deps: GroupDeps,
): Promise<void> {
  if (!env.DB) return;
  const members = await env.DB.prepare("SELECT user_id FROM group_members WHERE group_id = ?")
    .bind(row.id)
    .all<{ user_id: string }>();
  const ids = new Set((members.results ?? []).map((m) => m.user_id));
  ids.add(row.host_user_id);
  ids.delete(actorId);
  if (!ids.size || !env.APNS_KEY || !env.APNS_KEY_ID || !env.APNS_TEAM_ID) return;
  for (const uid of ids) {
    const tokens = await env.DB.prepare("SELECT token, sandbox FROM device_tokens WHERE user_id = ?")
      .bind(uid)
      .all<{ token: string; sandbox: number }>();
    for (const t of tokens.results ?? []) {
      try {
        const res = await sendApnsAlert(
          env,
          t.token,
          t.sandbox !== 0,
          {
            aps: { alert: { title, body }, sound: "default", "thread-id": `group-${row.id}` },
            kind,
            roundId: row.id,
          },
          deps.apnsFetch,
        );
        if (!res.ok && res.invalidToken) {
          await env.DB.prepare("DELETE FROM device_tokens WHERE token = ?").bind(t.token).run();
        }
      } catch {
        /* transient APNs failure */
      }
    }
  }
}

/** Records new big moments and pushes them to the other group members. */
async function processMoments(env: Env, row: GroupRow, state: State, actorId: string, deps: GroupDeps): Promise<void> {
  const db = env.DB!;
  const moments = detectMoments(state);
  for (const m of moments) {
    const existing = await db
      .prepare("SELECT id FROM group_events WHERE group_id = ? AND event_key = ?")
      .bind(row.id, m.key)
      .first<{ id: string }>();
    if (existing) continue;
    await db
      .prepare(
        "INSERT OR IGNORE INTO group_events (id, group_id, event_key, kind, hole, text, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)",
      )
      .bind(crypto.randomUUID(), row.id, m.key, m.kind, m.hole, m.text, nowIso())
      .run();
    const title =
      m.kind === "skin_won" ? "Skin won" : m.kind === "press" ? "Press!" : "Match update";
    await notifyMembers(env, row, actorId, `${title} · ${row.course_name}`, m.text, m.kind, deps);
  }
}

export async function handleGroupRoute(
  request: Request,
  env: Env,
  ctx?: ExecutionContext,
  deps: GroupDeps = {},
): Promise<Response | null> {
  const url = new URL(request.url);
  const path = url.pathname;
  if (path !== "/v1/groups" && !path.startsWith("/v1/groups/")) return null;
  if (!env.DB) return json({ error: "social_not_configured" }, 503);
  const db = env.DB;
  const me = await authenticate(request, env);
  if (!me) return json({ error: "unauthenticated" }, 401);

  const later = (work: Promise<unknown>) => {
    if (ctx) ctx.waitUntil(work);
    return ctx ? Promise.resolve() : work;
  };

  // POST /v1/groups — host creates a shared group round.
  if (path === "/v1/groups" && request.method === "POST") {
    const body = await readJson<Record<string, unknown>>(request);
    const courseName = typeof body?.courseName === "string" ? body.courseName.trim().slice(0, 120) : "";
    if (!courseName) return json({ error: "missing_course_name" }, 400);
    const holes = sanitizeHoles(body?.holes);
    if (!holes.length) return json({ error: "missing_holes" }, 400);
    const players = sanitizePlayers(body?.players);
    if (!players || players.length < 2) return json({ error: "invalid_players" }, 400);
    // The first player is the host.
    players[0].userId = me.id;
    const state: State = {
      holeOrder: sanitizeOrder(body?.holeOrder, holes),
      holes,
      players,
      games: sanitizeGames(body?.games),
    };
    const id =
      typeof body?.id === "string" && /^[a-zA-Z0-9-]{8,64}$/.test(body.id) ? body.id.toLowerCase() : crypto.randomUUID();
    const existing = await loadGroup(db, id);
    if (existing) {
      if (existing.host_user_id !== me.id) return json({ error: "forbidden" }, 403);
      return json({ group: await toResponse(db, existing) });
    }
    let code = newJoinCode();
    for (let i = 0; i < 5; i++) {
      const clash = await db.prepare("SELECT id FROM group_rounds WHERE join_code = ?").bind(code).first();
      if (!clash) break;
      code = newJoinCode();
    }
    const now = nowIso();
    await db
      .prepare(
        `INSERT INTO group_rounds (id, host_user_id, join_code, course_name, status, version, state_json, created_at, updated_at)
         VALUES (?, ?, ?, ?, 'active', 1, ?, ?, ?)`,
      )
      .bind(id, me.id, code, courseName, JSON.stringify(state), now, now)
      .run();
    await db
      .prepare("INSERT OR IGNORE INTO group_members (group_id, user_id, player_id, joined_at) VALUES (?, ?, ?, ?)")
      .bind(id, me.id, players[0].id, now)
      .run();
    // Friends already on the roster are members right away, so they get pushes and see the group.
    for (const p of players.slice(1)) {
      if (p.userId && (await areFriends(db, me.id, p.userId))) {
        await db
          .prepare("INSERT OR IGNORE INTO group_members (group_id, user_id, player_id, joined_at) VALUES (?, ?, ?, ?)")
          .bind(id, p.userId, p.id, now)
          .run();
      }
    }
    const row = (await loadGroup(db, id))!;
    await later(
      notifyMembers(env, row, me.id, `${me.display_name} started a group round`, `${courseName} · join code ${code}`, "group_started", deps),
    );
    return json({ group: await toResponse(db, row) }, 201);
  }

  // GET /v1/groups — groups this user hosts or joined.
  if (path === "/v1/groups" && request.method === "GET") {
    const rows = await db
      .prepare(
        `SELECT g.* FROM group_rounds g
         LEFT JOIN group_members m ON m.group_id = g.id AND m.user_id = ?
         WHERE (g.host_user_id = ? OR m.user_id = ?)
           AND g.updated_at > ?
         ORDER BY g.updated_at DESC LIMIT 20`,
      )
      .bind(me.id, me.id, me.id, new Date(Date.now() - 3 * 24 * 60 * 60 * 1000).toISOString())
      .all<GroupRow>();
    const groups = [];
    for (const row of rows.results ?? []) groups.push(await toResponse(db, row));
    return json({ groups });
  }

  // POST /v1/groups/join
  if (path === "/v1/groups/join" && request.method === "POST") {
    const body = await readJson<{ code?: string }>(request);
    const code = (body?.code || "").trim().toUpperCase();
    if (!/^[A-Z0-9]{4,10}$/.test(code)) return json({ error: "invalid_code" }, 400);
    const row = await db.prepare("SELECT * FROM group_rounds WHERE join_code = ?").bind(code).first<GroupRow>();
    if (!row) return json({ error: "group_not_found" }, 404);
    if (row.host_user_id !== me.id && !(await isMember(db, row.id, me.id))) {
      if (!(await areFriends(db, row.host_user_id, me.id))) return json({ error: "not_friends" }, 403);
      const state = JSON.parse(row.state_json) as State;
      let slot = state.players.find((p) => p.userId === me.id);
      if (!slot) {
        slot = state.players.find((p, i) => i > 0 && !p.userId);
        if (!slot) return json({ error: "not_in_group" }, 403);
        slot.userId = me.id;
        slot.name = me.display_name.slice(0, 30);
      }
      await db
        .prepare("INSERT OR IGNORE INTO group_members (group_id, user_id, player_id, joined_at) VALUES (?, ?, ?, ?)")
        .bind(row.id, me.id, slot.id, nowIso())
        .run();
      await db
        .prepare("UPDATE group_rounds SET state_json = ?, version = version + 1, updated_at = ? WHERE id = ?")
        .bind(JSON.stringify(state), nowIso(), row.id)
        .run();
    }
    const fresh = (await loadGroup(db, row.id))!;
    return json({ group: await toResponse(db, fresh) });
  }

  const m = /^\/v1\/groups\/([a-zA-Z0-9-]{8,64})(?:\/(score|finish))?$/.exec(path);
  if (!m) return json({ error: "not_found" }, 404);
  const groupId = m[1].toLowerCase();
  const action = m[2];
  const row = await loadGroup(db, groupId);
  if (!row) return json({ error: "group_not_found" }, 404);
  const host = row.host_user_id === me.id;
  if (!host && !(await isMember(db, row.id, me.id))) return json({ error: "forbidden" }, 403);

  if (!action && request.method === "GET") {
    return json({ group: await toResponse(db, row) });
  }

  // PATCH — host updates players (names, tees, handicaps, teams) and games.
  if (!action && request.method === "PATCH") {
    if (!host) return json({ error: "forbidden" }, 403);
    const body = await readJson<Record<string, unknown>>(request);
    const state = JSON.parse(row.state_json) as State;
    if (body?.players !== undefined) {
      const players = sanitizePlayers(body.players, state.players);
      if (!players) return json({ error: "invalid_players" }, 400);
      players[0].userId = me.id;
      // Keep membership links for players who joined.
      for (const p of players) {
        const prev = state.players.find((x) => x.id === p.id);
        if (prev?.userId && !p.userId) p.userId = prev.userId;
      }
      state.players = players;
    }
    if (body?.games !== undefined) state.games = sanitizeGames(body.games);
    await db
      .prepare("UPDATE group_rounds SET state_json = ?, version = version + 1, updated_at = ? WHERE id = ?")
      .bind(JSON.stringify(state), nowIso(), row.id)
      .run();
    const fresh = (await loadGroup(db, row.id))!;
    await later(processMoments(env, fresh, state, me.id, deps));
    return json({ group: await toResponse(db, fresh) });
  }

  if (action === "score" && request.method === "POST") {
    const body = await readJson<{ playerId?: string; hole?: number; strokes?: number | null }>(request);
    const playerId = (body?.playerId || "").toLowerCase();
    const hole = Math.trunc(Number(body?.hole));
    const state = JSON.parse(row.state_json) as State;
    const player = state.players.find((p) => p.id === playerId);
    if (!player) return json({ error: "player_not_found" }, 404);
    if (!host && player.userId !== me.id) return json({ error: "forbidden" }, 403);
    if (hole < 1 || hole > 18 || !state.holes.some((h) => h.number === hole)) return json({ error: "invalid_hole" }, 400);
    if (body?.strokes === null || body?.strokes === undefined) {
      delete player.scores[String(hole)];
    } else {
      const strokes = Math.trunc(Number(body.strokes));
      if (!(strokes >= 1 && strokes <= 20)) return json({ error: "invalid_strokes" }, 400);
      player.scores[String(hole)] = strokes;
    }
    await db
      .prepare("UPDATE group_rounds SET state_json = ?, version = version + 1, updated_at = ? WHERE id = ?")
      .bind(JSON.stringify(state), nowIso(), row.id)
      .run();
    const fresh = (await loadGroup(db, row.id))!;
    await later(processMoments(env, fresh, state, me.id, deps));
    return json({ group: await toResponse(db, fresh) });
  }

  if (action === "finish" && request.method === "POST") {
    if (!host) return json({ error: "forbidden" }, 403);
    const now = nowIso();
    await db
      .prepare("UPDATE group_rounds SET status = 'finished', finished_at = ?, updated_at = ?, version = version + 1 WHERE id = ?")
      .bind(now, now, row.id)
      .run();
    const fresh = (await loadGroup(db, row.id))!;
    await later(notifyMembers(env, fresh, me.id, "Group round finished", `${row.course_name} · open ParBuddy for the settlement`, "group_finished", deps));
    return json({ group: await toResponse(db, fresh) });
  }

  return json({ error: "method_not_allowed" }, 405);
}
