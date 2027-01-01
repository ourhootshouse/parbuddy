import { handleConfigRoute } from "./config";
import { handleAdminPush } from "./adminPush";
import { demoSummaries, findDemoCourse, searchDemoCourses, toSummary } from "./demo";
import { getGolfKitCourse, searchGolfKit } from "./golfkit";
import { getOsmCourse, searchOsmCourses } from "./overpass";
import { dataDeletionPage, homePage, mwdatCallbackPage, privacyPage, termsPage } from "./pages";
import { clientKey, rateLimit } from "./rateLimit";
import { handleSocialRoute, type SocialDeps } from "./social";
import { handleConditionsRoute } from "./conditions";
import { handleGroupRoute } from "./group";
import { handleDiagnosticsRoute } from "./diagnostics";
import type { CourseDetail, CourseSummary, Env } from "./types";
import { looksLikeGpsBreadcrumb, parseOptionalCoord, sanitizeCourseId, sanitizeQuery } from "./validate";

const JSON_HEADERS = {
  "content-type": "application/json; charset=utf-8",
  "access-control-allow-origin": "*",
  "cache-control": "public, max-age=300",
};

const HTML_HEADERS = {
  "content-type": "text/html; charset=utf-8",
  "cache-control": "public, max-age=3600",
};

function json(data: unknown, status = 200, extra: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(data), { status, headers: { ...JSON_HEADERS, ...extra } });
}

function html(body: string, status = 200): Response {
  return new Response(body, { status, headers: HTML_HEADERS });
}

const memoryCache = new Map<string, unknown>();

function edgeCache(): Cache | null {
  try {
    return caches.default;
  } catch {
    return null;
  }
}

function courseCacheKey(url: URL): Request {
  const key = new URL(url.toString());
  key.searchParams.set("__parbuddy_cache", "3");
  return new Request(key.toString(), { method: "GET" });
}

async function cached<T>(request: Request, env: Env, loader: () => Promise<T>, shouldCache: () => boolean = () => true): Promise<T> {
  const cache = edgeCache();
  if (cache) {
    const hit = await cache.match(request);
    if (hit) return (await hit.json()) as T;
  } else if (memoryCache.has(request.url)) {
    return memoryCache.get(request.url) as T;
  }
  if (env.COURSE_CACHE) {
    const kv = await env.COURSE_CACHE.get(request.url, "json");
    if (kv) return kv as T;
  }
  const value = await loader();
  if (!shouldCache()) return value;
  if (cache) {
    await cache.put(request, json(value));
  } else {
    memoryCache.set(request.url, value);
  }
  if (env.COURSE_CACHE) {
    await env.COURSE_CACHE.put(request.url, JSON.stringify(value), { expirationTtl: 60 * 60 * 24 * 7 });
  }
  return value;
}

function mergeSummaries(groups: CourseSummary[][]): CourseSummary[] {
  const seen = new Set<string>();
  const out: CourseSummary[] = [];
  for (const group of groups) {
    for (const course of group) {
      const key = course.name.toLowerCase();
      if (seen.has(course.id) || seen.has(key)) continue;
      seen.add(course.id);
      seen.add(key);
      out.push(course);
    }
  }
  return out.slice(0, 20);
}

async function searchCourses(env: Env, query: string, onFailure: () => void, lat?: number, lon?: number): Promise<CourseSummary[]> {
  const demo = query ? searchDemoCourses(query) : demoSummaries();
  let golfkit: CourseSummary[] = [];
  if (env.GOLFKIT_API_KEY && query) {
    try {
      golfkit = await searchGolfKit(env.GOLFKIT_API_KEY, query);
    } catch {
      golfkit = [];
      onFailure();
    }
  }
  let osm: CourseSummary[] = [];
  if (query) {
    try {
      osm = await searchOsmCourses(query);
    } catch {
      osm = [];
      onFailure();
    }
  }
  let merged = mergeSummaries([demo, golfkit, osm]);
  if (lat != null && lon != null) {
    merged = merged
      .map((c) => ({ c, d: distanceKm(lat, lon, c.location.lat, c.location.lon) }))
      .sort((a, b) => a.d - b.d)
      .map((row) => row.c);
  }
  return merged;
}

async function loadCourse(env: Env, id: string, onFailure: () => void): Promise<CourseDetail | null> {
  const demo = findDemoCourse(id);
  if (demo) return demo;
  if (id.startsWith("golfkit:") && env.GOLFKIT_API_KEY) {
    try {
      const course = await getGolfKitCourse(env.GOLFKIT_API_KEY, id);
      if (course) return course;
    } catch {
      /* fall through */
    }
  }
  if (id.startsWith("osm:")) {
    try {
      return await getOsmCourse(id);
    } catch {
      onFailure();
      return null;
    }
  }
  return null;
}

function distanceKm(lat1: number, lon1: number, lat2: number, lon2: number): number {
  const R = 6371;
  const dLat = ((lat2 - lat1) * Math.PI) / 180;
  const dLon = ((lon2 - lon1) * Math.PI) / 180;
  const a =
    Math.sin(dLat / 2) ** 2 +
    Math.cos((lat1 * Math.PI) / 180) * Math.cos((lat2 * Math.PI) / 180) * Math.sin(dLon / 2) ** 2;
  return 2 * R * Math.asin(Math.min(1, Math.sqrt(a)));
}

export async function handleRequest(
  request: Request,
  env: Env,
  ctx?: ExecutionContext,
  socialDeps?: SocialDeps,
): Promise<Response> {
  const url = new URL(request.url);

  if (request.method === "OPTIONS") {
    return new Response(null, {
      headers: {
        "access-control-allow-origin": "*",
        "access-control-allow-methods": "GET, POST, PATCH, DELETE, OPTIONS",
        "access-control-allow-headers": "authorization, content-type, x-clip-meta, range",
      },
    });
  }

  // Apple fetches the AASA file directly; serve it before any method/rate-limit handling, with no redirect.
  if (url.pathname === "/.well-known/apple-app-site-association" || url.pathname === "/apple-app-site-association") {
    if (request.method !== "GET" && request.method !== "HEAD") {
      return json({ error: "method_not_allowed" }, 405);
    }
    const body = JSON.stringify({
      applinks: {
        details: [
          {
            appIDs: ["35D764JJVH.com.ourhootshouse.parbuddy"],
            components: [
              { "/": "/mwdat/*", comment: "Meta Wearables Device Access Toolkit callbacks" },
              { "/": "/invite/*", comment: "ParBuddy friend invite links" },
            ],
          },
        ],
      },
    });
    return new Response(request.method === "HEAD" ? null : body, {
      status: 200,
      headers: { "content-type": "application/json", "cache-control": "public, max-age=3600" },
    });
  }

  if (url.pathname === "/" || url.pathname === "") return html(homePage());
  if (url.pathname === "/privacy") return html(privacyPage());
  if (url.pathname === "/terms") return html(termsPage());
  if (url.pathname === "/data-deletion") return html(dataDeletionPage());
  if (url.pathname === "/health") return json({ ok: true, service: "parbuddy" });
  if (url.pathname === "/mwdat/callback" || url.pathname.startsWith("/mwdat/")) return html(mwdatCallbackPage());

  const limited = rateLimit(clientKey(request));
  if (!limited.ok) {
    return json({ error: "rate_limited" }, 429, { "retry-after": String(limited.retryAfterSec) });
  }

  const adminPushResponse = await handleAdminPush(request, env, socialDeps?.apnsFetch);
  if (adminPushResponse) return adminPushResponse;

  const configResponse = await handleConfigRoute(request, env);
  if (configResponse) return configResponse;

  const diagnosticsResponse = await handleDiagnosticsRoute(request, env);
  if (diagnosticsResponse) return diagnosticsResponse;

  const groupResponse = await handleGroupRoute(request, env, ctx, { apnsFetch: socialDeps?.apnsFetch });
  if (groupResponse) return groupResponse;
  const socialResponse = await handleSocialRoute(request, env, ctx, socialDeps);
  if (socialResponse) return socialResponse;

  if (request.method !== "GET") {
    let body: unknown = null;
    try {
      body = await request.clone().json();
    } catch {
      body = null;
    }
    if (looksLikeGpsBreadcrumb(body) || url.pathname.includes("gps") || url.pathname.includes("breadcrumb")) {
      return json({ error: "gps_breadcrumbs_rejected", message: "ParBuddy computes yardages on-device. Continuous GPS uploads are not accepted." }, 405);
    }
    return json({ error: "method_not_allowed" }, 405);
  }

  const conditionsResponse = await handleConditionsRoute(request, env);
  if (conditionsResponse) return conditionsResponse;

  if (url.pathname === "/v1/courses") {
    const qRaw = url.searchParams.get("q");
    const query = qRaw == null || qRaw === "" ? "" : sanitizeQuery(qRaw);
    if (qRaw && query == null) return json({ error: "invalid_query" }, 400);
    const lat = parseOptionalCoord(url.searchParams.get("lat"), -90, 90);
    const lon = parseOptionalCoord(url.searchParams.get("lon"), -180, 180);
    if ((url.searchParams.has("lat") && lat == null) || (url.searchParams.has("lon") && lon == null)) {
      return json({ error: "invalid_coordinates" }, 400);
    }
    const cacheKey = courseCacheKey(url);
    let failed = false;
    const courses = await cached(
      cacheKey,
      env,
      () => searchCourses(env, query ?? "", () => { failed = true; }, lat, lon),
      () => !failed,
    );
    return json(
      { courses, attribution: "Demo maps, OpenStreetMap ODbL, optional GolfKit" },
      200,
      failed ? { "cache-control": "no-store" } : {},
    );
  }

  const courseMatch = /^\/v1\/courses\/([^/]+)$/.exec(url.pathname);
  if (courseMatch) {
    const id = sanitizeCourseId(courseMatch[1]);
    if (!id) return json({ error: "invalid_course_id" }, 400);
    const cacheKey = courseCacheKey(url);
    let failed = false;
    const course = await cached(cacheKey, env, () => loadCourse(env, id, () => { failed = true; }), () => !failed);
    if (!course) return json({ error: "course_not_found" }, 404, failed ? { "cache-control": "no-store" } : {});
    return json({ course: { ...course, summary: toSummary(course) } });
  }

  return json({ error: "not_found" }, 404);
}

export default {
  fetch(request: Request, env: Env, ctx?: ExecutionContext): Promise<Response> {
    return handleRequest(request, env, ctx);
  },
};
