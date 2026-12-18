// Login hardening (rate limits + lockouts + failed-attempt log), record view
// audit and field encryption for uploaded prescription files.
const crypto = require('crypto');
const fs = require('fs');
const path = require('path');
const { audit, ensureTable, ensureColumn, phoneDigits } = require('./util');

// ---- rate limiting -------------------------------------------------------
const buckets = new Map(); // key -> { hits:[timestamps], lockedUntil }
const LIMITS = {
  login: { window: 10 * 60000, max: 10, lock: 15 * 60000 },
  code: { window: 10 * 60000, max: 12, lock: 15 * 60000 },
  public: { window: 10 * 60000, max: 30, lock: 5 * 60000 },
};

function hit(bucket, key) {
  const now = Date.now();
  const cfg = LIMITS[bucket] || LIMITS.public;
  const rec = buckets.get(key) || { hits: [], lockedUntil: 0 };
  if (rec.lockedUntil && rec.lockedUntil > now) return { blocked: true, retry_after: Math.ceil((rec.lockedUntil - now) / 1000) };
  rec.hits = rec.hits.filter((t) => now - t < cfg.window);
  rec.hits.push(now);
  let blocked = false;
  if (rec.hits.length > cfg.max) { rec.lockedUntil = now + cfg.lock; blocked = true; }
  buckets.set(key, rec);
  return { blocked, retry_after: blocked ? Math.ceil(cfg.lock / 1000) : 0, used: rec.hits.length, max: cfg.max };
}
function clearKey(bucket, key) { buckets.delete(key); }

// A burst of guesses at the same code is the real attack, so failures are
// counted per code as well as per IP.
const fails = new Map();
function failKey(key) {
  const now = Date.now();
  const rec = fails.get(key) || { n: 0, first: now, lockedUntil: 0 };
  if (rec.lockedUntil && rec.lockedUntil > now) return rec;
  if (now - rec.first > 15 * 60000) { rec.n = 0; rec.first = now; }
  rec.n++;
  if (rec.n >= 6) rec.lockedUntil = now + 30 * 60000;
  fails.set(key, rec);
  return rec;
}

function rateLimit(bucket, keyFn) {
  return (req, res, next) => {
    const ip = (req.headers['x-forwarded-for'] || '').split(',')[0].trim() || req.socket.remoteAddress || 'unknown';
    const extra = keyFn ? keyFn(req) : '';
    const key = bucket + ':' + ip + (extra ? ':' + extra : '');
    const r = hit(bucket, key);
    if (r.blocked) {
      try { audit(require('../db').db, null, 'rate_limited', bucket, null, key); } catch {}
      res.setHeader('Retry-After', String(r.retry_after));
      return res.status(429).json({ error: `Bahut zyada koshish. ${Math.ceil(r.retry_after / 60)} minute baad try karein.`, retry_after: r.retry_after });
    }
    next();
  };
}

// ---- encryption for uploaded files --------------------------------------
const KEY_FILE = (() => {
  const dir = process.env.YASH_DATA_DIR || path.join(require('os').homedir(), 'yashclinic-data');
  try { fs.mkdirSync(dir, { recursive: true }); } catch {}
  return path.join(dir, 'doc.key');
})();

function docKey() {
  if (process.env.DOC_KEY) return crypto.createHash('sha256').update(process.env.DOC_KEY).digest();
  try {
    if (fs.existsSync(KEY_FILE)) return Buffer.from(fs.readFileSync(KEY_FILE, 'utf8').trim(), 'hex');
    const k = crypto.randomBytes(32);
    fs.writeFileSync(KEY_FILE, k.toString('hex'), { mode: 0o600 });
    return k;
  } catch (e) {
    return crypto.createHash('sha256').update(process.env.JWT_SECRET || 'yashclinic-dev-secret-change-me').digest();
  }
}

const ENC_PREFIX = 'enc:v1:';
function encryptDataUri(dataUri) {
  const s = String(dataUri || '');
  if (!s.startsWith('data:') || s.startsWith(ENC_PREFIX)) return s;
  const comma = s.indexOf(',');
  const head = s.slice(0, comma);
  const b64 = s.slice(comma + 1);
  const iv = crypto.randomBytes(12);
  const cipher = crypto.createCipheriv('aes-256-gcm', docKey(), iv);
  const enc = Buffer.concat([cipher.update(Buffer.from(b64, 'base64')), cipher.final()]);
  const tag = cipher.getAuthTag();
  return ENC_PREFIX + [head, iv.toString('base64'), tag.toString('base64'), enc.toString('base64')].join('|');
}
function decryptToBuffer(stored) {
  const s = String(stored || '');
  if (!s.startsWith(ENC_PREFIX)) return Buffer.from(s.replace(/^data:[^,]+,/, ''), 'base64');
  // encryptDataUri writes four parts: head|iv|tag|data. A leading hole here shifted
  // every part by one, so every encrypted upload (prescription photos, X-ray films)
  // failed to open with "Invalid authentication tag length".
  const [, iv, tag, data] = s.slice(ENC_PREFIX.length).split('|');
  const decipher = crypto.createDecipheriv('aes-256-gcm', docKey(), Buffer.from(iv, 'base64'));
  decipher.setAuthTag(Buffer.from(tag, 'base64'));
  return Buffer.concat([decipher.update(Buffer.from(data, 'base64')), decipher.final()]);
}

let ready = false;
function init() {
  if (ready) return;
  const d = require('../db').db;
  ensureTable(d, 'device_tokens', `(id INTEGER PRIMARY KEY AUTOINCREMENT, user_id INTEGER, token TEXT, platform TEXT, created_at TEXT DEFAULT CURRENT_TIMESTAMP, updated_at TEXT)`);
  ensureColumn(d, 'audit_log', 'ip', 'TEXT');
  ready = true;
}

function mount(app, ctx) {
  const { auth } = ctx;
  init();

  // Applied by index.js before the auth routes.
  app.get('/api/security/status', auth(['admin']), (req, res) => {
    const d = require('../db').db;
    const rows = d.prepare("SELECT * FROM audit_log WHERE action IN ('login_failed','rate_limited','locked') ORDER BY id DESC LIMIT 50").all();
    res.json({
      recent: rows,
      failed_today: d.prepare("SELECT COUNT(*) n FROM audit_log WHERE action='login_failed' AND date(created_at)=date('now')").get().n,
      locks: [...buckets.entries()].filter(([, v]) => v.lockedUntil > Date.now()).map(([k, v]) => ({ key: k.replace(/:\d+\.\d+\.\d+\.\d+/, ':ip'), until: new Date(v.lockedUntil).toISOString() })),
      encryption: { enabled: true, key_file: KEY_FILE },
      limits: LIMITS,
    });
  });

  // Who opened which patient record. Patients can see their own access log.
  app.get('/api/patients/:id/view-log', auth(), (req, res) => {
    const d = require('../db').db;
    if (req.user.role === 'patient') {
      const me = d.prepare('SELECT * FROM patients WHERE user_id=?').get(req.user.id);
      const p = d.prepare('SELECT * FROM patients WHERE id=?').get(req.params.id);
      if (!me || !p || me.phone !== p.phone) return res.status(403).json({ error: 'Access denied' });
    }
    res.json(d.prepare(`SELECT a.id, a.action, a.detail, a.created_at, u.name, u.role FROM audit_log a LEFT JOIN users u ON u.id=a.user_id
      WHERE a.entity='patient' AND a.entity_id=? ORDER BY a.id DESC LIMIT 100`).all(req.params.id));
  });
}

function locked(key) { const f = fails.get(key); if (!f) return 0; if (f.lockedUntil && f.lockedUntil > Date.now()) return Math.ceil((f.lockedUntil - Date.now()) / 1000); return 0; }

module.exports = { mount, rateLimit, hit, clearKey, failKey, locked, encryptDataUri, decryptToBuffer, init, ENC_PREFIX, docKey };
