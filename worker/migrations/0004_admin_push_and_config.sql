CREATE TABLE IF NOT EXISTS admin_push_requests (
  request_id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at TEXT NOT NULL,
  result_json TEXT
);
CREATE TABLE IF NOT EXISTS app_config (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  min_build INTEGER NOT NULL,
  testflight_url TEXT NOT NULL,
  updated_at TEXT NOT NULL
);
