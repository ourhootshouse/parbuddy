// Bundled scorecards. Per-tee yardages and ratings for the well-known courses:
// - Pebble Beach Golf Links: GolfPass scorecard,
//   https://www.golfpass.com/courses/15191-pebble-beach-golf-linkstm/scorecard-and-layout
//   (same hole values appear on OpenStreetMap golf=hole ways as dist:blue/gold/white/green/red).
// - Bethpage Black: Wikipedia "Bethpage Black Course" scorecard,
//   https://en.wikipedia.org/wiki/Bethpage_Black_Course
// - Dyker Beach Golf Course: TheGrint scorecard,
//   https://thegrint.com/golf-courses/us/new-york/dyker-beach-golf-course/dyker-beach-golf-course
import demo from "./demo-courses.json";
import type { CourseDetail, CourseSummary } from "./types";

const COURSES = (demo as { courses: CourseDetail[] }).courses;

export function demoCourses(): CourseDetail[] {
  return COURSES;
}

export function demoSummaries(): CourseSummary[] {
  return COURSES.map(toSummary);
}

export function findDemoCourse(id: string): CourseDetail | undefined {
  return COURSES.find((c) => c.id === id);
}

export function searchDemoCourses(query: string): CourseSummary[] {
  const q = query.toLowerCase();
  return COURSES.filter(
    (c) => c.name.toLowerCase().includes(q) || (c.city ?? "").toLowerCase().includes(q) || c.id.includes(q),
  ).map(toSummary);
}

export function toSummary(course: CourseDetail): CourseSummary {
  return {
    id: course.id,
    name: course.name,
    city: course.city,
    location: course.location,
    source: course.source,
    holeCount: course.holes.length,
  };
}
