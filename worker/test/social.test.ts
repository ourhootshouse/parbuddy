import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { DatabaseSync } from "node:sqlite";
import { describe, expect, it } from "vitest";
import { signApnsJwt } from "../src/apns";
import { handleRequest } from "../src/index";
import type { SocialDeps } from "../src/social";
import type { Env } from "../src/types";

function createTestD1(): D1Database {
  const sqlite = new DatabaseSync(":memory:");
  const migration = readFileSync(resolve(__dirname, "../migrations/0001_friends.sql"), "utf8");
  sqlite.exec(migration);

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

function createTestR2(): R2Bucket & { store: Map<string, { bytes: Uint8Array; contentType: string }> } {
  const store = new Map<string, { bytes: Uint8Array; contentType: string }>();
  return {
    store,
    async put(key: string, value: ReadableStream | ArrayBuffer | Uint8Array | string, options?: R2PutOptions) {
      let bytes: Uint8Array;
      if (value instanceof Uint8Array) {
        bytes = value;
      } else if (value instanceof ArrayBuffer) {
        bytes = new Uint8Array(value);
      } else if (typeof value === "string") {
        bytes = new TextEncoder().encode(value);
      } else {
        const buf = await new Response(value).arrayBuffer();
        bytes = new Uint8Array(buf);
      }
      const contentType =
        (options?.httpMetadata && "contentType" in options.httpMetadata && options.httpMetadata.contentType) ||
        "application/octet-stream";
      store.set(key, { bytes, contentType });
      return { key, size: bytes.byteLength } as unknown as R2Object;
    },
    async get(key: string, options?: R2GetOptions) {
      const entry = store.get(key);
      if (!entry) return null;
      const headers = options?.range instanceof Headers ? options.range : null;
      const rangeHeader = headers?.get("range");
      if (rangeHeader) {
        const m = /^bytes=(\d+)-(\d*)$/.exec(rangeHeader);
        if (m) {
          const start = Number(m[1]);
          const end = m[2] ? Math.min(Number(m[2]), entry.bytes.byteLength - 1) : entry.bytes.byteLength - 1;
          const slice = entry.bytes.slice(start, end + 1);
          return {
            body: new ReadableStream({
              start(controller) {
                controller.enqueue(slice);
                controller.close();
              },
            }),
            size: entry.bytes.byteLength,
            httpMetadata: { contentType: entry.contentType },
            range: { offset: start, length: slice.byteLength },
          } as unknown as R2ObjectBody;
        }
      }
      return {
        body: new ReadableStream({
          start(controller) {
            controller.enqueue(entry.bytes);
            controller.close();
          },
        }),
        size: entry.bytes.byteLength,
        httpMetadata: { contentType: entry.contentType },
      } as unknown as R2ObjectBody;
    },
    async delete(key: string) {
      store.delete(key);
    },
  } as unknown as R2Bucket & { store: Map<string, { bytes: Uint8Array; contentType: string }> };
}

async function generateTestP256Pem(): Promise<string> {
  const pair = (await crypto.subtle.generateKey(
    { name: "ECDSA", namedCurve: "P-256" },
    true,
    ["sign", "verify"],
  )) as CryptoKeyPair;
  const pkcs8 = await crypto.subtle.exportKey("pkcs8", pair.privateKey);
  const b64 = Buffer.from(new Uint8Array(pkcs8 as ArrayBuffer)).toString("base64");
  const lines = b64.match(/.{1,64}/g)?.join("\n") ?? b64;
  return `-----BEGIN PRIVATE KEY-----\n${lines}\n-----END PRIVATE KEY-----`;
}

describe("ParBuddy social, live rounds, push & clips API", () => {
  const mockVerifyApple: NonNullable<SocialDeps["verifyApple"]> = async (token) => {
    if (!token.startsWith("mock:")) throw new Error("bad_mock_token");
    return { sub: token.slice("mock:".length), email: `${token.slice(5)}@example.com` };
  };

  it("advertises /invite/* in AASA and serves invite landing page", async () => {
    const db = createTestD1();
    const env: Env = { DB: db };
    const aasaRes = await handleRequest(
      new Request("https://parbuddy.ourhootshouse.workers.dev/.well-known/apple-app-site-association"),
      env,
    );
    expect(aasaRes.status).toBe(200);
    const aasa = (await aasaRes.json()) as any;
    const paths = aasa.applinks.details[0].components.map((c: any) => c["/"]);
    expect(paths).toContain("/mwdat/*");
    expect(paths).toContain("/invite/*");

    const authRes = await handleRequest(
      new Request("https://parbuddy.ourhootshouse.workers.dev/v1/auth/apple", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ identityToken: "mock:joshua", displayName: "Joshua", handle: "joshua" }),
      }),
      env,
      undefined,
      { verifyApple: mockVerifyApple },
    );
    const { user } = (await authRes.json()) as any;
    const inviteRes = await handleRequest(
      new Request(`https://parbuddy.ourhootshouse.workers.dev/invite/${user.inviteCode}`),
      env,
    );
    expect(inviteRes.status).toBe(200);
    const html = await inviteRes.text();
    expect(html).toContain("@joshua");
    expect(html).toContain(`parbuddy://invite/${user.inviteCode}`);
  });

  it("supports end-to-end auth, friends, live rounds, APNs push, clips with Range, and account deletion", async () => {
    const db = createTestD1();
    const r2 = createTestR2();
    const apnsKeyPem = await generateTestP256Pem();
    const sentPushes: Array<{ url: string; payload: any; auth: string }> = [];

    const deps: SocialDeps = {
      verifyApple: mockVerifyApple,
      apnsFetch: async (url, init) => {
        const headers = init.headers as Record<string, string>;
        sentPushes.push({
          url,
          auth: headers.authorization,
          payload: JSON.parse(String(init.body)),
        });
        return new Response(null, { status: 200 });
      },
    };

    const env: Env = {
      DB: db,
      CLIPS: r2,
      APNS_KEY: apnsKeyPem,
      APNS_KEY_ID: "TESTKEY123",
      APNS_TEAM_ID: "35D764JJVH",
      APNS_BUNDLE_ID: "com.ourhootshouse.parbuddy",
    };

    const call = (path: string, init: RequestInit = {}, token?: string) => {
      const headers = new Headers(init.headers);
      if (token) headers.set("authorization", `Bearer ${token}`);
      return handleRequest(new Request(`https://parbuddy.ourhootshouse.workers.dev${path}`, { ...init, headers }), env, undefined, deps);
    };

    // 1. Sign in Joshua & Corey
    const joshAuth = (await (
      await call("/v1/auth/apple", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ identityToken: "mock:sub-josh", displayName: "Joshua Inoa", handle: "joshua", handicap: 12.4 }),
      })
    ).json()) as any;
    const coreyAuth = (await (
      await call("/v1/auth/apple", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ identityToken: "mock:sub-corey", displayName: "Corey", handle: "corey_g" }),
      })
    ).json()) as any;

    expect(joshAuth.token).toBeTruthy();
    expect(joshAuth.user.handle).toBe("joshua");
    expect(coreyAuth.user.handle).toBe("corey_g");

    // 2. Register Corey's APNs device token
    const devRes = await call(
      "/v1/devices",
      {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ token: "a".repeat(64), sandbox: false }),
      },
      coreyAuth.token,
    );
    expect(devRes.status).toBe(200);

    // 3. Search & friend request + accept
    const searchJson = (await (await call("/v1/users/search?q=corey", {}, joshAuth.token)).json()) as any;
    expect(searchJson.users.map((u: any) => u.handle)).toContain("corey_g");

    const reqJson = (await (
      await call(
        "/v1/friends/request",
        {
          method: "POST",
          headers: { "content-type": "application/json" },
          body: JSON.stringify({ handle: "@corey_g" }),
        },
        joshAuth.token,
      )
    ).json()) as any;
    expect(reqJson.status).toBe("pending");

    const acceptRes = await call(`/v1/friends/${reqJson.friendshipId}/accept`, { method: "POST" }, coreyAuth.token);
    expect(acceptRes.status).toBe(200);

    // 4. Start live round -> pushes round_started to Corey
    const startRes = await call(
      "/v1/rounds",
      {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ courseName: "Dyker Beach Golf Course", teeName: "White", holeCount: 18 }),
      },
      joshAuth.token,
    );
    expect(startRes.status).toBe(201);
    const { round } = (await startRes.json()) as any;
    expect(sentPushes.length).toBe(1);
    expect(sentPushes[0].payload.kind).toBe("round_started");
    expect(sentPushes[0].auth).toMatch(/^bearer /);

    // 5. Log par (no push) then birdie (push) then hole-in-one (push)
    await call(
      `/v1/rounds/${round.id}/hole`,
      { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ hole: 1, par: 4, strokes: 4 }) },
      joshAuth.token,
    );
    expect(sentPushes.length).toBe(1);

    await call(
      `/v1/rounds/${round.id}/hole`,
      { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ hole: 2, par: 4, strokes: 3 }) },
      joshAuth.token,
    );
    expect(sentPushes.length).toBe(2);
    expect(sentPushes[1].payload.kind).toBe("birdie");

    await call(
      `/v1/rounds/${round.id}/hole`,
      { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ hole: 3, par: 3, strokes: 1 }) },
      joshAuth.token,
    );
    expect(sentPushes.length).toBe(3);
    expect(sentPushes[2].payload.kind).toBe("hole_in_one");

    // 6. Upload a Hole-in-One clip -> pushes hole_in_one_clip to Corey
    const videoBytes = new Uint8Array([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]);
    const metaB64 = Buffer.from(
      JSON.stringify({
        caption: "Pure 8-iron ace!",
        courseName: "Dyker Beach Golf Course",
        hole: 3,
        club: "8i",
        highlightTag: "hole_in_one",
        roundId: round.id,
      }),
    ).toString("base64");

    const uploadRes = await call(
      "/v1/clips",
      {
        method: "POST",
        headers: { "content-type": "video/mp4", "x-clip-meta": metaB64 },
        body: videoBytes,
      },
      joshAuth.token,
    );
    expect(uploadRes.status).toBe(201);
    const { clip } = (await uploadRes.json()) as any;
    expect(sentPushes.length).toBe(4);
    expect(sentPushes[3].payload.kind).toBe("hole_in_one_clip");

    // 7. Corey fetches feed, likes clip, streams Range bytes
    const feedJson = (await (await call("/v1/feed", {}, coreyAuth.token)).json()) as any;
    expect(feedJson.liveRounds.length).toBe(1);
    expect(feedJson.liveRounds[0].toPar).toBe(-3);
    expect(feedJson.liveRounds[0].thru).toBe(3);
    expect(feedJson.clips.length).toBe(1);
    expect(feedJson.clips[0].highlightTag).toBe("hole_in_one");

    const likeJson = (await (await call(`/v1/clips/${clip.id}/like`, { method: "POST" }, coreyAuth.token)).json()) as any;
    expect(likeJson.liked).toBe(true);
    expect(likeJson.likeCount).toBe(1);

    const rangeRes = await call(
      `/v1/clips/${clip.id}/video`,
      { headers: { range: "bytes=2-5" } },
      coreyAuth.token,
    );
    expect(rangeRes.status).toBe(206);
    expect(rangeRes.headers.get("content-range")).toBe("bytes 2-5/12");
    const streamed = new Uint8Array(await rangeRes.arrayBuffer());
    expect(Array.from(streamed)).toEqual([2, 3, 4, 5]);

    // 8. Per-friend mute suppresses finish push
    await call(
      `/v1/friends/${reqJson.friendshipId}/mute`,
      { method: "PATCH", headers: { "content-type": "application/json" }, body: JSON.stringify({ muted: true }) },
      coreyAuth.token,
    );
    await call(`/v1/rounds/${round.id}/finish`, { method: "POST" }, joshAuth.token);
    expect(sentPushes.length).toBe(4); // muted!

    // 9. Report & account deletion cleans R2 + D1
    const reportRes = await call(
      "/v1/reports",
      {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ targetClipId: clip.id, reason: "test report" }),
      },
      coreyAuth.token,
    );
    expect(reportRes.status).toBe(201);

    expect(r2.store.size).toBe(1);
    const delRes = await call("/v1/me", { method: "DELETE" }, joshAuth.token);
    expect(delRes.status).toBe(200);
    expect(r2.store.size).toBe(0);

    const afterDel = await call("/v1/me", {}, joshAuth.token);
    expect(afterDel.status).toBe(401);
  });

  it("signs valid ES256 APNs JWTs", async () => {
    const pem = await generateTestP256Pem();
    const jwt = await signApnsJwt({ privateKeyPem: pem, keyId: "ABC1234567", teamId: "35D764JJVH", issuedAt: 1700000000 });
    const parts = jwt.split(".");
    expect(parts.length).toBe(3);
    const header = JSON.parse(Buffer.from(parts[0], "base64url").toString("utf8"));
    const payload = JSON.parse(Buffer.from(parts[1], "base64url").toString("utf8"));
    expect(header).toEqual({ alg: "ES256", kid: "ABC1234567" });
    expect(payload).toEqual({ iss: "35D764JJVH", iat: 1700000000 });
  });
});
