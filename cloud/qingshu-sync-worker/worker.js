/**
 * 轻数（OpenNutriTracker）云端同步 Cloudflare Worker（D1 驱动）
 *
 * 支持：
 * 1. 账号空间注册/登录（PBKDF2-SHA256 口令哈希 + HMAC-SHA256 签名令牌）
 * 2. 多设备全量数据增量双向同步（基于 revision 拉取 + updatedAt LWW 合并）
 * 3. 全量加密压缩快照备份、历史版本列表与一键恢复（每账号自动保留最近 10 份）
 * 4. 结伴今日饮食快照推送与共享码只读拉取
 */

const TOKEN_TTL_MS = 30 * 24 * 60 * 60 * 1000; // 30 天
const MAX_SNAPSHOTS_PER_ACCOUNT = 10;
const MAX_PUSH_BATCH = 500;
const MAX_PULL_LIMIT = 500;
const MAX_SNAPSHOT_B64_LEN = 12 * 1024 * 1024; // ~9MB 压缩包

const ALLOWED_COLLECTIONS = new Set([
  'intake',
  'activity',
  'tracked_day',
  'weight_log',
  'water_intake',
  'fasting',
  'recipe',
  'custom_meal',
  'activity_template',
  'favourite_meal',
  'custom_food',
  'supply',
  'meta',
]);

const CORS_HEADERS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'GET, POST, PUT, DELETE, OPTIONS',
  'Access-Control-Allow-Headers': 'Authorization, Content-Type',
};

function jsonResponse(data, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: {
      'Content-Type': 'application/json; charset=utf-8',
      'Cache-Control': 'no-store',
      ...CORS_HEADERS,
    },
  });
}

function errorResponse(message, status = 400, code = 'BAD_REQUEST') {
  return jsonResponse({ ok: false, error: message, code }, status);
}

function toHex(bytes) {
  return Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join('');
}

function fromHex(hex) {
  const out = new Uint8Array(hex.length / 2);
  for (let i = 0; i < out.length; i++) {
    out[i] = parseInt(hex.slice(i * 2, i * 2 + 2), 16);
  }
  return out;
}

function toBase64Url(bytes) {
  let binary = '';
  for (let i = 0; i < bytes.length; i++) {
    binary += String.fromCharCode(bytes[i]);
  }
  return btoa(binary).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/g, '');
}

function fromBase64Url(str) {
  const padded = str.replace(/-/g, '+').replace(/_/g, '/') +
    '==='.slice((str.length + 3) % 4);
  const binary = atob(padded);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) {
    bytes[i] = binary.charCodeAt(i);
  }
  return bytes;
}

function constantTimeEqual(a, b) {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff === 0;
}

function constantTimeEqualString(a, b) {
  const enc = new TextEncoder();
  return constantTimeEqual(enc.encode(String(a)), enc.encode(String(b)));
}

function generateShareCode() {
  const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  const rand = new Uint8Array(6);
  crypto.getRandomValues(rand);
  let out = '';
  for (let i = 0; i < rand.length; i++) {
    out += alphabet[rand[i] % alphabet.length];
  }
  return out;
}

async function hashPassphrase(passphrase, saltHex) {
  const enc = new TextEncoder();
  const keyMaterial = await crypto.subtle.importKey(
    'raw',
    enc.encode(passphrase),
    'PBKDF2',
    false,
    ['deriveBits']
  );
  const bits = await crypto.subtle.deriveBits(
    {
      name: 'PBKDF2',
      salt: fromHex(saltHex),
      iterations: 100000,
      hash: 'SHA-256',
    },
    keyMaterial,
    256
  );
  return toHex(new Uint8Array(bits));
}

async function getHmacKey(secret) {
  return crypto.subtle.importKey(
    'raw',
    new TextEncoder().encode(secret),
    { name: 'HMAC', hash: 'SHA-256' },
    false,
    ['sign', 'verify']
  );
}

async function issueToken(accountId, secret) {
  const payload = {
    sub: accountId,
    iat: Date.now(),
    exp: Date.now() + TOKEN_TTL_MS,
  };
  const payloadB64 = toBase64Url(new TextEncoder().encode(JSON.stringify(payload)));
  const key = await getHmacKey(secret);
  const sig = await crypto.subtle.sign('HMAC', key, new TextEncoder().encode(payloadB64));
  return `${payloadB64}.${toBase64Url(new Uint8Array(sig))}`;
}

async function verifyToken(authHeader, secret) {
  if (!authHeader || !authHeader.startsWith('Bearer ')) return null;
  const token = authHeader.slice(7).trim();
  const parts = token.split('.');
  if (parts.length !== 2) return null;
  const [payloadB64, sigB64] = parts;
  try {
    const key = await getHmacKey(secret);
    const expectedSig = new Uint8Array(
      await crypto.subtle.sign('HMAC', key, new TextEncoder().encode(payloadB64))
    );
    const actualSig = fromBase64Url(sigB64);
    if (!constantTimeEqual(expectedSig, actualSig)) return null;
    const payload = JSON.parse(new TextDecoder().decode(fromBase64Url(payloadB64)));
    if (!payload || typeof payload.sub !== 'string' || typeof payload.exp !== 'number') {
      return null;
    }
    if (Date.now() > payload.exp) return null;
    return payload.sub;
  } catch {
    return null;
  }
}

function normalizeAccountId(raw) {
  return String(raw ?? '').trim().toLowerCase();
}

function isValidAccountId(id) {
  return id.length >= 2 && id.length <= 48 && /^[a-z0-9_\-\u4e00-\u9fa5]+$/.test(id);
}

async function readJsonBody(request) {
  try {
    const data = await request.json();
    if (data && typeof data === 'object') return data;
    return null;
  } catch {
    return null;
  }
}

async function handleAuthSession(request, env) {
  const body = await readJsonBody(request);
  if (!body) return errorResponse('请求体必须为 JSON');

  const accountId = normalizeAccountId(body.accountId);
  const passphrase = String(body.passphrase ?? '');
  const createIfMissing = body.createIfMissing !== false;

  if (!isValidAccountId(accountId)) {
    return errorResponse('账号空间名需为 2-48 位字母、数字、中文、下划线或短横线');
  }
  if (passphrase.length < 6 || passphrase.length > 128) {
    return errorResponse('同步口令长度需在 6-128 位之间');
  }

  const now = Date.now();
  const existing = await env.DB.prepare(
    'SELECT account_id, secret_hash, salt, partner_share_code, last_revision FROM sync_accounts WHERE account_id = ?'
  )
    .bind(accountId)
    .first();

  if (!existing) {
    if (!createIfMissing) {
      return errorResponse('账号不存在', 404, 'ACCOUNT_NOT_FOUND');
    }
    const saltBytes = new Uint8Array(16);
    crypto.getRandomValues(saltBytes);
    const saltHex = toHex(saltBytes);
    const secretHash = await hashPassphrase(passphrase, saltHex);
    const shareCode = generateShareCode();

    await env.DB.prepare(
      `INSERT INTO sync_accounts
        (account_id, secret_hash, salt, partner_share_code, last_revision, created_at, updated_at)
       VALUES (?, ?, ?, ?, 0, ?, ?)`
    )
      .bind(accountId, secretHash, saltHex, shareCode, now, now)
      .run();

    const token = await issueToken(accountId, env.TOKEN_SIGNING_SECRET);
    return jsonResponse({
      ok: true,
      isNew: true,
      accountId,
      token,
      partnerShareCode: shareCode,
      lastRevision: 0,
      serverTime: now,
    });
  }

  const computedHash = await hashPassphrase(passphrase, existing.salt);
  if (!constantTimeEqualString(computedHash, existing.secret_hash)) {
    return errorResponse('同步口令不正确，请检查后重试', 401, 'INVALID_PASSPHRASE');
  }

  const token = await issueToken(accountId, env.TOKEN_SIGNING_SECRET);
  return jsonResponse({
    ok: true,
    isNew: false,
    accountId: existing.account_id,
    token,
    partnerShareCode: existing.partner_share_code,
    lastRevision: existing.last_revision,
    serverTime: now,
  });
}

async function handleStatus(accountId, env) {
  const acc = await env.DB.prepare(
    'SELECT account_id, partner_share_code, last_revision, updated_at FROM sync_accounts WHERE account_id = ?'
  )
    .bind(accountId)
    .first();
  if (!acc) return errorResponse('账号不存在', 404, 'ACCOUNT_NOT_FOUND');

  const recCountRow = await env.DB.prepare(
    'SELECT COUNT(*) AS cnt FROM sync_records WHERE account_id = ? AND deleted = 0'
  )
    .bind(accountId)
    .first();
  const snapCountRow = await env.DB.prepare(
    'SELECT COUNT(*) AS cnt FROM sync_snapshots WHERE account_id = ?'
  )
    .bind(accountId)
    .first();
  const todayRow = await env.DB.prepare(
    'SELECT date_key, updated_at FROM today_snapshots WHERE account_id = ?'
  )
    .bind(accountId)
    .first();

  return jsonResponse({
    ok: true,
    accountId: acc.account_id,
    partnerShareCode: acc.partner_share_code,
    lastRevision: acc.last_revision,
    recordCount: recCountRow?.cnt ?? 0,
    snapshotCount: snapCountRow?.cnt ?? 0,
    todaySnapshotUpdatedAt: todayRow?.updated_at ?? null,
    serverTime: Date.now(),
  });
}

async function handleSyncPush(request, accountId, env) {
  const body = await readJsonBody(request);
  if (!body || !Array.isArray(body.changes)) {
    return errorResponse('缺少 changes 数组');
  }
  const changes = body.changes;
  const deviceId = String(body.deviceId ?? '').slice(0, 64);

  if (changes.length > MAX_PUSH_BATCH) {
    return errorResponse(`单次推送最多 ${MAX_PUSH_BATCH} 条记录，请分批上传`);
  }

  const acc = await env.DB.prepare(
    'SELECT last_revision FROM sync_accounts WHERE account_id = ?'
  )
    .bind(accountId)
    .first();
  if (!acc) return errorResponse('账号不存在', 404, 'ACCOUNT_NOT_FOUND');

  if (changes.length === 0) {
    return jsonResponse({
      ok: true,
      revision: acc.last_revision,
      applied: 0,
      skipped: 0,
      serverTime: Date.now(),
    });
  }

  // 先校验并规范化
  const normalized = [];
  for (const item of changes) {
    if (!item || typeof item !== 'object') continue;
    const collection = String(item.collection ?? '').trim();
    const recordId = String(item.recordId ?? '').trim();
    if (!ALLOWED_COLLECTIONS.has(collection) || !recordId || recordId.length > 160) {
      continue;
    }
    const updatedAt = Number.isFinite(Number(item.updatedAt))
      ? Math.trunc(Number(item.updatedAt))
      : Date.now();
    const deleted = item.deleted ? 1 : 0;
    const payload =
      typeof item.payload === 'string'
        ? item.payload
        : JSON.stringify(item.payload ?? {});
    normalized.push({ collection, recordId, payload, updatedAt, deleted });
  }

  if (normalized.length === 0) {
    return jsonResponse({
      ok: true,
      revision: acc.last_revision,
      applied: 0,
      skipped: 0,
      serverTime: Date.now(),
    });
  }

  // 批量查询当前账号已有同 collection+record_id 的 updated_at，做 LWW 冲突判断
  const existingMap = new Map();
  const selectStmts = normalized.map((c) =>
    env.DB.prepare(
      'SELECT collection, record_id, updated_at FROM sync_records WHERE account_id = ? AND collection = ? AND record_id = ?'
    ).bind(accountId, c.collection, c.recordId)
  );
  const selectResults = await env.DB.batch(selectStmts);
  for (const res of selectResults) {
    const row = res.results?.[0];
    if (row) {
      existingMap.set(`${row.collection}::${row.record_id}`, Number(row.updated_at));
    }
  }

  const nextRevision = Number(acc.last_revision) + 1;
  const writeStmts = [];
  let applied = 0;
  let skipped = 0;

  for (const c of normalized) {
    const key = `${c.collection}::${c.recordId}`;
    const prevUpdatedAt = existingMap.get(key);
    if (prevUpdatedAt !== undefined && c.updatedAt < prevUpdatedAt) {
      skipped++;
      continue;
    }
    writeStmts.push(
      env.DB.prepare(
        `INSERT INTO sync_records
          (account_id, collection, record_id, payload, updated_at, deleted, device_id, revision)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?)
         ON CONFLICT(account_id, collection, record_id) DO UPDATE SET
           payload = excluded.payload,
           updated_at = excluded.updated_at,
           deleted = excluded.deleted,
           device_id = excluded.device_id,
           revision = excluded.revision`
      ).bind(
        accountId,
        c.collection,
        c.recordId,
        c.payload,
        c.updatedAt,
        c.deleted,
        deviceId,
        nextRevision
      )
    );
    applied++;
  }

  const now = Date.now();
  let finalRevision = Number(acc.last_revision);
  if (applied > 0) {
    writeStmts.push(
      env.DB.prepare(
        'UPDATE sync_accounts SET last_revision = ?, updated_at = ? WHERE account_id = ?'
      ).bind(nextRevision, now, accountId)
    );
    await env.DB.batch(writeStmts);
    finalRevision = nextRevision;
  }

  return jsonResponse({
    ok: true,
    revision: finalRevision,
    applied,
    skipped,
    serverTime: now,
  });
}

async function handleSyncPull(url, accountId, env) {
  const since = Math.max(0, Number.parseInt(url.searchParams.get('since') || '0', 10) || 0);
  const limit = Math.min(
    MAX_PULL_LIMIT,
    Math.max(1, Number.parseInt(url.searchParams.get('limit') || '300', 10) || 300)
  );

  const acc = await env.DB.prepare(
    'SELECT last_revision FROM sync_accounts WHERE account_id = ?'
  )
    .bind(accountId)
    .first();
  if (!acc) return errorResponse('账号不存在', 404, 'ACCOUNT_NOT_FOUND');

  const res = await env.DB.prepare(
    `SELECT collection, record_id, payload, updated_at, deleted, device_id, revision
     FROM sync_records
     WHERE account_id = ? AND revision > ?
     ORDER BY revision ASC, collection ASC, record_id ASC
     LIMIT ?`
  )
    .bind(accountId, since, limit + 1)
    .all();

  const rows = res.results || [];
  const hasMore = rows.length > limit;
  const page = hasMore ? rows.slice(0, limit) : rows;
  const pageMaxRev =
    page.length > 0 ? Number(page[page.length - 1].revision) : Number(acc.last_revision);

  return jsonResponse({
    ok: true,
    records: page.map((r) => ({
      collection: r.collection,
      recordId: r.record_id,
      payload: r.payload,
      updatedAt: Number(r.updated_at),
      deleted: Number(r.deleted) === 1,
      deviceId: r.device_id,
      revision: Number(r.revision),
    })),
    cursorRevision: hasMore ? pageMaxRev : Number(acc.last_revision),
    lastRevision: Number(acc.last_revision),
    hasMore,
    serverTime: Date.now(),
  });
}

async function handleUploadSnapshot(request, accountId, env) {
  const body = await readJsonBody(request);
  if (!body || typeof body.payloadB64 !== 'string' || body.payloadB64.length === 0) {
    return errorResponse('缺少快照内容 payloadB64');
  }
  if (body.payloadB64.length > MAX_SNAPSHOT_B64_LEN) {
    return errorResponse('快照体积超出限制（最大约 9MB）', 413, 'PAYLOAD_TOO_LARGE');
  }

  const id = crypto.randomUUID();
  const now = Date.now();
  const label = String(body.label ?? '手动全量快照').slice(0, 80);
  const appVersion = String(body.appVersion ?? '').slice(0, 40);
  const deviceId = String(body.deviceId ?? '').slice(0, 64);
  const sizeBytes = Number.isFinite(Number(body.sizeBytes))
    ? Math.max(0, Math.trunc(Number(body.sizeBytes)))
    : Math.floor((body.payloadB64.length * 3) / 4);

  await env.DB.prepare(
    `INSERT INTO sync_snapshots
      (id, account_id, label, app_version, device_id, size_bytes, payload_b64, created_at)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?)`
  )
    .bind(id, accountId, label, appVersion, deviceId, sizeBytes, body.payloadB64, now)
    .run();

  // 自动清理超出上限的旧快照
  await env.DB.prepare(
    `DELETE FROM sync_snapshots
     WHERE account_id = ?
       AND id NOT IN (
         SELECT id FROM sync_snapshots
         WHERE account_id = ?
         ORDER BY created_at DESC
         LIMIT ?
       )`
  )
    .bind(accountId, accountId, MAX_SNAPSHOTS_PER_ACCOUNT)
    .run();

  return jsonResponse({
    ok: true,
    id,
    label,
    sizeBytes,
    createdAt: now,
  });
}

async function handleListSnapshots(accountId, env) {
  const res = await env.DB.prepare(
    `SELECT id, label, app_version, device_id, size_bytes, created_at
     FROM sync_snapshots
     WHERE account_id = ?
     ORDER BY created_at DESC
     LIMIT ?`
  )
    .bind(accountId, MAX_SNAPSHOTS_PER_ACCOUNT)
    .all();

  return jsonResponse({
    ok: true,
    snapshots: (res.results || []).map((s) => ({
      id: s.id,
      label: s.label,
      appVersion: s.app_version,
      deviceId: s.device_id,
      sizeBytes: Number(s.size_bytes),
      createdAt: Number(s.created_at),
    })),
  });
}

async function handleGetSnapshot(snapshotId, accountId, env) {
  const row = await env.DB.prepare(
    `SELECT id, label, app_version, device_id, size_bytes, payload_b64, created_at
     FROM sync_snapshots
     WHERE id = ? AND account_id = ?`
  )
    .bind(snapshotId, accountId)
    .first();

  if (!row) return errorResponse('未找到指定快照', 404, 'SNAPSHOT_NOT_FOUND');

  return jsonResponse({
    ok: true,
    id: row.id,
    label: row.label,
    appVersion: row.app_version,
    deviceId: row.device_id,
    sizeBytes: Number(row.size_bytes),
    payloadB64: row.payload_b64,
    createdAt: Number(row.created_at),
  });
}

async function handleDeleteSnapshot(snapshotId, accountId, env) {
  await env.DB.prepare(
    'DELETE FROM sync_snapshots WHERE id = ? AND account_id = ?'
  )
    .bind(snapshotId, accountId)
    .run();
  return jsonResponse({ ok: true });
}

async function handlePutTodaySnapshot(request, accountId, env) {
  const body = await readJsonBody(request);
  if (!body || body.payload === undefined) {
    return errorResponse('缺少今日饮食快照 payload');
  }
  const now = Date.now();
  const displayName = String(body.displayName ?? accountId).slice(0, 64);
  const dateKey = String(body.dateKey ?? '').slice(0, 20);
  const payloadStr =
    typeof body.payload === 'string' ? body.payload : JSON.stringify(body.payload);

  await env.DB.prepare(
    `INSERT INTO today_snapshots (account_id, display_name, date_key, payload, updated_at)
     VALUES (?, ?, ?, ?, ?)
     ON CONFLICT(account_id) DO UPDATE SET
       display_name = excluded.display_name,
       date_key = excluded.date_key,
       payload = excluded.payload,
       updated_at = excluded.updated_at`
  )
    .bind(accountId, displayName, dateKey, payloadStr, now)
    .run();

  return jsonResponse({ ok: true, updatedAt: now });
}

async function handleGetPartnerTodaySnapshot(url, env) {
  const partnerAccount = normalizeAccountId(url.searchParams.get('account'));
  const shareCode = String(url.searchParams.get('code') ?? '').trim().toUpperCase();

  if (!isValidAccountId(partnerAccount) || shareCode.length < 4) {
    return errorResponse('请提供结伴对象的账号空间名与共享码');
  }

  const acc = await env.DB.prepare(
    'SELECT account_id, partner_share_code FROM sync_accounts WHERE account_id = ?'
  )
    .bind(partnerAccount)
    .first();
  if (!acc) {
    return errorResponse('未找到结伴对象的云端空间', 404, 'PARTNER_NOT_FOUND');
  }
  if (!constantTimeEqualString(acc.partner_share_code, shareCode)) {
    return errorResponse('结伴共享码不正确', 403, 'INVALID_SHARE_CODE');
  }

  const row = await env.DB.prepare(
    'SELECT account_id, display_name, date_key, payload, updated_at FROM today_snapshots WHERE account_id = ?'
  )
    .bind(partnerAccount)
    .first();
  if (!row) {
    return errorResponse(
      '结伴对象暂未上传今日饮食快照，请让 TA 同步一次',
      404,
      'TODAY_SNAPSHOT_NOT_FOUND'
    );
  }

  let parsedPayload = row.payload;
  try {
    parsedPayload = JSON.parse(row.payload);
  } catch {
    // 保持原始字符串
  }

  return jsonResponse({
    ok: true,
    accountId: row.account_id,
    displayName: row.display_name,
    dateKey: row.date_key,
    payload: parsedPayload,
    updatedAt: Number(row.updated_at),
  });
}

async function handleRotateShareCode(accountId, env) {
  const newCode = generateShareCode();
  const now = Date.now();
  await env.DB.prepare(
    'UPDATE sync_accounts SET partner_share_code = ?, updated_at = ? WHERE account_id = ?'
  )
    .bind(newCode, now, accountId)
    .run();
  return jsonResponse({ ok: true, partnerShareCode: newCode });
}

export default {
  async fetch(request, env) {
    if (request.method === 'OPTIONS') {
      return new Response(null, { status: 204, headers: CORS_HEADERS });
    }

    const url = new URL(request.url);
    const path = url.pathname.replace(/\/+$/, '') || '/';

    try {
      if (request.method === 'GET' && (path === '/' || path === '/health')) {
        return jsonResponse({
          ok: true,
          service: 'qingshu-sync',
          version: '1.0.0',
          now: Date.now(),
        });
      }

      if (!env.TOKEN_SIGNING_SECRET) {
        return errorResponse('服务端未配置签名密钥', 500, 'SERVER_MISCONFIGURED');
      }

      if (request.method === 'POST' && path === '/v1/auth/session') {
        return await handleAuthSession(request, env);
      }

      // 其余接口均需 Bearer Token 鉴权
      const accountId = await verifyToken(
        request.headers.get('Authorization'),
        env.TOKEN_SIGNING_SECRET
      );
      if (!accountId) {
        return errorResponse('登录态已失效，请重新验证同步口令', 401, 'UNAUTHORIZED');
      }

      if (request.method === 'GET' && path === '/v1/status') {
        return await handleStatus(accountId, env);
      }
      if (request.method === 'POST' && path === '/v1/sync/push') {
        return await handleSyncPush(request, accountId, env);
      }
      if (request.method === 'GET' && path === '/v1/sync/pull') {
        return await handleSyncPull(url, accountId, env);
      }
      if (request.method === 'POST' && path === '/v1/snapshots') {
        return await handleUploadSnapshot(request, accountId, env);
      }
      if (request.method === 'GET' && path === '/v1/snapshots') {
        return await handleListSnapshots(accountId, env);
      }
      if (path.startsWith('/v1/snapshots/')) {
        const snapId = decodeURIComponent(path.slice('/v1/snapshots/'.length));
        if (request.method === 'GET') {
          return await handleGetSnapshot(snapId, accountId, env);
        }
        if (request.method === 'DELETE') {
          return await handleDeleteSnapshot(snapId, accountId, env);
        }
      }
      if (request.method === 'PUT' && path === '/v1/partner/today') {
        return await handlePutTodaySnapshot(request, accountId, env);
      }
      if (request.method === 'GET' && path === '/v1/partner/today') {
        return await handleGetPartnerTodaySnapshot(url, env);
      }
      if (request.method === 'POST' && path === '/v1/partner/rotate-code') {
        return await handleRotateShareCode(accountId, env);
      }

      return errorResponse('接口不存在', 404, 'NOT_FOUND');
    } catch (err) {
      console.error(JSON.stringify({ event: 'worker_error', path, error: String(err) }));
      return errorResponse('云端服务处理异常，请稍后重试', 500, 'INTERNAL_ERROR');
    }
  },
};
