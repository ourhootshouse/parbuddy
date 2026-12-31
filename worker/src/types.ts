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
  teeBoxes?: Record<string, LatLon>;
  /** Scorecard yardage per tee id (e.g. from OSM dist:<tee> tags or bundled scorecards). */
  teeYards?: Record<string, number>;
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
  DB?: D1Database;
  CLIPS?: R2Bucket;
  APNS_KEY?: string;
  APNS_KEY_ID?: string;
  APNS_TEAM_ID?: string;
  APNS_BUNDLE_ID?: string;
  /** Admin bearer token for GET /v1/admin/diagnostics. */
  DIAG_ADMIN_TOKEN?: string;
}

export interface UserProfile {
  id: string;
  handle: string;
  displayName: string;
  handicap: number | null;
  inviteCode: string;
  inviteUrl: string;
  notifyRoundStart: boolean;
  notifyBirdieOrBetter: boolean;
  notifyRoundFinish: boolean;
  notifyClips: boolean;
}

export interface PublicUser {
  id: string;
  handle: string;
  displayName: string;
  handicap: number | null;
}

export interface LiveHoleScore {
  hole: number;
  par: number;
  strokes: number;
}

export type HighlightTag = "hole_in_one" | "eagle" | "birdie" | "great_shot";
