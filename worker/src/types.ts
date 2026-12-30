export interface LatLon {
  lat: number;
  lon: number;
}

export interface GreenPoints {
  front: LatLon;
  center: LatLon;
  back: LatLon;
}

export interface HoleGeometry {
  number: number;
  par: number;
  yards?: number;
  tee: LatLon;
  green: GreenPoints;
}

export interface TeeSet {
  id: string;
  name: string;
  rating?: number;
  slope?: number;
}

export interface CourseSummary {
  id: string;
  name: string;
  city?: string;
  location: LatLon;
  source: "demo" | "golfkit" | "osm";
  holeCount: number;
}

export interface CourseDetail extends CourseSummary {
  tees: TeeSet[];
  holes: HoleGeometry[];
}

export interface Env {
  GOLFKIT_API_KEY?: string;
  COURSE_CACHE?: KVNamespace;
}
