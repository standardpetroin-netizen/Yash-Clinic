// Nightly database snapshots with rotation, download, restore and a pre-restore
// safety copy. The clinic's records are the business; this is the seatbelt.
const fs = require('fs');
const path = require('path');
const os = require('os');
const { audit } = require('./util');

const DATA_DIR = process.env.YASH_DATA_DIR || path.join(os.homedir(), 'yashclinic-data');
const BACKUP_DIR = process.env.BACKUP_DIR || path.join(DATA_DIR, 'backups');
const KEEP = Number(process.env.BACKUP_KEEP || 30);

function dbInfo() {
  const m = require('../db');
  return { db: m.db, file: m.dbFile, driver: m.dbDriver };
}

function stamp() { return new Date().toISOString().replace(/[:.]/g, '-'); }

function ensureDir() { try { fs.mkdirSync(BACKUP_DIR, { recursive: true }); } catch (e) { console.error('[backup] mkdir', (e && e.message) || e); } }

function create(reason) {
  ensureDir();
  const { db, file } = dbInfo();
  const name = 'yashclinic-' + stamp() + '.db';
  const dest = path.join(BACKUP_DIR, name);
  try { db.pragma('wal_checkpoint(TRUNCATE)'); } catch {}
  fs.copyFileSync(file, dest);
  const stat = fs.statSync(dest);
  const meta = { name, bytes: stat.size, created_at: new Date().toISOString(), reason: reason || 'manual', db_file: file };
  try {
    meta.counts = {
      patients: db.prepare('SELECT COUNT(*) n FROM patients').get().n,
      invoices: db.prepare('SELECT COUNT(*) n FROM invoices').get().n,
      visits: db.prepare('SELECT COUNT(*) n FROM visits').get().n,
    };
  } catch {}
  fs.writeFileSync(dest + '.json', JSON.stringify(meta, null, 2));
  rotate();
  return meta;
}

function rotate() {
  try {
    const files = fs.readdirSync(BACKUP_DIR).filter((f) => f.endsWith('.db')).sort();
    while (files.length > KEEP) {
      const old = files.shift();
      fs.unlinkSync(path.join(BACKUP_DIR, old));
      try { fs.unlinkSync(path.join(BACKUP_DIR, old + '.json')); } catch {}
    }
  } catch (e) { console.error('[backup] rotate', (e && e.message) || e); }
}

function list() {
  ensureDir();
  return fs.readdirSync(BACKUP_DIR).filter((f) => f.endsWith('.db')).sort().reverse().map((f) => {
    const p = path.join(BACKUP_DIR, f);
    let meta = null;
    try { meta = JSON.parse(fs.readFileSync(p + '.json', 'utf8')); } catch {}
    const stat = fs.statSync(p);
    return { name: f, bytes: stat.size, created_at: stat.mtime.toISOString(), meta };
  });
}

function safeName(name) {
  if (!/^yashclinic-[0-9T\-Z]+\.db$/.test(String(name))) throw new Error('Bad backup name');
  return path.join(BACKUP_DIR, name);
}

function restore(name) {
  const src = safeName(name);
  if (!fs.existsSync(src)) throw new Error('Backup not found');
  const { db, file } = dbInfo();
  // Keep what we are about to overwrite, so a wrong restore is reversible.
  ensureDir();
  try { db.pragma('wal_checkpoint(TRUNCATE)'); } catch {}
  const safety = path.join(BACKUP_DIR, 'pre-restore-' + stamp() + '.db');
  fs.copyFileSync(file, safety);
  // Remove WAL side files so the restored file is the truth on next start.
  [file + '-wal', file + '-shm'].forEach((f) => { try { fs.unlinkSync(f); } catch {} });
  fs.copyFileSync(src, file);
  return { restored: name, safety_copy: path.basename(safety), restart_required: true };
}

// Runs once a day shortly after 02:00 local time.
let timer = null;
function startScheduler() {
  if (timer) return;
  timer = setInterval(() => {
    try {
      const now = new Date();
      if (now.getHours() !== 2 || now.getMinutes() > 10) return;
      const today = now.toISOString().slice(0, 10);
      const already = list().some((b) => String(b.meta && b.meta.created_at || b.created_at).slice(0, 10) === today);
      if (!already) create('nightly');
    } catch (e) { console.error('[backup] scheduler', (e && e.message) || e); }
  }, 5 * 60000);
  if (timer.unref) timer.unref();
}

function mount(app, ctx) {
  const { auth } = ctx;
  ensureDir();
  startScheduler();

  app.get('/api/admin/backups', auth(['admin']), (req, res) => {
    let rows = [];
    try { rows = list(); } catch (e) { return res.status(500).json({ error: String((e && e.message) || e) }); }
    res.json({ dir: BACKUP_DIR, keep: KEEP, rows, nightly: '02:00 local' });
  });

  app.post('/api/admin/backups', auth(['admin']), (req, res) => {
    try {
      const meta = create('manual:' + (req.user.name || req.user.id));
      audit(dbInfo().db, req.user.id, 'backup', 'database', null, meta.name);
      res.json(meta);
    } catch (e) { res.status(500).json({ error: String((e && e.message) || e) }); }
  });

  app.post('/api/admin/backups/:name/restore', auth(['admin']), (req, res) => {
    if ((req.body || {}).confirm !== 'RESTORE') return res.status(400).json({ error: 'Confirm ke liye {"confirm":"RESTORE"} bhejein' });
    try {
      const r = restore(req.params.name);
      audit(dbInfo().db, req.user.id, 'restore', 'database', null, r.restored);
      res.json(r);
    } catch (e) { res.status(400).json({ error: String((e && e.message) || e) }); }
  });

  app.get('/api/admin/backups/:name/download', auth(['admin']), (req, res) => {
    try {
      const p = safeName(req.params.name);
      if (!fs.existsSync(p)) return res.status(404).json({ error: 'Not found' });
      res.setHeader('Content-Type', 'application/octet-stream');
      res.setHeader('Content-Disposition', `attachment; filename="${req.params.name}"`);
      fs.createReadStream(p).pipe(res);
    } catch (e) { res.status(400).json({ error: String((e && e.message) || e) }); }
  });

  app.delete('/api/admin/backups/:name', auth(['admin']), (req, res) => {
    try {
      const p = safeName(req.params.name);
      if (fs.existsSync(p)) fs.unlinkSync(p);
      try { fs.unlinkSync(p + '.json'); } catch {}
      res.json({ ok: true });
    } catch (e) { res.status(400).json({ error: String((e && e.message) || e) }); }
  });
}

module.exports = { mount, create, list, restore, BACKUP_DIR };
