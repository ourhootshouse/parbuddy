import { afterEach, describe, expect, it, vi } from "vitest";
import worker from "../src/index";
import { parseOverpassHazards } from "../src/conditions";
import { resetRateLimitForTests } from "../src/rateLimit";
import type { Env } from "../src/types";

const env: Env = {};

function req(path: string): Request {
  return new Request(`https://parbuddy.test${path}`);
}

afterEach(() => {
  resetRateLimitForTests();
  vi.unstubAllGlobals();
});

describe("conditions and hazards routes", () => {
  it("returns weather and elevation from Open-Meteo", async () => {
    vi.stubGlobal(
      "fetch",
      vi.fn(async (input: string | URL) => {
        const url = String(input);
        if (url.includes("api.open-meteo.com/v1/forecast")) {
          return new Response(
            JSON.stringify({
              current: {
                temperature_2m: 64.5,
                wind_speed_10m: 11.2,
                wind_direction_10m: 195,
                surface_pressure: 1015.4,
              },
            }),
            { status: 200 },
          );
        }
        if (url.includes("api.open-meteo.com/v1/elevation")) {
          return new Response(JSON.stringify({ elevation: [22.0, 28.5] }), { status: 200 });
        }
        return new Response("unexpected", { status: 404 });
      }),
    );

    const res = await worker.fetch(
      req("/v1/conditions?lat=36.568&lon=-121.950&greenLat=36.569&greenLon=-121.949"),
      env,
    );
    expect(res.status).toBe(200);
    const body = (await res.json()) as { conditions: Record<string, unknown> };
    expect(body.conditions.temperatureF).toBe(64.5);
    expect(body.conditions.windSpeedMph).toBe(11.2);
    expect(body.conditions.windFromDegrees).toBe(195);
    expect(body.conditions.playerElevationMeters).toBe(22.0);
    expect(body.conditions.greenElevationMeters).toBe(28.5);
  });

  it("rejects invalid coordinates on /v1/conditions", async () => {
    const res = await worker.fetch(req("/v1/conditions?lat=999&lon=0"), env);
    expect(res.status).toBe(400);
  });

  it("parses OSM bunkers and water hazards", async () => {
    vi.stubGlobal(
      "fetch",
      vi.fn(async () =>
        new Response(
          JSON.stringify({
            elements: [
              {
                type: "way",
                id: 101,
                center: { lat: 36.5685, lon: -121.9495 },
                geometry: [
                  { lat: 36.5684, lon: -121.9496 },
                  { lat: 36.5686, lon: -121.9494 },
                ],
                tags: { golf: "bunker", name: "Fairway Bunker" },
              },
              {
                type: "way",
                id: 102,
                center: { lat: 36.569, lon: -121.949 },
                tags: { natural: "water" },
              },
            ],
          }),
          { status: 200 },
        ),
      ),
    );

    const res = await worker.fetch(req("/v1/hazards?lat=36.568&lon=-121.950&radius=800"), env);
    expect(res.status).toBe(200);
    const body = (await res.json()) as { hazards: Array<{ kind: string; name: string | null }> };
    expect(body.hazards).toHaveLength(2);
    expect(body.hazards[0].kind).toBe("bunker");
    expect(body.hazards[0].name).toBe("Fairway Bunker");
    expect(body.hazards[1].kind).toBe("water");
  });

  it("gracefully returns empty hazards when Overpass fails", async () => {
    vi.stubGlobal("fetch", vi.fn(async () => new Response("timeout", { status: 504 })));
    const res = await worker.fetch(req("/v1/hazards?lat=36.568&lon=-121.950"), env);
    expect(res.status).toBe(200);
    const body = (await res.json()) as { hazards: unknown[]; unavailable?: boolean };
    expect(body.hazards).toEqual([]);
    expect(body.unavailable).toBe(true);
  });

  it("deduplicates Overpass elements", () => {
    const parsed = parseOverpassHazards([
      { type: "way", id: 1, center: { lat: 1, lon: 2 }, tags: { golf: "bunker" } },
      { type: "way", id: 1, center: { lat: 1, lon: 2 }, tags: { golf: "bunker" } },
    ]);
    expect(parsed).toHaveLength(1);
  });
});
