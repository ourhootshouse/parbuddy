import { describe, expect, it } from "vitest";
import worker from "../src/index";
import { parseTeeDistances, teesFromScorecard } from "../src/overpass";
import { demoCourses } from "../src/demo";
import type { HoleGeometry } from "../src/types";

function hole(number: number, teeYards?: Record<string, number>): HoleGeometry {
  return {
    number,
    par: 4,
    tee: { lat: 36.566483, lon: -121.951147 },
    green: {
      front: { lat: 36.569431, lon: -121.950367 },
      center: { lat: 36.569536, lon: -121.950339 },
      back: { lat: 36.569659, lon: -121.950307 },
    },
    ...(teeYards ? { teeYards } : {}),
  };
}

describe("OSM per-tee distances", () => {
  it("parses dist:<tee> tags in yards and metres", () => {
    expect(
      parseTeeDistances({
        golf: "hole",
        "dist:blue": "378 yd",
        "dist:gold": "349",
        "dist:white": "308 m",
        dist: "400",
      }),
    ).toEqual({ blue: 378, gold: 349, white: 337 });
  });

  it("builds tees from complete scorecard tags, longest first", () => {
    const holes = [
      hole(1, { blue: 378, gold: 349, white: 337, red: 310 }),
      hole(2, { blue: 509, gold: 491, white: 458, red: 358 }),
    ];
    const tees = teesFromScorecard(holes);
    expect(tees.map((t) => t.id)).toEqual(["blue", "gold", "white", "red"]);
    expect(tees.map((t) => t.name)).toEqual(["Blue", "Gold", "White", "Red"]);
    expect(holes[0].yards).toBe(378);
  });

  it("drops tees that are missing on some holes", () => {
    const holes = [hole(1, { blue: 378, red: 310 }), hole(2, { blue: 509 })];
    expect(teesFromScorecard(holes).map((t) => t.id)).toEqual(["blue"]);
    expect(holes[0].teeYards).toEqual({ blue: 378 });
  });

  it("uses a single Course tee when there is no per-tee data", () => {
    const holes = [hole(1), hole(2)];
    const tees = teesFromScorecard(holes);
    expect(tees).toEqual([{ id: "course", name: "Course" }]);
    for (const h of holes) {
      expect(h.yards).toBeGreaterThan(300);
      expect(h.yards).toBeLessThan(450);
    }
  });
});

describe("bundled course tee yardages", () => {
  const expected: Record<string, Record<string, number>> = {
    // GolfPass: https://www.golfpass.com/courses/15191-pebble-beach-golf-linkstm/scorecard-and-layout
    "demo-pebble-beach": { blue: 6802, gold: 6472, white: 6083, green: 5547, red: 5125 },
    // Wikipedia: https://en.wikipedia.org/wiki/Bethpage_Black_Course
    "demo-bethpage-black": { blue: 7468, white: 6684, red: 6223 },
    // TheGrint: https://thegrint.com/golf-courses/us/new-york/dyker-beach-golf-course/dyker-beach-golf-course
    "demo-dyker-beach": { blue: 6438, white: 6176, red: 5366 },
  };

  for (const [id, totals] of Object.entries(expected)) {
    it(id + " has real per-tee totals", async () => {
      const res = await worker.fetch(new Request("https://parbuddy.test/v1/courses/" + id), {});
      expect(res.status).toBe(200);
      const { course } = (await res.json()) as {
        course: { tees: Array<{ id: string }>; holes: Array<{ teeYards?: Record<string, number> }> };
      };
      expect(course.tees.map((t) => t.id)).toEqual(Object.keys(totals));
      for (const [tee, total] of Object.entries(totals)) {
        const sum = course.holes.reduce((acc, h) => acc + (h.teeYards?.[tee] ?? 0), 0);
        expect(sum, id + " " + tee).toBe(total);
      }
    });
  }

  it("every bundled course with multiple tees has distinct totals", () => {
    for (const course of demoCourses()) {
      if (course.tees.length < 2) continue;
      const totals = course.tees.map((tee) =>
        course.holes.reduce((acc, h) => acc + (h.teeYards?.[tee.id] ?? 0), 0),
      );
      expect(new Set(totals).size, course.id).toBe(totals.length);
      expect(Math.min(...totals), course.id).toBeGreaterThan(0);
    }
  });
});
