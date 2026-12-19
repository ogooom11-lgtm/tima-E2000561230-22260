-- License server only. No customer financial data.
CREATE TABLE devices (
  id TEXT PRIMARY KEY,
  first_seen INTEGER NOT NULL,
  last_seen INTEGER NOT NULL
);
CREATE TABLE trials (
  device_id TEXT PRIMARY KEY REFERENCES devices(id),
  started_at INTEGER NOT NULL,
  expires_at INTEGER NOT NULL CHECK(expires_at = started_at + 604800)
);
CREATE TABLE licenses (
  id TEXT PRIMARY KEY,
  key_digest TEXT NOT NULL UNIQUE,
  key_hint TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  blocked INTEGER NOT NULL DEFAULT 0 CHECK(blocked IN (0,1)),
  device_id TEXT REFERENCES devices(id),
  activated_at INTEGER,
  CHECK((device_id IS NULL) = (activated_at IS NULL))
);
CREATE TABLE activation_requests (
  id TEXT PRIMARY KEY,
  license_id TEXT NOT NULL REFERENCES licenses(id),
  device_id TEXT NOT NULL REFERENCES devices(id),
  challenge TEXT NOT NULL UNIQUE,
  poll_secret_digest TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  expires_at INTEGER NOT NULL CHECK(expires_at = created_at + 60),
  status TEXT NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','approved','rejected','expired')),
  decided_at INTEGER,
  decided_by TEXT,
  telegram_message_id TEXT
);
CREATE UNIQUE INDEX one_pending_per_license ON activation_requests(license_id) WHERE status = 'pending';
CREATE TABLE license_certificates (
  license_id TEXT PRIMARY KEY REFERENCES licenses(id),
  request_id TEXT NOT NULL UNIQUE REFERENCES activation_requests(id),
  device_id TEXT NOT NULL REFERENCES devices(id),
  payload TEXT NOT NULL,
  signature TEXT NOT NULL,
  issued_at INTEGER NOT NULL
);
CREATE TABLE audit_logs (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  event TEXT NOT NULL,
  request_id TEXT,
  license_id TEXT,
  actor TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  detail TEXT
);
CREATE INDEX audit_time ON audit_logs(created_at);
