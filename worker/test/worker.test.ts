import { afterEach, describe, expect, it, vi } from "vitest";
import worker from "../src/index";
import { resetRateLimitForTests } from "../src/rateLimit";
import { looksLikeGpsBreadcrumb, sanitizeCourseId, sanitizeQuery } from "../src/validate";
import type { Env } from "../src/types";

const env: Env = {};

function req(path: string, init?: RequestInit): Request {
  return new Request(`https://parbuddy.test${path}`, init);
}

afterEach(() => {
  resetRateLimitForTests();
  vi.unstubAllGlobals();
});

describe("validation", () => {
  it("accepts golf course search text and rejects junk", () => {
    expect(sanitizeQuery("Pebble Beach")).toBe("Pebble Beach");
    expect(sanitizeQuery("")).toBeNull();
    expect(sanitizeQuery("<script>")).toBeNull();
  });

  it("accepts demo and osm ids", () => {
    expect(sanitizeCourseId("demo-pebble-beach")).toBe("demo-pebble-beach");
    expect(sanitizeCourseId("osm:relation:123")).toBe("osm:relation:123");
    expect(sanitizeCourseId("../etc/passwd")).toBeNull();
  });

  it("detects GPS breadcrumb payloads", () => {
    expect(looksLikeGpsBreadcrumb({ lat: 1, lon: 2 })).toBe(true);
    expect(looksLikeGpsBreadcrumb({ q: "pebble" })).toBe(false);
  });
});

describe("worker routes", () => {
  it("serves privacy, terms, and data deletion pages", async () => {
    for (const path of ["/privacy", "/terms", "/data-deletion"]) {
      const res = await worker.fetch(req(path), env);
      expect(res.status).toBe(200);
      expect(res.headers.get("content-type")).toContain("text/html");
      const text = await res.text();
      expect(text.toLowerCase()).toContain("parbuddy");
    }
  });

  it("serves the Apple App Site Association file as JSON without redirect", async () => {
    for (const path of ["/.well-known/apple-app-site-association", "/apple-app-site-association"]) {
      const res = await worker.fetch(req(path), env);
      expect(res.status).toBe(200);
      expect(res.headers.get("content-type")).toBe("application/json");
      const body = (await res.json()) as { applinks: { details: { appIDs: string[]; components: Record<string, string>[] }[] } };
      expect(body.applinks.details[0].appIDs).toContain("35D764JJVH.com.ourhootshouse.parbuddy");
      expect(body.applinks.details[0].components.some((c) => c["/"] === "/mwdat/*")).toBe(true);
    }
  });

  it("serves the Meta callback fallback page", async () => {
    const res = await worker.fetch(req("/mwdat/callback?metaWearablesAction=register"), env);
    expect(res.status).toBe(200);
    expect(res.headers.get("content-type")).toContain("text/html");
    expect((await res.text()).toLowerCase()).toContain("open parbuddy");
  });

  it("lists demo courses with no API key", async () => {
    vi.stubGlobal("fetch", vi.fn(async () => new Response("nope", { status: 503 })));
    const res = await worker.fetch(req("/v1/courses?q=Pebble"), env);
    expect(res.status).toBe(200);
    const body = (await res.json()) as { courses: Array<{ id: string; name: string }> };
    expect(body.courses.some((c) => c.id === "demo-pebble-beach")).toBe(true);
  });

  it("lists bundled Overpeck, Mosholu, and Van Cortlandt courses", async () => {
    vi.stubGlobal("fetch", vi.fn(async () => new Response("nope", { status: 503 })));
    for (const [query, id] of [
      ["Overpeck", "demo-overpeck"],
      ["Mosholu", "demo-mosholu"],
      ["Van Cortlandt", "demo-van-cortlandt"],
    ] as const) {
      const res = await worker.fetch(req(`/v1/courses?q=${encodeURIComponent(query)}`), env);
      expect(res.status).toBe(200);
      const body = (await res.json()) as { courses: Array<{ id: string }> };
      expect(body.courses.some((c) => c.id === id)).toBe(true);
    }
  });

  it("returns hole par and front/center/back greens for a demo course", async () => {
    const res = await worker.fetch(req("/v1/courses/demo-bethpage-black"), env);
    expect(res.status).toBe(200);
    const body = (await res.json()) as {
      course: { holes: Array<{ par: number; green: { front: unknown; center: unknown; back: unknown } }> };
    };
    expect(body.course.holes).toHaveLength(18);
    expect(body.course.holes[0].par).toBeGreaterThan(2);
    expect(body.course.holes[0].green.front).toBeTruthy();
    expect(body.course.holes[0].green.center).toBeTruthy();
    expect(body.course.holes[0].green.back).toBeTruthy();
  });

  it("rejects invalid query and course ids", async () => {
    expect((await worker.fetch(req("/v1/courses?q=%3Cscript%3E"), env)).status).toBe(400);
    expect((await worker.fetch(req("/v1/courses/bad$id"), env)).status).toBe(400);
  });

  it("never accepts GPS breadcrumb uploads", async () => {
    const res = await worker.fetch(
      req("/v1/gps", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ lat: 36.57, lon: -121.95 }),
      }),
      env,
    );
    expect(res.status).toBe(405);
    const body = (await res.json()) as { error: string };
    expect(body.error).toBe("gps_breadcrumbs_rejected");
  });

  it("rate limits burst traffic", async () => {
    vi.stubGlobal("fetch", vi.fn(async () => new Response("nope", { status: 503 })));
    let last = 200;
    for (let i = 0; i < 65; i++) {
      const res = await worker.fetch(req("/v1/courses?q=Dyker", { headers: { "cf-connecting-ip": "203.0.113.9" } }), env);
      last = res.status;
    }
    expect(last).toBe(429);
  });
});
