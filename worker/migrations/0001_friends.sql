-- ParBuddy Friends, Live Rounds, Push Notifications & Clips schema
CREATE TABLE IF NOT EXISTS users (
  id TEXT PRIMARY KEY,
  apple_sub TEXT UNIQUE NOT NULL,
  handle TEXT UNIQUE NOT NULL,
  display_name TEXT NOT NULL,
  handicap REAL,
  invite_code TEXT UNIQUE NOT NULL,
  notify_round_start INTEGER NOT NULL DEFAULT 1,
  notify_birdie_or_better INTEGER NOT NULL DEFAULT 1,
  notify_round_finish INTEGER NOT NULL DEFAULT 1,
  notify_clips INTEGER NOT NULL DEFAULT 1,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS sessions (
  token_hash TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at TEXT NOT NULL,
  expires_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_sessions_user ON sessions(user_id);

CREATE TABLE IF NOT EXISTS friendships (
  id TEXT PRIMARY KEY,
  requester_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  addressee_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  status TEXT NOT NULL CHECK(status IN ('pending','accepted','blocked')),
  muted_by_requester INTEGER NOT NULL DEFAULT 0,
  muted_by_addressee INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  UNIQUE(requester_id, addressee_id)
);
CREATE INDEX IF NOT EXISTS idx_friendships_requester ON friendships(requester_id, status);
CREATE INDEX IF NOT EXISTS idx_friendships_addressee ON friendships(addressee_id, status);

CREATE TABLE IF NOT EXISTS device_tokens (
  token TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  sandbox INTEGER NOT NULL DEFAULT 0,
  updated_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_device_tokens_user ON device_tokens(user_id);

CREATE TABLE IF NOT EXISTS live_rounds (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  course_name TEXT NOT NULL,
  tee_name TEXT,
  hole_count INTEGER NOT NULL DEFAULT 18,
  status TEXT NOT NULL CHECK(status IN ('active','finished')),
  thru INTEGER NOT NULL DEFAULT 0,
  total_strokes INTEGER NOT NULL DEFAULT 0,
  total_par INTEGER NOT NULL DEFAULT 0,
  to_par INTEGER NOT NULL DEFAULT 0,
  scores_json TEXT NOT NULL DEFAULT '[]',
  last_event_text TEXT,
  started_at TEXT NOT NULL,
  ended_at TEXT,
  updated_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_live_rounds_user_status ON live_rounds(user_id, status, updated_at);

CREATE TABLE IF NOT EXISTS round_events (
  id TEXT PRIMARY KEY,
  round_id TEXT NOT NULL REFERENCES live_rounds(id) ON DELETE CASCADE,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  kind TEXT NOT NULL,
  hole INTEGER,
  strokes INTEGER,
  par INTEGER,
  to_par INTEGER,
  summary TEXT NOT NULL,
  created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_round_events_user_created ON round_events(user_id, created_at);

CREATE TABLE IF NOT EXISTS clips (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  round_id TEXT,
  r2_key TEXT NOT NULL,
  content_type TEXT NOT NULL DEFAULT 'video/mp4',
  size_bytes INTEGER NOT NULL,
  caption TEXT NOT NULL DEFAULT '',
  course_name TEXT,
  hole INTEGER,
  club TEXT,
  highlight_tag TEXT NOT NULL DEFAULT 'great_shot',
  created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_clips_user_created ON clips(user_id, created_at);

CREATE TABLE IF NOT EXISTS clip_likes (
  clip_id TEXT NOT NULL REFERENCES clips(id) ON DELETE CASCADE,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at TEXT NOT NULL,
  PRIMARY KEY(clip_id, user_id)
);

CREATE TABLE IF NOT EXISTS reports (
  id TEXT PRIMARY KEY,
  reporter_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  target_user_id TEXT,
  target_clip_id TEXT,
  reason TEXT NOT NULL,
  created_at TEXT NOT NULL
);
