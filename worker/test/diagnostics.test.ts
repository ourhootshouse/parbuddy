import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { DatabaseSync } from "node:sqlite";
import { beforeEach, describe, expect, it } from "vitest";
import { handleRequest } from "../src/index";
import { parseSince, scrubCoordinates } from "../src/diagnostics";
import { resetRateLimitForTests } from "../src/rateLimit";
import type { Env } from "../src/types";

function createTestD1(): D1Database & { sqlite: DatabaseSync } {
  const sqlite = new DatabaseSync(":memory:");
  for (const file of ["0001_friends.sql", "0002_group_play.sql", "0003_diagnostics.sql"]) {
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
        return (sqlite.prepare(sql).get(...(params as any[])) as T | undefined) ?? null;
      },
      async all<T = Record<string, unknown>>() {
        return { results: sqlite.prepare(sql).all(...(params as any[])) as T[], success: true, meta: {} };
      },
      async run() {
        sqlite.prepare(sql).run(...(params as any[]));
        return { success: true, meta: {} };
      },
    };
    return stmt;
  };
  return { prepare, sqlite } as unknown as D1Database & { sqlite: DatabaseSync };
}

async function sha256Hex(value: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return Array.from(new Uint8Array(digest), (b) => b.toString(16).padStart(2, "0")).join("");
}

const ADMIN = "test-admin-token-0123456789";
let db: D1Database & { sqlite: DatabaseSync };
let env: Env;

beforeEach(() => {
  resetRateLimitForTests();
  db = createTestD1();
  env = { DB: db, DIAG_ADMIN_TOKEN: ADMIN };
});

function upload(body: unknown, headers: Record<string, string> = {}) {
  return handleRequest(
    new Request("https://parbuddy.test/v1/diagnostics", {
      method: "POST",
      headers: { "content-type": "application/json", "cf-connecting-ip": headers["cf-connecting-ip"] ?? "10.0.0.1", ...headers },
      body: typeof body === "string" ? body : JSON.stringify(body),
    }),
    env,
  );
}

function admin(query = "", token: string | null = ADMIN) {
  const headers: Record<string, string> = {};
  if (token) headers.authorization = `Bearer ${token}`;
  return handleRequest(new Request(`https://parbuddy.test/v1/admin/diagnostics${query}`, { headers }), env);
}

const sample = {
  installId: "install-abc-123",
  reason: "connection_failed",
  appVersion: "1.0",
  appBuild: "28",
  deviceModel: "iPhone17,1",
  iosVersion: "26.1",
  glassesState: "Not connected",
  sessionState: "No session",
  inputAttachStatus: "Not attached yet",
  note: "Corey test",
  events: [
    { at: "2026-12-31T14:00:00.000Z", message: "Connecting to glasses failed: domain=X code=1" },
    "Input attach failed",
  ],
};

describe("POST /v1/diagnostics", () => {
  it("stores an anonymous report and returns a short report id", async () => {
    const res = await upload(sample);
    expect(res.status).toBe(201);
    const body = (await res.json()) as { ok: boolean; reportId: string };
    expect(body.ok).toBe(true);
    expect(body.reportId).toMatch(/^[A-Z0-9]{6}$/);
    const row = db.sqlite.prepare("SELECT * FROM diagnostics_reports").get() as Record<string, unknown>;
    expect(row.install_id).toBe("install-abc-123");
    expect(row.user_id).toBeNull();
    expect(row.handle).toBeNull();
    expect(row.event_count).toBe(2);
    expect(row.input_attach_status).toBe("Not attached yet");
  });

  it("attaches the signed-in user and handle from the bearer token", async () => {
    const token = "a".repeat(40);
    const now = new Date().toISOString();
    db.sqlite
      .prepare("INSERT INTO users (id, apple_sub, handle, display_name, invite_code, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)")
      .run("u1", "sub1", "corey", "Corey", "INV1", now, now);
    db.sqlite
      .prepare("INSERT INTO sessions (token_hash, user_id, created_at, expires_at) VALUES (?, ?, ?, ?)")
      .run(await sha256Hex(token), "u1", now, new Date(Date.now() + 86_400_000).toISOString());
    const res = await upload(sample, { authorization: `Bearer ${token}` });
    expect(res.status).toBe(201);
    const row = db.sqlite.prepare("SELECT user_id, handle FROM diagnostics_reports").get() as Record<string, unknown>;
    expect(row.user_id).toBe("u1");
    expect(row.handle).toBe("corey");
  });

  it("rejects missing install ids and invalid JSON", async () => {
    expect((await upload({ ...sample, installId: "" })).status).toBe(400);
    expect((await upload("{nope")).status).toBe(400);
  });

  it("rejects bodies over 64 KB", async () => {
    const big = { ...sample, events: Array.from({ length: 300 }, () => "x".repeat(300)) };
    const res = await upload(big);
    expect(res.status).toBe(413);
  });

  it("rate limits repeated uploads from one install", async () => {
    let last = 0;
    for (let i = 0; i < 31; i++) last = (await upload(sample)).status;
    expect(last).toBe(429);
  });

  it("scrubs coordinate-looking text", async () => {
    await upload({ ...sample, note: "at lat=40.7829, lon=-73.9654", events: ["pos 40.78291, -73.96541"] });
    const row = db.sqlite.prepare("SELECT payload_json FROM diagnostics_reports").get() as { payload_json: string };
    expect(row.payload_json).not.toContain("40.7829");
    expect(row.payload_json).not.toContain("73.9654");
  });

  it("rejects GET", async () => {
    const res = await handleRequest(new Request("https://parbuddy.test/v1/diagnostics"), env);
    expect(res.status).toBe(405);
  });
});

describe("GET /v1/admin/diagnostics", () => {
  it("requires the admin token", async () => {
    expect((await admin("", null)).status).toBe(401);
    expect((await admin("", "wrong")).status).toBe(401);
    env.DIAG_ADMIN_TOKEN = undefined;
    expect((await admin()).status).toBe(503);
  });

  it("lists reports and filters by install, handle and since", async () => {
    await upload(sample);
    await upload({ ...sample, installId: "install-other-99" }, { "cf-connecting-ip": "10.0.0.2" });
    const all = (await (await admin()).json()) as { count: number; reports: any[] };
    expect(all.count).toBe(2);
    expect(all.reports[0].events.length).toBe(2);
    const one = (await (await admin("?install=install-other-99")).json()) as { count: number };
    expect(one.count).toBe(1);
    const none = (await (await admin("?handle=nobody")).json()) as { count: number };
    expect(none.count).toBe(0);
    const future = (await (await admin(`?since=${encodeURIComponent(new Date(Date.now() + 60_000).toISOString())}`)).json()) as { count: number };
    expect(future.count).toBe(0);
    const recent = (await (await admin("?since=2h")).json()) as { count: number };
    expect(recent.count).toBe(2);
    expect((await admin("?since=garbage")).status).toBe(400);
  });
});

describe("helpers", () => {
  it("parses relative since values", () => {
    const now = Date.parse("2026-12-31T12:00:00Z");
    expect(parseSince("2h", now)).toBe("2026-12-31T10:00:00.000Z");
    expect(parseSince("30m", now)).toBe("2026-12-31T11:30:00.000Z");
    expect(parseSince(null)).toBeUndefined();
  });
  it("scrubs coordinates", () => {
    expect(scrubCoordinates("latitude: 40.12345")).not.toContain("40.12345");
  });
});

describe("privacy page", () => {
  it("mentions the diagnostics sharing toggle", async () => {
    const res = await handleRequest(new Request("https://parbuddy.test/privacy"), env);
    expect(await res.text()).toContain("Share diagnostics with developer");
  });
});
