import type { CourseDetail, CourseSummary, HoleGeometry, LatLon } from "./types";

const ENDPOINTS = [
  "https://overpass.openstreetmap.fr/api/interpreter",
  "https://overpass-api.de/api/interpreter",
  "https://overpass.kumi.systems/api/interpreter",
];

const HEDGE_DELAY_MS = 1500;
let preferredEndpoint: string | undefined;

async function fetchOverpass(endpoint: string, query: string, cancellation: AbortSignal): Promise<OsmElement[]> {
  const res = await fetch(endpoint, {
    method: "POST",
    headers: {
      "content-type": "application/x-www-form-urlencoded;charset=UTF-8",
      "user-agent": "ParBuddy/1.0 (+https://parbuddy.ourhootshouse.workers.dev)",
      accept: "application/json",
    },
    body: `data=${encodeURIComponent(query)}`,
    signal: AbortSignal.any([AbortSignal.timeout(8000), cancellation]),
  });
  if (!res.ok) {
    await res.body?.cancel();
    throw new Error(`Overpass ${endpoint} returned HTTP ${res.status}`);
  }
  const json = (await res.json()) as { elements?: OsmElement[]; remark?: string };
  if (!json || !Array.isArray(json.elements)) {
    throw new Error(`Overpass ${endpoint} returned an invalid response`);
  }
  if (json.remark && /error|timed out|timeout/i.test(json.remark)) {
    throw new Error(`Overpass ${endpoint}: ${json.remark}`);
  }
  return json.elements;
}

interface OsmElement {
  type: string;
  id: number;
  lat?: number;
  lon?: number;
  center?: { lat: number; lon: number };
  tags?: Record<string, string>;
  geometry?: Array<{ lat: number; lon: number }>;
}

async function overpass(query: string): Promise<OsmElement[]> {
  const endpoints = preferredEndpoint
    ? [preferredEndpoint, ...ENDPOINTS.filter((endpoint) => endpoint !== preferredEndpoint)]
    : [...ENDPOINTS];

  return new Promise<OsmElement[]>((resolve, reject) => {
    let next = 0;
    let failures = 0;
    let settled = false;
    let timer: ReturnType<typeof setTimeout> | undefined;
    const controllers: AbortController[] = [];

    function finish(): void {
      settled = true;
      if (timer !== undefined) clearTimeout(timer);
      for (const controller of controllers) controller.abort();
    }

    function launch(): void {
      if (settled || next >= endpoints.length) return;
      if (timer !== undefined) clearTimeout(timer);
      const endpoint = endpoints[next++];
      const controller = new AbortController();
      controllers.push(controller);
      if (next < endpoints.length) timer = setTimeout(launch, HEDGE_DELAY_MS);

      fetchOverpass(endpoint, query, controller.signal).then(
        (elements) => {
          if (settled) return;
          preferredEndpoint = endpoint;
          finish();
          resolve(elements);
        },
        (err: unknown) => {
          if (settled) return;
          failures++;
          if (preferredEndpoint === endpoint) preferredEndpoint = undefined;
          if (failures === endpoints.length) {
            finish();
            reject(err);
          } else if (next < endpoints.length) {
            launch();
          }
        },
      );
    }
    launch();
  });
}

function centerOf(el: OsmElement): LatLon | null {
  if (el.center) return { lat: el.center.lat, lon: el.center.lon };
  if (typeof el.lat === "number" && typeof el.lon === "number") return { lat: el.lat, lon: el.lon };
  if (el.geometry?.length) {
    const lat = el.geometry.reduce((s, p) => s + p.lat, 0) / el.geometry.length;
    const lon = el.geometry.reduce((s, p) => s + p.lon, 0) / el.geometry.length;
    return { lat, lon };
  }
  return null;
}

function haversineMeters(a: LatLon, b: LatLon): number {
  const R = 6371000;
  const dLat = ((b.lat - a.lat) * Math.PI) / 180;
  const dLon = ((b.lon - a.lon) * Math.PI) / 180;
  const la1 = (a.lat * Math.PI) / 180;
  const la2 = (b.lat * Math.PI) / 180;
  const h =
    Math.sin(dLat / 2) ** 2 + Math.cos(la1) * Math.cos(la2) * Math.sin(dLon / 2) ** 2;
  return 2 * R * Math.asin(Math.min(1, Math.sqrt(h)));
}

function offsetAlong(from: LatLon, to: LatLon, meters: number): LatLon {
  const dist = haversineMeters(from, to) || 1;
  const t = meters / dist;
  return {
    lat: to.lat + (to.lat - from.lat) * t,
    lon: to.lon + (to.lon - from.lon) * t,
  };
}

export async function searchOsmCourses(query: string): Promise<CourseSummary[]> {
  const safe = query.replace(/["\\]/g, "");
  const q = `[out:json][timeout:20];
(
  relation["leisure"="golf_course"]["name"~"${safe}",i];
  way["leisure"="golf_course"]["name"~"${safe}",i];
);
out center tags;`;
  const elements = await overpass(q);
  const seen = new Set<string>();
  const out: CourseSummary[] = [];
  for (const el of elements) {
    const name = el.tags?.name;
    const loc = centerOf(el);
    if (!name || !loc) continue;
    const id = `osm:${el.type}:${el.id}`;
    if (seen.has(id)) continue;
    seen.add(id);
    out.push({
      id,
      name,
      city: el.tags?.["addr:city"],
      location: loc,
      source: "osm",
      holeCount: Number(el.tags?.holes ?? 18) || 18,
    });
    if (out.length >= 12) break;
  }
  return out;
}

export async function getOsmCourse(courseId: string): Promise<CourseDetail | null> {
  const match = /^osm:(relation|way|node):(\d+)$/.exec(courseId);
  if (!match) return null;
  const [, type, id] = match;
  const header = await overpass(`[out:json][timeout:20];${type}(${id});out center tags;`);
  const courseEl = header[0];
  const loc = courseEl ? centerOf(courseEl) : null;
  if (!courseEl || !loc) return null;

  const around = `[out:json][timeout:25];
(
  way["golf"="hole"](around:1800,${loc.lat},${loc.lon});
  way["golf"="green"](around:1800,${loc.lat},${loc.lon});
  node["golf"="tee"](around:1800,${loc.lat},${loc.lon});
  node["golf"="pin"](around:1800,${loc.lat},${loc.lon});
);
out geom tags center;`;
  const elements = await overpass(around);
  const holeWays = elements.filter((e) => e.tags?.golf === "hole");
  const greens = elements.filter((e) => e.tags?.golf === "green");
  const tees = elements.filter((e) => e.tags?.golf === "tee");
  const pins = elements.filter((e) => e.tags?.golf === "pin");

  const holes: HoleGeometry[] = [];
  const numbered = holeWays
    .map((way) => ({ way, number: Number(way.tags?.ref ?? way.tags?.hole ?? "") }))
    .filter((row) => Number.isFinite(row.number) && row.number >= 1 && row.number <= 18)
    .sort((a, b) => a.number - b.number);

  for (const { way, number } of numbered) {
    const geom = way.geometry ?? [];
    const teePt = geom[0] ? { lat: geom[0].lat, lon: geom[0].lon } : centerOf(way);
    const greenPt = geom.length ? { lat: geom[geom.length - 1].lat, lon: geom[geom.length - 1].lon } : centerOf(way);
    if (!teePt || !greenPt) continue;
    const nearestGreen = nearest(greenPt, greens) ?? greenPt;
    const nearestTee = nearest(teePt, tees) ?? teePt;
    const pin = nearest(nearestGreen, pins) ?? nearestGreen;
    const par = Number(way.tags?.par ?? 4) || 4;
    holes.push({
      number,
      par,
      tee: nearestTee,
      green: {
        front: offsetAlong(nearestTee, pin, -12),
        center: pin,
        back: offsetAlong(nearestTee, pin, 14),
      },
    });
  }

  if (holes.length < 9) return null;
  holes.sort((a, b) => a.number - b.number);
  return {
    id: courseId,
    name: courseEl.tags?.name ?? "Golf course",
    city: courseEl.tags?.["addr:city"],
    location: loc,
    source: "osm",
    holeCount: holes.length,
    tees: [
      { id: "blue", name: "Blue" },
      { id: "white", name: "White" },
    ],
    holes,
  };
}

function nearest(target: LatLon, elements: OsmElement[]): LatLon | null {
  let best: LatLon | null = null;
  let bestD = Infinity;
  for (const el of elements) {
    const c = centerOf(el);
    if (!c) continue;
    const d = haversineMeters(target, c);
    if (d < bestD) {
      bestD = d;
      best = c;
    }
  }
  return bestD < 250 ? best : null;
}
