-- Remote glasses diagnostics reports (additive only).
CREATE TABLE IF NOT EXISTS diagnostics_reports (
  id TEXT PRIMARY KEY,
  install_id TEXT NOT NULL,
  user_id TEXT,
  handle TEXT,
  received_at TEXT NOT NULL,
  reason TEXT,
  app_version TEXT,
  app_build TEXT,
  device_model TEXT,
  ios_version TEXT,
  glasses_state TEXT,
  session_state TEXT,
  input_attach_status TEXT,
  note TEXT,
  event_count INTEGER NOT NULL DEFAULT 0,
  payload_json TEXT NOT NULL,
  size_bytes INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS idx_diagnostics_received ON diagnostics_reports(received_at);
CREATE INDEX IF NOT EXISTS idx_diagnostics_install ON diagnostics_reports(install_id, received_at);
CREATE INDEX IF NOT EXISTS idx_diagnostics_handle ON diagnostics_reports(handle, received_at);

CREATE TRIGGER IF NOT EXISTS delete_user_diagnostics
BEFORE DELETE ON users
BEGIN
  DELETE FROM diagnostics_reports WHERE user_id = OLD.id;
END;
