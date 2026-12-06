-- 轻数（OpenNutriTracker）云端同步 D1 数据库表结构
-- 用于：增量多设备双向合并、全量快照版本历史、结伴今日饮食共享

CREATE TABLE IF NOT EXISTS sync_accounts (
  account_id TEXT PRIMARY KEY,
  secret_hash TEXT NOT NULL,
  salt TEXT NOT NULL,
  partner_share_code TEXT NOT NULL,
  last_revision INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS sync_records (
  account_id TEXT NOT NULL,
  collection TEXT NOT NULL,
  record_id TEXT NOT NULL,
  payload TEXT NOT NULL,
  updated_at INTEGER NOT NULL,
  deleted INTEGER NOT NULL DEFAULT 0,
  device_id TEXT NOT NULL DEFAULT '',
  revision INTEGER NOT NULL,
  PRIMARY KEY (account_id, collection, record_id)
);

CREATE INDEX IF NOT EXISTS idx_sync_records_rev
  ON sync_records (account_id, revision);

CREATE TABLE IF NOT EXISTS sync_snapshots (
  id TEXT PRIMARY KEY,
  account_id TEXT NOT NULL,
  label TEXT NOT NULL DEFAULT '',
  app_version TEXT NOT NULL DEFAULT '',
  device_id TEXT NOT NULL DEFAULT '',
  size_bytes INTEGER NOT NULL DEFAULT 0,
  payload_b64 TEXT NOT NULL,
  created_at INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_sync_snapshots_acc
  ON sync_snapshots (account_id, created_at DESC);

CREATE TABLE IF NOT EXISTS today_snapshots (
  account_id TEXT PRIMARY KEY,
  display_name TEXT NOT NULL DEFAULT '',
  date_key TEXT NOT NULL DEFAULT '',
  payload TEXT NOT NULL,
  updated_at INTEGER NOT NULL
);
