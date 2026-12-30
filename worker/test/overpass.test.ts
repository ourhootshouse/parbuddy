import { afterEach, describe, expect, it, vi } from "vitest";
import worker from "../src/index";
import { resetRateLimitForTests } from "../src/rateLimit";
import type { Env } from "../src/types";

afterEach(() => {
  resetRateLimitForTests();
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

function osm(elements: unknown[] = []) {
  return new Response(JSON.stringify({ elements }), { status: 200 });
}

const liveCourse = {
  type: "way", id: 123, center: { lat: 32.9, lon: -117.25 },
  tags: { name: "Torrey Pines Golf Course", holes: "18" },
};

async function search(q: string, env: Env = {}) {
  const res = await worker.fetch(new Request("https://parbuddy.test/v1/courses?q=" + encodeURIComponent(q)), env);
  return { res, body: await res.json() as { courses: Array<{ id: string }> } };
}

describe("live Overpass search", () => {
  it("identifies requests and sets a timeout", async () => {
    const timeout = vi.spyOn(AbortSignal, "timeout");
    const fetchMock = vi.fn(async (_url: string, _init: RequestInit) => osm([liveCourse]));
    vi.stubGlobal("fetch", fetchMock);
    const { body } = await search("Torrey headers");
    expect(body.courses.map(c => c.id)).toContain("osm:way:123");
    const init = fetchMock.mock.calls[0][1];
    const headers = new Headers(init.headers);
    expect(headers.get("user-agent")).toBe("ParBuddy/1.0 (+https://parbuddy.ourhootshouse.workers.dev)");
    expect(headers.get("accept")).toBe("application/json");
    expect(timeout).toHaveBeenCalledWith(8000);
    expect(init.signal).toBeInstanceOf(AbortSignal);
  });

  it("falls back to another mirror after a timeout", async () => {
    let attempts = 0;
    const fetchMock = vi.fn(async (_url: string, _init: RequestInit) => {
      if (attempts++ === 0) throw new DOMException("Timed out", "TimeoutError");
      return osm([liveCourse]);
    });
    vi.stubGlobal("fetch", fetchMock);
    const { body } = await search("Torrey fallback");
    expect(fetchMock).toHaveBeenCalledTimes(2);
    expect(fetchMock.mock.calls[1][0]).not.toBe(fetchMock.mock.calls[0][0]);
    expect(body.courses.map(c => c.id)).toContain("osm:way:123");
  });

  for (const mode of ["http", "network", "runtime"] as const) {
    for (const q of ["Unknown", "Overpeck"]) {
      it("does not cache " + mode + " failures for " + q, async () => {
            const put = vi.fn(async () => {});
        const kv = { get: vi.fn(async () => null), put } as unknown as KVNamespace;
        const env: Env = { COURSE_CACHE: kv };
        const failed = vi.fn(async () => {
          if (mode === "network") throw new TypeError("Network failure");
          if (mode === "runtime") return new Response(JSON.stringify({ elements: [], remark: "runtime error: Query timed out" }));
          return new Response("unavailable", { status: 503 });
        });
        vi.stubGlobal("fetch", failed);
        const query = q + " " + mode;
        const first = await search(query, env);
        expect(first.res.status).toBe(200);
        expect(first.res.headers.get("cache-control")).toBe("no-store");
        expect(put).not.toHaveBeenCalled();

        const recovered = vi.fn(async () => osm([liveCourse]));
        vi.stubGlobal("fetch", recovered);
        const second = await search(query);
        expect(second.body.courses.map(c => c.id)).toContain("osm:way:123");
        const third = await search(query);
        expect(third.body.courses.map(c => c.id)).toContain("osm:way:123");
        expect(recovered).toHaveBeenCalledTimes(1);
      });
    }
  }

  it("starts another mirror before a hanging request times out", async () => {
    let aborted = false;
    const fetchMock = vi.fn(async (_url: string, init: RequestInit) => {
      if (fetchMock.mock.calls.length === 1) {
        return await new Promise<Response>((_resolve, reject) => {
          init.signal?.addEventListener("abort", () => { aborted = true; reject(new Error("aborted")); });
        });
      }
      return osm([liveCourse]);
    });
    vi.stubGlobal("fetch", fetchMock);
    const { body } = await search("Torrey hedging");
    expect(body.courses.map(c => c.id)).toContain("osm:way:123");
    expect(fetchMock).toHaveBeenCalledTimes(2);
    expect(aborted).toBe(true);
  });

  it("caches a successful search with no matches", async () => {
    const fetchMock = vi.fn(async () => osm());
    vi.stubGlobal("fetch", fetchMock);
    await search("No matching course");
    const second = await search("No matching course");
    expect(second.body.courses).toEqual([]);
    expect(fetchMock).toHaveBeenCalledTimes(1);
  });

  it("does not cache edge failures and retries detail requests", async () => {
    const entries = new Map<string, Response>();
    vi.stubGlobal("caches", { default: {
      match: async (r: Request) => entries.get(r.url)?.clone(),
      put: async (r: Request, response: Response) => { entries.set(r.url, response.clone()); },
    } });
    vi.stubGlobal("fetch", vi.fn(async () => new Response("no", { status: 503 })));
    await search("Edge failure");
    const detail = () => worker.fetch(new Request("https://parbuddy.test/v1/courses/osm:way:123"), {});
    expect((await detail()).status).toBe(404);
    expect(entries.size).toBe(0);
    vi.stubGlobal("fetch", vi.fn(async () => osm([liveCourse])));
    await search("Edge failure");
    expect(entries.size).toBe(1);
  });
});
