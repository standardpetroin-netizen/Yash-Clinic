// Offsite, encrypted, and provable. The local backups already exist; this makes a
// sealed copy that can leave the server (a second disk, a pen drive, a cloud folder)
// and can be opened again to prove it is not a pile of bytes.
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const { ensureTable } = require('./util');

const DATA_DIR = process.env.DATA_DIR || path.join(__dirname, '..', 'data');
const OFFSITE_DIR = process.env.OFFSITE_DIR || path.join(DATA_DIR, 'offsite');

module.exports = ({ app, db, auth, audit, nowIso }) => {
  let ready = false;
  function init() {
    if (ready) return;
    ensureTable(db, 'offsite_backups', `(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT, bytes INTEGER, sha256 TEXT,
      rows INTEGER, created_at TEXT DEFAULT CURRENT_TIMESTAMP, destination TEXT, note TEXT, verified_at TEXT, verify_ok INTEGER)`);
    try { fs.mkdirSync(OFFSITE_DIR, { recursive: true }); } catch (_) {}
    ready = true;
  }
  // The key lives outside the backup, so a stolen archive is useless.
  function key() {
    const raw = process.env.BACKUP_KEY || (() => {
      const f = path.join(DATA_DIR, '.backup_key');
      try { if (fs.existsSync(f)) return fs.readFileSync(f, 'utf8').trim(); } catch (_) {}
      const k = crypto.randomBytes(32).toString('hex');
      try { fs.mkdirSync(DATA_DIR, { recursive: true }); fs.writeFileSync(f, k, { mode: 0o600 }); } catch (_) {}
      return k;
    })();
    return crypto.createHash('sha256').update(raw).digest();
  }

  // A logical dump: every table, every row, as JSON. Portable and readable.
  function dump() {
    const tables = db.prepare("SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'").all().map((t) => t.name);
    const out = { at: nowIso(), tables: {} };
    let rows = 0;
    tables.forEach((t) => {
      try {
        const data = db.prepare(`SELECT * FROM "${t}"`).all();
        out.tables[t] = data;
        rows += data.length;
      } catch (_) { out.tables[t] = []; }
    });
    return { dump: out, rows, tables: tables.length };
  }

  app.post('/api/admin/backup/offsite', auth(['admin']), (req, res) => {
    init();
    const { dump: payload, rows, tables } = dump();
    const plain = Buffer.from(JSON.stringify(payload));
    const iv = crypto.randomBytes(12);
    const cipher = crypto.createCipheriv('aes-256-gcm', key(), iv);
    const enc = Buffer.concat([cipher.update(plain), cipher.final()]);
    const tag = cipher.getAuthTag();
    const name = `yash-${new Date().toISOString().replace(/[:.]/g, '-')}.ycbackup`;
    const file = path.join(OFFSITE_DIR, name);
    const body = Buffer.concat([Buffer.from('YC1'), iv, tag, enc]);
    fs.writeFileSync(file, body);
    const sha = crypto.createHash('sha256').update(body).digest('hex');
    const r = db.prepare('INSERT INTO offsite_backups(name,bytes,sha256,rows,destination,note) VALUES(?,?,?,?,?,?)')
      .run(name, body.length, sha, rows, OFFSITE_DIR, req.body && req.body.note ? String(req.body.note).slice(0, 200) : null);
    audit(req.user.id, 'offsite-backup', 'backup', r.lastInsertRowid, `${name} ${rows} rows`);
    res.json({ ok: true, id: r.lastInsertRowid, name, bytes: body.length, rows, tables, sha256: sha, destination: OFFSITE_DIR, key_note: 'Key is in data/.backup_key or BACKUP_KEY. Keep it separate from the archive.' });
  });

  app.get('/api/admin/backup/offsite', auth(['admin']), (req, res) => {
    init();
    const rows = db.prepare('SELECT * FROM offsite_backups ORDER BY id DESC LIMIT 100').all().map((b) => {
      let onDisk = false;
      try { onDisk = fs.existsSync(path.join(OFFSITE_DIR, b.name)); } catch (_) {}
      return { ...b, on_disk: onDisk };
    });
    res.json({ rows, destination: OFFSITE_DIR, key_present: !!process.env.BACKUP_KEY || fs.existsSync(path.join(DATA_DIR, '.backup_key')), latest: rows[0] || null });
  });

  // Prove the archive still opens and still holds the same number of rows.
  app.post('/api/admin/backup/offsite/:id/verify', auth(['admin']), (req, res) => {
    init();
    const b = db.prepare('SELECT * FROM offsite_backups WHERE id=?').get(req.params.id);
    if (!b) return res.status(404).json({ error: 'Backup nahi mila' });
    const file = path.join(OFFSITE_DIR, b.name);
    if (!fs.existsSync(file)) return res.status(404).json({ ok: false, error: 'File disk par nahi hai' });
    try {
      const body = fs.readFileSync(file);
      const magic = body.slice(0, 3).toString();
      if (magic !== 'YC1') throw new Error('not a Yash Clinic backup');
      const iv = body.slice(3, 15), tag = body.slice(15, 31), enc = body.slice(31);
      const d = crypto.createDecipheriv('aes-256-gcm', key(), iv);
      d.setAuthTag(tag);
      const plain = Buffer.concat([d.update(enc), d.final()]);
      const parsed = JSON.parse(plain.toString());
      const rows = Object.values(parsed.tables || {}).reduce((s, t) => s + (Array.isArray(t) ? t.length : 0), 0);
      const sha = crypto.createHash('sha256').update(body).digest('hex');
      const ok = sha === b.sha256 && rows === Number(b.rows);
      db.prepare('UPDATE offsite_backups SET verified_at=?, verify_ok=? WHERE id=?').run(nowIso(), ok ? 1 : 0, b.id);
      audit(req.user.id, 'offsite-verify', 'backup', b.id, ok ? 'ok' : 'mismatch');
      res.json({ ok, rows, expected_rows: b.rows, sha_match: sha === b.sha256, tables: Object.keys(parsed.tables || {}).length, at: parsed.at });
    } catch (e) {
      db.prepare('UPDATE offsite_backups SET verified_at=?, verify_ok=0 WHERE id=?').run(nowIso(), b.id);
      res.status(400).json({ ok: false, error: (e && e.message) || 'verify failed' });
    }
  });

  // Download the sealed archive so the owner can keep it off the server.
  app.get('/api/admin/backup/offsite/:id/download', auth(['admin']), (req, res) => {
    init();
    const b = db.prepare('SELECT * FROM offsite_backups WHERE id=?').get(req.params.id);
    if (!b) return res.status(404).json({ error: 'Backup nahi mila' });
    const file = path.join(OFFSITE_DIR, b.name);
    if (!fs.existsSync(file)) return res.status(404).json({ error: 'File nahi hai' });
    audit(req.user.id, 'offsite-download', 'backup', b.id, b.name);
    res.setHeader('content-type', 'application/octet-stream');
    res.setHeader('content-disposition', `attachment; filename="${b.name}"`);
    fs.createReadStream(file).pipe(res);
  });
};
