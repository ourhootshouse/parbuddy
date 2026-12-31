import type { Env, LatLon } from "./types";

export interface ConditionsPayload {
  temperatureF: number;
  windSpeedMph: number;
  windFromDegrees: number;
  pressureHpa: number | null;
  playerElevationMeters: number | null;
  greenElevationMeters: number | null;
  fetchedAt: string;
  source: "open-meteo";
}

export interface CourseHazard {
  id: string;
  kind: "bunker" | "water";
  name: string | null;
  center: LatLon;
  polygon: LatLon[];
}

function json(data: unknown, status = 200, extraHeaders: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(data), {
    status,
    headers: {
      "content-type": "application/json; charset=utf-8",
      "access-control-allow-origin": "*",
      ...extraHeaders,
    },
  });
}

function parseCoord(raw: string | null, min: number, max: number): number | null {
  if (raw == null || raw.trim() === "") return null;
  const n = Number(raw);
  if (!Number.isFinite(n) || n < min || n > max) return null;
  return n;
}

function roundGrid(n: number, places = 3): number {
  const factor = 10 ** places;
  return Math.round(n * factor) / factor;
}

async function fetchJsonWithTimeout(url: string, init: RequestInit = {}, timeoutMs = 6000): Promise<unknown> {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  try {
    const res = await fetch(url, { ...init, signal: controller.signal });
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    return await res.json();
  } finally {
    clearTimeout(timer);
  }
}

async function fetchConditions(
  lat: number,
  lon: number,
  greenLat: number | null,
  greenLon: number | null,
): Promise<ConditionsPayload> {
  const weatherUrl =
    `https://api.open-meteo.com/v1/forecast?latitude=${lat.toFixed(4)}&longitude=${lon.toFixed(4)}` +
    `&current=temperature_2m,wind_speed_10m,wind_direction_10m,surface_pressure` +
    `&temperature_unit=fahrenheit&wind_speed_unit=mph`;

  const elevLats = greenLat != null && greenLon != null
    ? `${lat.toFixed(5)},${greenLat.toFixed(5)}`
    : lat.toFixed(5);
  const elevLons = greenLat != null && greenLon != null
    ? `${lon.toFixed(5)},${greenLon.toFixed(5)}`
    : lon.toFixed(5);
  const elevUrl = `https://api.open-meteo.com/v1/elevation?latitude=${elevLats}&longitude=${elevLons}`;

  const [weatherRaw, elevRaw] = await Promise.all([
    fetchJsonWithTimeout(weatherUrl),
    fetchJsonWithTimeout(elevUrl).catch(() => null),
  ]);

  const current = (weatherRaw as { current?: Record<string, unknown> })?.current ?? {};
  const temperatureF = typeof current.temperature_2m === "number" ? current.temperature_2m : 70;
  const windSpeedMph = typeof current.wind_speed_10m === "number" ? current.wind_speed_10m : 0;
  const windFromDegrees = typeof current.wind_direction_10m === "number" ? current.wind_direction_10m : 0;
  const pressureHpa = typeof current.surface_pressure === "number" ? current.surface_pressure : null;

  const elevations = Array.isArray((elevRaw as { elevation?: unknown[] } | null)?.elevation)
    ? ((elevRaw as { elevation: unknown[] }).elevation)
    : [];
  const playerElevationMeters = typeof elevations[0] === "number" ? elevations[0] : null;
  const greenElevationMeters =
    greenLat != null && greenLon != null && typeof elevations[1] === "number"
      ? elevations[1]
      : playerElevationMeters;

  return {
    temperatureF,
    windSpeedMph,
    windFromDegrees,
    pressureHpa,
    playerElevationMeters,
    greenElevationMeters,
    fetchedAt: new Date().toISOString(),
    source: "open-meteo",
  };
}

interface OverpassElement {
  type: string;
  id: number;
  lat?: number;
  lon?: number;
  center?: { lat: number; lon: number };
  geometry?: Array<{ lat: number; lon: number }>;
  tags?: Record<string, string>;
}

export function parseOverpassHazards(elements: OverpassElement[]): CourseHazard[] {
  const seen = new Set<string>();
  const hazards: CourseHazard[] = [];

  for (const el of elements) {
    const tags = el.tags ?? {};
    let kind: "bunker" | "water" | null = null;
    if (tags.golf === "bunker") {
      kind = "bunker";
    } else if (
      tags.golf === "water_hazard" ||
      tags.golf === "lateral_water_hazard" ||
      tags.natural === "water"
    ) {
      kind = "water";
    }
    if (!kind) continue;

    const key = `osm:${el.type}:${el.id}`;
    if (seen.has(key)) continue;
    seen.add(key);

    const polygon: LatLon[] = Array.isArray(el.geometry)
      ? el.geometry
          .filter((pt) => Number.isFinite(pt.lat) && Number.isFinite(pt.lon))
          .slice(0, 48)
          .map((pt) => ({ lat: pt.lat, lon: pt.lon }))
      : [];

    let center: LatLon | null = null;
    if (el.center && Number.isFinite(el.center.lat) && Number.isFinite(el.center.lon)) {
      center = { lat: el.center.lat, lon: el.center.lon };
    } else if (Number.isFinite(el.lat) && Number.isFinite(el.lon)) {
      center = { lat: el.lat!, lon: el.lon! };
    } else if (polygon.length > 0) {
      const avgLat = polygon.reduce((s, p) => s + p.lat, 0) / polygon.length;
      const avgLon = polygon.reduce((s, p) => s + p.lon, 0) / polygon.length;
      center = { lat: avgLat, lon: avgLon };
    }
    if (!center) continue;

    hazards.push({
      id: key,
      kind,
      name: typeof tags.name === "string" && tags.name.trim() ? tags.name.trim() : null,
      center,
      polygon,
    });
    if (hazards.length >= 120) break;
  }

  return hazards;
}

async function fetchOsmHazards(lat: number, lon: number, radiusMeters: number): Promise<CourseHazard[]> {
  const query = `
[out:json][timeout:8];
(
  way["golf"="bunker"](around:${radiusMeters},${lat.toFixed(5)},${lon.toFixed(5)});
  node["golf"="bunker"](around:${radiusMeters},${lat.toFixed(5)},${lon.toFixed(5)});
  way["golf"~"^(water_hazard|lateral_water_hazard)$"](around:${radiusMeters},${lat.toFixed(5)},${lon.toFixed(5)});
  way["natural"="water"](around:${radiusMeters},${lat.toFixed(5)},${lon.toFixed(5)});
  relation["natural"="water"](around:${radiusMeters},${lat.toFixed(5)},${lon.toFixed(5)});
);
out center geom 140;
`.trim();

  const body = `data=${encodeURIComponent(query)}`;
  const raw = (await fetchJsonWithTimeout(
    "https://overpass-api.de/api/interpreter",
    {
      method: "POST",
      headers: {
        "content-type": "application/x-www-form-urlencoded",
        "user-agent": "ParBuddy/2.0 (https://parbuddy.ourhootshouse.workers.dev)",
      },
      body,
    },
    8000,
  )) as { elements?: OverpassElement[] };

  return parseOverpassHazards(Array.isArray(raw?.elements) ? raw.elements : []);
}

async function cachedJson<T>(
  cacheKey: string,
  ttlSeconds: number,
  env: Env,
  loader: () => Promise<T>,
): Promise<T> {
  if (env.COURSE_CACHE) {
    const hit = await env.COURSE_CACHE.get(cacheKey);
    if (hit) {
      try {
        return JSON.parse(hit) as T;
      } catch {
        /* ignore corrupt cache */
      }
    }
  }
  const value = await loader();
  if (env.COURSE_CACHE) {
    await env.COURSE_CACHE.put(cacheKey, JSON.stringify(value), { expirationTtl: ttlSeconds });
  }
  return value;
}

export async function handleConditionsRoute(request: Request, env: Env): Promise<Response | null> {
  const url = new URL(request.url);
  if (request.method !== "GET") return null;

  if (url.pathname === "/v1/conditions") {
    const lat = parseCoord(url.searchParams.get("lat"), -90, 90);
    const lon = parseCoord(url.searchParams.get("lon"), -180, 180);
    if (lat == null || lon == null) {
      return json({ error: "invalid_coordinates" }, 400);
    }
    const greenLatRaw = url.searchParams.get("greenLat");
    const greenLonRaw = url.searchParams.get("greenLon");
    const greenLat = greenLatRaw != null ? parseCoord(greenLatRaw, -90, 90) : null;
    const greenLon = greenLonRaw != null ? parseCoord(greenLonRaw, -180, 180) : null;
    if ((greenLatRaw != null && greenLat == null) || (greenLonRaw != null && greenLon == null)) {
      return json({ error: "invalid_green_coordinates" }, 400);
    }

    const cacheKey = `conditions:v1:${roundGrid(lat, 3)},${roundGrid(lon, 3)}:${greenLat != null ? roundGrid(greenLat, 4) : "-"},${greenLon != null ? roundGrid(greenLon, 4) : "-"}`;
    try {
      const conditions = await cachedJson(cacheKey, 600, env, () =>
        fetchConditions(lat, lon, greenLat, greenLon),
      );
      return json({ conditions }, 200, { "cache-control": "public, max-age=600" });
    } catch {
      return json({ error: "conditions_unavailable" }, 502, { "cache-control": "no-store" });
    }
  }

  if (url.pathname === "/v1/hazards") {
    const lat = parseCoord(url.searchParams.get("lat"), -90, 90);
    const lon = parseCoord(url.searchParams.get("lon"), -180, 180);
    if (lat == null || lon == null) {
      return json({ error: "invalid_coordinates" }, 400);
    }
    const rawRadius = Number(url.searchParams.get("radius") ?? "900");
    const radius = Number.isFinite(rawRadius) ? Math.min(Math.max(Math.round(rawRadius), 200), 2000) : 900;
    const cacheKey = `hazards:v1:${roundGrid(lat, 3)},${roundGrid(lon, 3)}:${radius}`;
    try {
      const hazards = await cachedJson(cacheKey, 86400, env, () => fetchOsmHazards(lat, lon, radius));
      return json(
        { hazards, attribution: "OpenStreetMap ODbL", source: "osm" },
        200,
        { "cache-control": "public, max-age=86400" },
      );
    } catch {
      return json(
        { hazards: [], attribution: "OpenStreetMap ODbL", source: "osm", unavailable: true },
        200,
        { "cache-control": "no-store" },
      );
    }
  }

  return null;
}
