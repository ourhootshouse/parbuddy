import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { DatabaseSync } from "node:sqlite";
import { describe, expect, it } from "vitest";
import { handleRequest } from "../src/index";
import { detectMoments, strokesReceived, type GState } from "../src/groupGames";
import type { SocialDeps } from "../src/social";
import type { Env } from "../src/types";

function createTestD1(): D1Database {
  const sqlite = new DatabaseSync(":memory:");
  for (const file of ["0001_friends.sql", "0002_group_play.sql"]) {
    sqlite.exec(readFileSync(resolve(__dirname, "../migrations", file), "utf8"));
  }
  const prepare = (sql: string) => {
    let params: unknown[] = [];
    const stmt = {
      bind(...values: unknown[]) {
        params = values;
        return stmt;
      },
      async first<T = Record<string, unknown>>(): Promise<T | null> {
        const row = sqlite.prepare(sql).get(...(params as any[]));
        return (row as T | undefined) ?? null;
      },
      async all<T = Record<string, unknown>>() {
        const rows = sqlite.prepare(sql).all(...(params as any[])) as T[];
        return { results: rows, success: true, meta: {} };
      },
      async run() {
        sqlite.prepare(sql).run(...(params as any[]));
        return { success: true, meta: {} };
      },
    };
    return stmt;
  };
  return { prepare } as unknown as D1Database;
}

async function generateTestP256Pem(): Promise<string> {
  const pair = (await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"])) as CryptoKeyPair;
  const pkcs8 = await crypto.subtle.exportKey("pkcs8", pair.privateKey);
  const b64 = Buffer.from(new Uint8Array(pkcs8 as ArrayBuffer)).toString("base64");
  const lines = b64.match(/.{1,64}/g)?.join("\n") ?? b64;
  return `-----BEGIN PRIVATE KEY-----\n${lines}\n-----END PRIVATE KEY-----`;
}

const holes = Array.from({ length: 18 }, (_, i) => ({ number: i + 1, par: 4, strokeIndex: i + 1 }));
const order = Array.from({ length: 18 }, (_, i) => i + 1);

describe("group game moment detection", () => {
  it("allocates handicap strokes by stroke index", () => {
    expect(strokesReceived(7, 7, 18)).toBe(1);
    expect(strokesReceived(7, 8, 18)).toBe(0);
    expect(strokesReceived(20, 2, 18)).toBe(2);
    expect(strokesReceived(20, 3, 18)).toBe(1);
    expect(strokesReceived(-2, 18, 18)).toBe(-1);
    expect(strokesReceived(-2, 16, 18)).toBe(0);
  });

  it("detects skins with carryovers", () => {
    const state: GState = {
      holeOrder: order,
      holes,
      players: [
        { id: "a", name: "Josh", handicap: 0, scores: { "1": 4, "2": 5, "3": 3 } },
        { id: "b", name: "Corey", handicap: 0, scores: { "1": 4, "2": 5, "3": 4 } },
      ],
      games: [{ id: "g1", kind: "skins", skinsCarryovers: true }],
    };
    const m = detectMoments(state);
    expect(m).toHaveLength(1);
    expect(m[0].kind).toBe("skin_won");
    expect(m[0].text).toBe("Josh won 3 skins on hole 3");
  });

  it("detects match close-outs, nassau presses and segment results", () => {
    const scoresA: Record<string, number> = {};
    const scoresB: Record<string, number> = {};
    for (let h = 1; h <= 10; h++) {
      scoresA[String(h)] = 3;
      scoresB[String(h)] = 4;
    }
    const base: GState = {
      holeOrder: order,
      holes,
      players: [
        { id: "a", name: "Josh", handicap: 0, scores: scoresA },
        { id: "b", name: "Corey", handicap: 0, scores: scoresB },
      ],
      games: [
        { id: "m", kind: "matchPlay", useNet: true },
        { id: "n", kind: "nassau", useNet: true, nassauAutoPress: true },
      ],
    };
    const m = detectMoments(base);
    const match = m.find((x) => x.key === "m:closed");
    // Josh wins 1-10: 10 up with 8 to play -> closed on hole 10, 10 & 8.
    expect(match?.text).toBe("Match: Josh wins 10 & 8");
    const presses = m.filter((x) => x.kind === "press");
    // 2 down after hole 2 -> press from 3, etc.
    expect(presses.length).toBeGreaterThan(0);
    expect(presses[0].text).toContain("Corey pressed");
    expect(m.some((x) => x.text.startsWith("Front: Josh wins"))).toBe(true);
  });

  it("records manual presses", () => {
    const state: GState = {
      holeOrder: order,
      holes,
      players: [
        { id: "a", name: "Josh", handicap: 0, scores: {} },
        { id: "b", name: "Corey", handicap: 0, scores: {} },
      ],
      games: [{ id: "n", kind: "nassau", nassauPresses: [{ segment: "back", startHole: 12 }] }],
    };
    const m = detectMoments(state);
    expect(m).toHaveLength(1);
    expect(m[0].text).toBe("Back: press from hole 12");
  });
});

describe("group play API", () => {
  const mockVerifyApple: NonNullable<SocialDeps["verifyApple"]> = async (token) => {
    if (!token.startsWith("mock:")) throw new Error("bad_mock_token");
    return { sub: token.slice("mock:".length) };
  };

  it("creates, joins, syncs scores, enforces permissions, and pushes big moments", async () => {
    const db = createTestD1();
    const pushes: any[] = [];
    const deps: SocialDeps = {
      verifyApple: mockVerifyApple,
      apnsFetch: async (_url, init) => {
        pushes.push(JSON.parse(String(init.body)));
        return new Response(null, { status: 200 });
      },
    };
    const env: Env = {
      DB: db,
      APNS_KEY: await generateTestP256Pem(),
      APNS_KEY_ID: "TESTKEY123",
      APNS_TEAM_ID: "35D764JJVH",
      APNS_BUNDLE_ID: "com.ourhootshouse.parbuddy",
    };
    const call = (path: string, init: RequestInit = {}, token?: string) => {
      const headers = new Headers(init.headers);
      headers.set("content-type", "application/json");
      if (token) headers.set("authorization", `Bearer ${token}`);
      return handleRequest(new Request(`https://parbuddy.ourhootshouse.workers.dev${path}`, { ...init, headers }), env, undefined, deps);
    };
    const signIn = async (sub: string, name: string) =>
      (await (
        await call("/v1/auth/apple", { method: "POST", body: JSON.stringify({ identityToken: `mock:${sub}`, displayName: name, handle: sub }) })
      ).json()) as any;

    const josh = await signIn("josh", "Josh");
    const corey = await signIn("corey", "Corey");
    const stranger = await signIn("stranger", "Stranger");

    // unauthenticated
    expect((await call("/v1/groups")).status).toBe(401);

    // friends
    const req = (await (await call("/v1/friends/request", { method: "POST", body: JSON.stringify({ handle: "corey" }) }, josh.token)).json()) as any;
    await call(`/v1/friends/${req.friendshipId}/accept`, { method: "POST" }, corey.token);
    for (const [u, t] of [["josh", josh.token], ["corey", corey.token]] as const) {
      await call("/v1/devices", { method: "POST", body: JSON.stringify({ token: (u === "josh" ? "a" : "b").repeat(64), sandbox: false }) }, t);
    }

    const hostPlayer = "11111111-1111-1111-1111-111111111111";
    const coreyPlayer = "22222222-2222-2222-2222-222222222222";
    const created = await call(
      "/v1/groups",
      {
        method: "POST",
        body: JSON.stringify({
          courseName: "Pebble",
          holeOrder: order,
          holes,
          players: [
            { id: hostPlayer, name: "Josh", teeId: "white", handicap: 0, team: 0, scores: {} },
            { id: coreyPlayer, userId: corey.user.id, name: "Corey", teeId: "blue", handicap: 8, team: 1, scores: {} },
          ],
          games: [{ id: "33333333-3333-3333-3333-333333333333", kind: "skins", useNet: false, skinsCarryovers: true }],
        }),
      },
      josh.token,
    );
    expect(created.status).toBe(201);
    const group = ((await created.json()) as any).group;
    expect(group.joinCode).toMatch(/^[A-Z0-9]{6}$/);
    expect(group.players[0].userId).toBe(josh.user.id);

    // stranger who is not friends cannot join
    const denied = await call("/v1/groups/join", { method: "POST", body: JSON.stringify({ code: group.joinCode }) }, stranger.token);
    expect(denied.status).toBe(403);

    const joined = await call("/v1/groups/join", { method: "POST", body: JSON.stringify({ code: group.joinCode.toLowerCase() }) }, corey.token);
    expect(joined.status).toBe(200);

    // Corey sees the group in his list
    const mine = (await (await call("/v1/groups", {}, corey.token)).json()) as any;
    expect(mine.groups.map((g: any) => g.id)).toContain(group.id);

    // Corey cannot edit Josh's score
    const forbidden = await call(`/v1/groups/${group.id}/score`, { method: "POST", body: JSON.stringify({ playerId: hostPlayer, hole: 1, strokes: 4 }) }, corey.token);
    expect(forbidden.status).toBe(403);

    // Corey enters his own score; host enters theirs
    expect((await call(`/v1/groups/${group.id}/score`, { method: "POST", body: JSON.stringify({ playerId: coreyPlayer, hole: 1, strokes: 5 }) }, corey.token)).status).toBe(200);
    const afterHost = await call(`/v1/groups/${group.id}/score`, { method: "POST", body: JSON.stringify({ playerId: hostPlayer, hole: 1, strokes: 4 }) }, josh.token);
    const synced = ((await afterHost.json()) as any).group;
    expect(synced.players.find((p: any) => p.id === coreyPlayer).scores["1"]).toBe(5);
    expect(synced.version).toBeGreaterThan(group.version);
    expect(synced.events.some((e: any) => e.kind === "skin_won" && e.text === "Josh won the skin on hole 1")).toBe(true);

    const skinPushes = pushes.filter((p) => p.kind === "skin_won");
    expect(skinPushes).toHaveLength(1); // Corey only, not the actor

    // Re-posting the same score does not push twice
    await call(`/v1/groups/${group.id}/score`, { method: "POST", body: JSON.stringify({ playerId: hostPlayer, hole: 1, strokes: 4 }) }, josh.token);
    expect(pushes.filter((p) => p.kind === "skin_won")).toHaveLength(1);

    // invalid strokes
    expect((await call(`/v1/groups/${group.id}/score`, { method: "POST", body: JSON.stringify({ playerId: hostPlayer, hole: 2, strokes: 0 }) }, josh.token)).status).toBe(400);

    // only host finishes
    expect((await call(`/v1/groups/${group.id}/finish`, { method: "POST" }, corey.token)).status).toBe(403);
    const finished = (await (await call(`/v1/groups/${group.id}/finish`, { method: "POST" }, josh.token)).json()) as any;
    expect(finished.group.status).toBe("finished");

    // existing friends endpoints still work
    expect((await call("/v1/friends", {}, josh.token)).status).toBe(200);
  });
});
