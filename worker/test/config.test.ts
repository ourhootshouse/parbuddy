import { DatabaseSync } from "node:sqlite";
import { beforeEach, describe, expect, it } from "vitest";
import { handleRequest } from "../src/index";
import { resetRateLimitForTests } from "../src/rateLimit";
import type { Env } from "../src/types";

let env: Env;
const ADMIN = "test-admin-token-0123456789";

beforeEach(() => {
  resetRateLimitForTests();
  const sqlite = new DatabaseSync(":memory:");
  const prepare = (sql: string) => {
    let params: any[] = [];
    const stmt = {
      bind(...values: unknown[]) { params = values; return stmt; },
      async first() { return sqlite.prepare(sql).get(...params) ?? null; },
      async run() { sqlite.prepare(sql).run(...params); return { success: true, meta: {} }; },
    };
    return stmt;
  };
  env = { DB: { prepare } as unknown as D1Database, DIAG_ADMIN_TOKEN: ADMIN };
});

const get = () => handleRequest(new Request("https://parbuddy.test/v1/config"), env);
const set = (body: unknown, token: string | null = ADMIN) => handleRequest(new Request("https://parbuddy.test/v1/admin/config", {
  method: "POST",
  headers: { "content-type": "application/json", ...(token ? { authorization: "Bearer " + token } : {}) },
  body: JSON.stringify(body),
}), env);

describe("app version config", () => {
  it("does not require an update before a minimum is set", async () => {
    const res = await get();
    expect(res.status).toBe(200);
    expect(res.headers.get("cache-control")).toBe("no-store");
    expect(await res.json()).toMatchObject({ min_build: 0, testflight_url: "https://testflight.apple.com", testflight_app_url: "itms-beta://", glasses_health: { max_device_drops_per_10_min: 0 } });
  });

  it("lets only the admin change the minimum build", async () => {
    expect((await set({ min_build: 35 }, null)).status).toBe(401);
    expect((await set({ min_build: 35 }, "wrong")).status).toBe(401);
    expect((await set({ min_build: 35 })).status).toBe(200);
    expect(await (await get()).json()).toMatchObject({ min_build: 35 });
  });

  it("rejects invalid values", async () => {
    expect((await set({ min_build: -1 })).status).toBe(400);
    expect((await set({ min_build: "35" })).status).toBe(400);
    expect((await set({ min_build: 35.5 })).status).toBe(400);
    expect((await set({ min_build: 35, testflight_url: "https://example.com" })).status).toBe(400);
  });

  it("returns an error when configuration cannot be read", async () => {
    env.DB = undefined;
    expect((await get()).status).toBe(503);
  });
});
