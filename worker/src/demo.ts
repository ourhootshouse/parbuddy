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
