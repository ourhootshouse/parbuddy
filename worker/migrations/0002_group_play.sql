-- Group play and side games (additive only).
CREATE TABLE IF NOT EXISTS group_rounds (
  id TEXT PRIMARY KEY,
  host_user_id TEXT NOT NULL,
  join_code TEXT NOT NULL UNIQUE,
  course_name TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'active' CHECK(status IN ('active','finished')),
  version INTEGER NOT NULL DEFAULT 1,
  state_json TEXT NOT NULL,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  finished_at TEXT
);
CREATE INDEX IF NOT EXISTS idx_group_rounds_host ON group_rounds(host_user_id, status, updated_at);

CREATE TABLE IF NOT EXISTS group_members (
  group_id TEXT NOT NULL,
  user_id TEXT NOT NULL,
  player_id TEXT NOT NULL,
  joined_at TEXT NOT NULL,
  PRIMARY KEY (group_id, user_id)
);
CREATE INDEX IF NOT EXISTS idx_group_members_user ON group_members(user_id);

CREATE TABLE IF NOT EXISTS group_events (
  id TEXT PRIMARY KEY,
  group_id TEXT NOT NULL,
  event_key TEXT NOT NULL,
  kind TEXT NOT NULL,
  hole INTEGER,
  text TEXT NOT NULL,
  created_at TEXT NOT NULL,
  UNIQUE(group_id, event_key)
);
