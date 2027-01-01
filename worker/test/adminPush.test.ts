import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { generateKeyPairSync } from "node:crypto";
import { DatabaseSync } from "node:sqlite";
import { beforeEach, describe, expect, it } from "vitest";
import { handleRequest } from "../src/index";
import { resetRateLimitForTests } from "../src/rateLimit";
import type { Env } from "../src/types";

const ADMIN = "test-admin-token-0123456789";
const pem = generateKeyPairSync("ec", { namedCurve: "P-256" }).privateKey.export({ type: "pkcs8", format: "pem" }).toString();
let sqlite: DatabaseSync;
let env: Env;

beforeEach(() => {
  resetRateLimitForTests();
  sqlite = new DatabaseSync(":memory:");
  sqlite.exec("PRAGMA foreign_keys=ON");
  for (const file of ["0001_friends.sql", "0002_group_play.sql", "0003_diagnostics.sql"]) {
    sqlite.exec(readFileSync(resolve(__dirname, "../migrations", file), "utf8"));
  }
  const prepare = (sql: string) => {
    let params: any[] = [];
    const stmt = {
      bind(...values: unknown[]) { params = values; return stmt; },
      async first() { return sqlite.prepare(sql).get(...params) ?? null; },
      async all() { return { results: sqlite.prepare(sql).all(...params), success: true, meta: {} }; },
      async run() { sqlite.prepare(sql).run(...params); return { success: true, meta: {} }; },
    };
    return stmt;
  };
  env = { DB: { prepare } as unknown as D1Database, DIAG_ADMIN_TOKEN: ADMIN, APNS_KEY: pem, APNS_KEY_ID: "TESTKEY123", APNS_TEAM_ID: "35D764JJVH", APNS_BUNDLE_ID: "com.ourhootshouse.parbuddy" };
  const now = new Date().toISOString();
  for (const [id, handle] of [["u1", "corey_roma"], ["u2", "other"], ["u3", "notoken"]]) {
    sqlite.prepare("INSERT INTO users (id, apple_sub, handle, display_name, invite_code, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)").run(id, "sub" + id, handle, handle, "inv" + id, now, now);
  }
  sqlite.prepare("INSERT INTO device_tokens (token,user_id,sandbox,updated_at) VALUES (?,?,?,?)").run("a".repeat(64), "u1", 0, now);
  sqlite.prepare("INSERT INTO device_tokens (token,user_id,sandbox,updated_at) VALUES (?,?,?,?)").run("b".repeat(64), "u2", 0, now);
  sqlite.prepare("INSERT INTO diagnostics_reports (id,install_id,user_id,handle,received_at,payload_json) VALUES (?,?,?,?,?,?)").run("ABC123", "install-corey", "u1", "corey_roma", now, "{}");
});

function send(overrides: Record<string, unknown> = {}, token: string | null = ADMIN, calls: { url: string; init: RequestInit }[] = []) {
  const headers: Record<string, string> = { "content-type": "application/json" };
  if (token) headers.authorization = "Bearer " + token;
  return handleRequest(new Request("https://parbuddy.test/v1/admin/push", {
    method: "POST",
    headers,
    body: JSON.stringify({ handle: "corey_roma", installId: "install-corey", title: "ParBuddy update ready", body: "Update", environment: "production", requestId: "request-0001", ...overrides }),
  }), env, undefined, {
    apnsFetch: async (url, init) => {
      calls.push({ url, init });
      return new Response(null, { status: 200, headers: { "apns-id": "test-apns-id" } });
    },
  });
}

describe("POST /v1/admin/push", () => {
  it("requires the admin token", async () => {
    const calls: any[] = [];
    expect((await send({}, null, calls)).status).toBe(401);
    expect((await send({}, "wrong", calls)).status).toBe(401);
    env.DIAG_ADMIN_TOKEN = undefined;
    expect((await send({}, ADMIN, calls)).status).toBe(503);
    expect(calls).toHaveLength(0);
  });

  it("sends once to the requested user through production APNs", async () => {
    const calls: any[] = [];
    const res = await send({}, ADMIN, calls);
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({ sent: true, handle: "corey_roma", apnsStatus: 200, apnsId: "test-apns-id" });
    expect(calls).toHaveLength(1);
    expect(calls[0].url).toBe("https://api.push.apple.com/3/device/" + "a".repeat(64));
    expect((calls[0].init.headers as Record<string, string>)["apns-topic"]).toBe("com.ourhootshouse.parbuddy");
    expect((await send({}, ADMIN, calls)).status).toBe(409);
    expect(calls).toHaveLength(1);
    expect(await sqlite.prepare("PRAGMA foreign_key_check").all()).toEqual([]);
    sqlite.prepare("DELETE FROM users WHERE id='u1'").run();
  });

  it("does not send when the user has no token or the install does not match", async () => {
    const calls: any[] = [];
    expect((await send({ handle: "notoken", installId: undefined }, ADMIN, calls)).status).toBe(404);
    expect((await send({ handle: "other" }, ADMIN, calls)).status).toBe(409);
    expect((await send({ handle: "" }, ADMIN, calls)).status).toBe(400);
    expect(calls).toHaveLength(0);
  });
});
