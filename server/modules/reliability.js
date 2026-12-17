// Reliability: file storage for blobs, error log, watchdog, login devices,
// admin 2FA (TOTP) and "log out everywhere" via a token version.
const crypto = require('crypto');
const fs = require('fs');
const path = require('path');
const os = require('os');
const { J, parse, today, nowIso, audit, ensureTable, ensureColumn } = require('./util');

function db() { return require('../db').db; }

const DATA_DIR = () => process.env.YASH_DATA_DIR || path.join(process.env.HOME || os.homedir(), 'yashclinic-data');
const FILES_DIR = () => path.join(DATA_DIR(), 'files');

let ready = false;
function init() {
  if (ready) return;
  const d = db();
  ['token_version', 'totp_enabled', 'totp_secret', 'totp_recovery', 'pan', 'device_id', 'last_login_at'].forEach((c) => ensureColumn(d, 'users', c, /version|enabled/.test(c) ? 'INTEGER DEFAULT 0' : 'TEXT'));
  ensureTable(d, 'login_devices', `(id INTEGER PRIMARY KEY AUTOINCREMENT, user_id INTEGER, device_id TEXT, label TEXT,
    ip TEXT, user_agent TEXT, first_seen TEXT, last_seen TEXT, logins INTEGER DEFAULT 1)`);
  ensureTable(d, 'error_log', `(id INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT, message TEXT, detail TEXT, path TEXT,
    method TEXT, user_id INTEGER, created_at TEXT DEFAULT CURRENT_TIMESTAMP)`);
  ensureTable(d, 'stored_files', `(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT UNIQUE, mime TEXT, bytes INTEGER,
    sha256 TEXT, created_at TEXT DEFAULT CURRENT_TIMESTAMP)`);
  try { fs.mkdirSync(FILES_DIR(), { recursive: true }); } catch (_) {}
  ready = true;
}

// ---- blob storage: keep big base64 out of the database ----------------------
function putBase64(dataUrl, hintMime) {
  init();
  const m = String(dataUrl || '').match(/^data:([^;]+);base64,(.*)$/);
  const mime = (m && m[1]) || hintMime || 'application/octet-stream';
  const b64 = m ? m[2] : String(dataUrl || '');
  const buf = Buffer.from(b64, 'base64');
  const sha = crypto.createHash('sha256').update(buf).digest('hex');
  const ext = mime.includes('pdf') ? 'pdf' : mime.includes('png') ? 'png' : mime.includes('jpeg') || mime.includes('jpg') ? 'jpg' : mime.includes('webp') ? 'webp' : 'bin';
  const name = `${sha.slice(0, 32)}.${ext}`;
  const file = path.join(FILES_DIR(), name);
  if (!fs.existsSync(file)) fs.writeFileSync(file, buf);
  try {
    db().prepare('INSERT OR IGNORE INTO stored_files(name,mime,bytes,sha256) VALUES(?,?,?,?)').run(name, mime, buf.length, sha);
  } catch (_) {}
  return { uri: `file:${name}`, bytes: buf.length, mime, sha256: sha };
}
function getFile(uri) {
  init();
  const name = String(uri || '').replace(/^file:/, '');
  const file = path.join(FILES_DIR(), name);
  if (!fs.existsSync(file)) return null;
  const row = db().prepare('SELECT * FROM stored_files WHERE name=?').get(name) || {};
  return { buf: fs.readFileSync(file), mime: row.mime || 'application/octet-stream' };
}
// Encrypted payloads (prescription scans) written to disk instead of the DB.
function putEncryptedString(str) {
  init();
  const sha = crypto.createHash('sha256').update(String(str)).digest('hex');
  const name = `${sha.slice(0, 32)}.enc`;
  const file = path.join(FILES_DIR(), name);
  if (!fs.existsSync(file)) fs.writeFileSync(file, String(str));
  try { db().prepare('INSERT OR IGNORE INTO stored_files(name,mime,bytes,sha256) VALUES(?,?,?,?)').run(name, 'application/octet-stream+enc', Buffer.byteLength(String(str)), sha); } catch (_) {}
  return { uri: `file:${name}`, bytes: Buffer.byteLength(String(str)) };
}
function getEncryptedString(uri) {
  init();
  const name = String(uri || '').replace(/^file:/, '');
  const file = path.join(FILES_DIR(), name);
  return fs.existsSync(file) ? fs.readFileSync(file, 'utf8') : null;
}

function storageStats() {
  init();
  const d = db();
  const files = d.prepare('SELECT COUNT(*) n, COALESCE(SUM(bytes),0) b FROM stored_files').get();
  const blobs = d.prepare("SELECT COUNT(*) n, COALESCE(SUM(length(content)),0) b FROM documents WHERE content LIKE 'data:%'").get();
  let rx = { n: 0, b: 0 };
  try { rx = d.prepare("SELECT COUNT(*) n, COALESCE(SUM(length(file)),0) b FROM prescription_files WHERE file NOT LIKE 'file:%'").get(); } catch (_) {}
  const dbSize = (() => { try { return fs.statSync(require('../db').dbFile).size; } catch { return 0; } })();
  return { dir: FILES_DIR(), files: files.n, file_bytes: files.b, legacy_blobs: blobs.n + rx.n, legacy_bytes: blobs.b + rx.b, db_bytes: dbSize };
}
function migrateBlobs(limit = 200) {
  init();
  const d = db();
  // prescription scans first: they are the biggest rows in the database
  let rxMoved = 0; let rxBytes = 0;
  try {
    const rxRows = d.prepare("SELECT id, file FROM prescription_files WHERE file NOT LIKE 'file:%' AND length(file) > 2000 LIMIT ?").all(limit);
    rxRows.forEach((r) => {
      try { const put = putEncryptedString(r.file); d.prepare('UPDATE prescription_files SET file=? WHERE id=?').run(put.uri, r.id); rxMoved += 1; rxBytes += put.bytes; } catch (_) {}
    });
  } catch (_) {}
  const rows = d.prepare("SELECT id, content FROM documents WHERE content LIKE 'data:%' LIMIT ?").all(limit);
  let moved = 0; let bytes = 0;
  rows.forEach((r) => {
    try {
      const put = putBase64(r.content);
      d.prepare('UPDATE documents SET content=? WHERE id=?').run(put.uri, r.id);
      moved += 1; bytes += put.bytes;
    } catch (_) {}
  });
  return { moved: moved + rxMoved, bytes: bytes + rxBytes, rx_moved: rxMoved, remaining: d.prepare("SELECT COUNT(*) n FROM documents WHERE content LIKE 'data:%'").get().n };
}

// ---- TOTP (RFC 6238) --------------------------------------------------------
const B32 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
function base32Encode(buf) {
  let bits = 0; let value = 0; let out = '';
  for (const b of buf) {
    value = (value << 8) | b; bits += 8;
    while (bits >= 5) { out += B32[(value >>> (bits - 5)) & 31]; bits -= 5; }
  }
  if (bits > 0) out += B32[(value << (5 - bits)) & 31];
  return out;
}
function base32Decode(str) {
  const clean = String(str).toUpperCase().replace(/[^A-Z2-7]/g, '');
  let bits = 0; let value = 0; const out = [];
  for (const ch of clean) {
    const idx = B32.indexOf(ch);
    if (idx < 0) continue;
    value = (value << 5) | idx; bits += 5;
    if (bits >= 8) { out.push((value >>> (bits - 8)) & 255); bits -= 8; }
  }
  return Buffer.from(out);
}
function totp(secret, at = Date.now(), step = 30, digits = 6) {
  const counter = Math.floor(at / 1000 / step);
  const buf = Buffer.alloc(8);
  buf.writeUInt32BE(Math.floor(counter / 4294967296), 0);
  buf.writeUInt32BE(counter % 4294967296, 4);
  const h = crypto.createHmac('sha1', base32Decode(secret)).update(buf).digest();
  const off = h[h.length - 1] & 15;
  const code = ((h.readUInt32BE(off) & 0x7fffffff) % Math.pow(10, digits));
  return String(code).padStart(digits, '0');
}
function totpVerify(secret, code, window = 1) {
  const c = String(code || '').replace(/\s/g, '');
  for (let w = -window; w <= window; w++) {
    if (totp(secret, Date.now() + w * 30000) === c) return true;
  }
  return false;
}

// ---- watchdog ---------------------------------------------------------------
async function watchdog({ quiet = false } = {}) {
  init();
  const d = db();
  const out = { at: nowIso(), checks: {}, alerts: [] };
  const t0 = Date.now();
  try { d.prepare('SELECT 1').get(); out.checks.db = 'ok'; } catch (e) { out.checks.db = 'fail'; out.alerts.push('Database read nahi ho rahi'); }
  out.checks.db_ms = Date.now() - t0;
  try {
    d.prepare("INSERT OR REPLACE INTO settings(key,value) VALUES('heartbeat',?)").run(nowIso());
    out.checks.write = 'ok';
  } catch (e) { out.checks.write = 'fail'; out.alerts.push('Database write fail'); }
  try {
    const st = fs.statfsSync(DATA_DIR());
    const freeGb = (st.bavail * st.bsize) / 1e9;
    out.checks.disk_free_gb = Math.round(freeGb * 10) / 10;
    if (freeGb < 1) out.alerts.push('Disk space 1 GB se kam hai');
  } catch (_) { out.checks.disk_free_gb = null; }
  const backups = d.prepare("SELECT COUNT(*) n FROM settings WHERE key='backup_last'").get().n;
  out.checks.backups_configured = backups > 0;
  try {
    const { listBackups } = require('./backup');
    const rows = listBackups();
    const newest = rows[0];
    out.checks.backups = rows.length;
    if (!newest) out.alerts.push('Ek bhi backup nahi hai');
    else {
      const ageH = (Date.now() - new Date(newest.created_at).getTime()) / 3600000;
      out.checks.backup_age_hours = Math.round(ageH * 10) / 10;
      if (ageH > 30) out.alerts.push('Last backup ' + Math.round(ageH) + ' ghante purana hai');
    }
  } catch (_) {}
  try {
    const stuck = d.prepare("SELECT COUNT(*) n FROM message_outbox WHERE status IN ('queued','retry') AND created_at < datetime('now','-2 hours')").get().n;
    out.checks.stuck_messages = stuck;
    if (stuck > 20) out.alerts.push(stuck + ' messages 2 ghante se atke hain');
  } catch (_) {}
  try {
    const errs = d.prepare("SELECT COUNT(*) n FROM error_log WHERE created_at > datetime('now','-1 hour')").get().n;
    out.checks.errors_last_hour = errs;
    if (errs > 10) out.alerts.push(errs + ' server errors pichhle 1 ghante mein');
  } catch (_) {}
  if (out.alerts.length && !quiet) {
    try {
      const MSG = require('./messaging');
      const owner = d.prepare("SELECT phone FROM users WHERE role='admin' AND active=1 ORDER BY id LIMIT 1").get();
      if (owner && owner.phone) MSG.queue({ channel: 'push', to: owner.phone, body: 'Yash Clinic monitor: ' + out.alerts.join(' • '), template: 'monitor' });
    } catch (_) {}
  }
  return out;
}

function logError(kind, err, req) {
  try {
    init();
    db().prepare('INSERT INTO error_log(kind,message,detail,path,method,user_id) VALUES(?,?,?,?,?,?)')
      .run(kind, String((err && err.message) || err).slice(0, 400), String((err && err.stack) || '').slice(0, 4000),
        req ? req.originalUrl : null, req ? req.method : null, (req && req.user && req.user.id) || null);
  } catch (_) {}
}

function errorHandler(err, req, res, next) {
  logError('express', err, req);
  if (res.headersSent) return next(err);
  res.status(500).json({ error: 'Server error', detail: String((err && err.message) || err).slice(0, 200) });
}

function mount(app, ctx) {
  const { auth, jwt, SECRET } = ctx;
  init();

  app.get('/api/monitor/status', auth(['admin']), async (req, res) => {
    init();
    const d = db();
    const hb = d.prepare("SELECT value FROM settings WHERE key='heartbeat'").get();
    res.json({ heartbeat: hb ? hb.value : null, errors: d.prepare('SELECT COUNT(*) n FROM error_log').get().n, last: await watchdog({ quiet: true }) });
  });
  app.post('/api/jobs/watchdog', async (req, res) => {
    const key = req.headers['x-cron-key'] || req.query.key;
    if (key !== (process.env.CRON_KEY || 'yash-cron') && !(req.headers.authorization || '').startsWith('Bearer ')) return res.status(401).json({ error: 'cron key chahiye' });
    res.json(await watchdog());
  });
  app.get('/api/security/errors', auth(['admin']), (req, res) => {
    init();
    res.json(db().prepare('SELECT * FROM error_log ORDER BY id DESC LIMIT 100').all());
  });
  app.delete('/api/security/errors', auth(['admin']), (req, res) => {
    init();
    db().exec('DELETE FROM error_log');
    res.json({ ok: true });
  });

  app.get('/api/admin/storage/stats', auth(['admin']), (req, res) => res.json(storageStats()));
  app.post('/api/admin/storage/migrate', auth(['admin']), (req, res) => {
    const r = migrateBlobs(Number((req.body || {}).limit) || 200);
    audit(req.user.id, 'storage-migrate', 'documents', null, J(r));
    res.json({ ok: true, ...r, stats: storageStats() });
  });
  app.get('/api/files/:name', auth(), (req, res) => {
    const f = getFile('file:' + path.basename(String(req.params.name)));
    if (!f) return res.status(404).json({ error: 'File nahi mili' });
    res.setHeader('content-type', f.mime);
    res.setHeader('cache-control', 'private, max-age=86400');
    res.send(f.buf);
  });

  // ---- devices + log out everywhere ----------------------------------------
  app.get('/api/security/devices', auth(['admin']), (req, res) => {
    init();
    res.json(db().prepare(`SELECT d.*, u.name, u.role FROM login_devices d JOIN users u ON u.id=d.user_id ORDER BY d.last_seen DESC LIMIT 200`).all());
  });
  app.post('/api/security/logout-all', auth(['admin']), (req, res) => {
    init();
    db().prepare('UPDATE users SET token_version=COALESCE(token_version,0)+1').run();
    audit(req.user.id, 'logout-all', 'users', null);
    res.json({ ok: true, note: 'Sabhi devices par dobara login karna padega' });
  });
  app.post('/api/security/devices/:id/forget', auth(['admin']), (req, res) => {
    init();
    db().prepare('DELETE FROM login_devices WHERE id=?').run(Number(req.params.id));
    res.json({ ok: true });
  });

  // ---- second factor: TOTP, which is free (no SMS, no paid service) ---------
  app.get('/api/security/2fa', auth(['admin']), (req, res) => {
    init();
    const u = db().prepare('SELECT totp_enabled, totp_secret FROM users WHERE id=?').get(req.user.id) || {};
    res.json({ enabled: !!u.totp_enabled, has_secret: !!u.totp_secret, cost: 'free', kind: 'totp' });
  });
  app.post('/api/security/2fa/setup', auth(['admin']), (req, res) => {
    init();
    const secret = base32Encode(crypto.randomBytes(20));
    db().prepare('UPDATE users SET totp_secret=?, totp_enabled=0 WHERE id=?').run(secret, req.user.id);
    const u = db().prepare('SELECT phone FROM users WHERE id=?').get(req.user.id);
    const otpauth = 'otpauth://totp/Yash%20Clinic:' + encodeURIComponent(u.phone || 'admin') + '?secret=' + secret + '&issuer=Yash%20Clinic&period=30&digits=6';
    res.json({ ok: true, secret, otpauth, note: 'Authenticator app mein add karein, phir code daal kar on karein. Isme koi paisa nahi lagta.' });
  });
  app.post('/api/security/2fa/enable', auth(['admin']), (req, res) => {
    init();
    const u = db().prepare('SELECT totp_secret FROM users WHERE id=?').get(req.user.id);
    if (!u || !u.totp_secret) return res.status(400).json({ error: 'Pehle setup karein' });
    if (!totpVerify(u.totp_secret, (req.body || {}).code)) return res.status(400).json({ error: 'Code galat hai' });
    const codes = Array.from({ length: 6 }, () => crypto.randomBytes(3).toString('hex').toUpperCase());
    db().prepare('UPDATE users SET totp_enabled=1, totp_recovery=? WHERE id=?').run(codes.join(','), req.user.id);
    audit(req.user.id, '2fa-enable', 'user', req.user.id);
    res.json({ ok: true, recovery_codes: codes, note: 'Ye codes sambhal kar rakhein; phone kho jaye to inhi se login hoga.' });
  });
  app.post('/api/security/2fa/disable', auth(['admin']), (req, res) => {
    init();
    const u = db().prepare('SELECT totp_secret, totp_enabled FROM users WHERE id=?').get(req.user.id);
    if (!u || !u.totp_enabled) return res.json({ ok: true });
    if (!totpVerify(u.totp_secret, (req.body || {}).code)) return res.status(400).json({ error: 'Code galat hai' });
    db().prepare('UPDATE users SET totp_enabled=0, totp_recovery=NULL WHERE id=?').run(req.user.id);
    audit(req.user.id, '2fa-disable', 'user', req.user.id);
    res.json({ ok: true });
  });
}

module.exports = { mount, errorHandler, logError, watchdog, putBase64, getFile, putEncryptedString, getEncryptedString, storageStats, migrateBlobs, totp, totpVerify, base32Encode, base32Decode, init };
