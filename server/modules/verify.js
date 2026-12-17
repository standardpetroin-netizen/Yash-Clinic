// A prescription anyone can check. The paper carries a short code and a QR; the
// public page answers "is this really from us" without exposing the patient.
const crypto = require('crypto');
const { ensureTable } = require('./util');

const CODE_ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

function makeCode() {
  const bytes = crypto.randomBytes(8);
  let out = '';
  for (let i = 0; i < 8; i++) out += CODE_ALPHABET[bytes[i] % CODE_ALPHABET.length];
  return out.slice(0, 4) + '-' + out.slice(4);
}

// QR as vector squares, so it prints on any PDF without an image library.
function drawQr(d, text, x, y, size) {
  let mods = null;
  try {
    const QR = require('qrcode');
    const q = QR.create(text, { errorCorrectionLevel: 'M' });
    mods = q.modules;
  } catch (_) { return false; }
  const n = mods.size;
  const cell = size / n;
  for (let r = 0; r < n; r++) {
    for (let c = 0; c < n; c++) {
      if (!mods.data[r * n + c]) continue;
      d.rect(x + c * cell, y + r * cell, cell + 0.15, cell + 0.15, { fill: true, color: '#000000' });
    }
  }
  return true;
}

module.exports = ({ app, db, auth, audit, parse, nowIso, today }) => {
  let ready = false;
  function init() {
    if (ready) return;
    ensureTable(db, 'rx_verifications', `(id INTEGER PRIMARY KEY AUTOINCREMENT, code TEXT UNIQUE, visit_id INTEGER,
      patient_id INTEGER, doctor_id INTEGER, issued_on TEXT DEFAULT CURRENT_TIMESTAMP, revoked INTEGER DEFAULT 0,
      views INTEGER DEFAULT 0, last_view_at TEXT)`);
    ready = true;
  }
  const base = () => (process.env.PUBLIC_URL || 'https://justdeal24x7.com').replace(/\/$/, '');
  const mask = (name) => {
    const n = String(name || '').trim();
    if (!n) return '—';
    return n.split(/\s+/).map((w) => w[0] + '*'.repeat(Math.max(1, w.length - 1))).join(' ');
  };

  function codeFor(visitId) {
    init();
    const v = db.prepare('SELECT * FROM visits WHERE id=?').get(visitId);
    if (!v) return null;
    const existing = db.prepare('SELECT * FROM rx_verifications WHERE visit_id=?').get(visitId);
    if (existing) return existing;
    const code = makeCode();
    const r = db.prepare('INSERT INTO rx_verifications(code,visit_id,patient_id,doctor_id) VALUES(?,?,?,?)').run(code, visitId, v.patient_id, v.doctor_id || null);
    return db.prepare('SELECT * FROM rx_verifications WHERE id=?').get(r.lastInsertRowid);
  }

  app.post('/api/visits/:id/verify-code', auth(['doctor', 'admin']), (req, res) => {
    const row = codeFor(req.params.id);
    if (!row) return res.status(404).json({ error: 'Visit nahi mila' });
    audit(req.user.id, 'rx-verify-issue', 'visit', req.params.id, row.code);
    res.json({ ...row, url: `${base()}/verify/${row.code}` });
  });

  app.get('/api/visits/:id/verify-code', auth(), (req, res) => {
    const row = codeFor(req.params.id);
    if (!row) return res.status(404).json({ error: 'Visit nahi mila' });
    res.json({ ...row, url: `${base()}/verify/${row.code}` });
  });

  app.post('/api/verify/:code/revoke', auth(['doctor', 'admin']), (req, res) => {
    init();
    db.prepare('UPDATE rx_verifications SET revoked=1 WHERE code=?').run(req.params.code);
    audit(req.user.id, 'rx-verify-revoke', 'rx', req.params.code, null);
    res.json({ ok: true });
  });

  // Public: no auth, minimal facts, and it counts the views.
  app.get('/api/verify/:code', (req, res) => {
    init();
    const code = String(req.params.code || '').toUpperCase();
    const row = db.prepare('SELECT * FROM rx_verifications WHERE code=?').get(code);
    if (!row) return res.status(404).json({ valid: false, error: 'Is code ki koi prescription nahi mili' });
    if (row.revoked) return res.json({ valid: false, error: 'Ye prescription cancel kar di gayi hai' });
    db.prepare('UPDATE rx_verifications SET views=views+1, last_view_at=? WHERE id=?').run(nowIso(), row.id);
    const v = db.prepare('SELECT * FROM visits WHERE id=?').get(row.visit_id) || {};
    const p = db.prepare('SELECT name, uhid FROM patients WHERE id=?').get(row.patient_id) || {};
    const doc = db.prepare('SELECT name, reg_no, specialty FROM users WHERE id=?').get(row.doctor_id) || {};
    const items = parse(v.items, []) || [];
    res.json({
      valid: true, code: row.code, issued_on: row.issued_on, views: row.views + 1,
      patient: mask(p.name), uhid: p.uhid || null, doctor: doc.name || null, reg_no: doc.reg_no || null,
      visit_date: v.date || (v.created_at || '').slice(0, 10) || null,
      diagnosis: v.diagnosis || null, medicines: items.length,
      medicine_names: items.map((i) => i.name).filter(Boolean).slice(0, 12),
    });
  });

  app.get('/api/verify/:code/qr.png', async (req, res) => {
    init();
    try {
      const QR = require('qrcode');
      const url = `${base()}/verify/${String(req.params.code).toUpperCase()}`;
      const buf = await QR.toBuffer(url, { width: 320, margin: 1 });
      res.setHeader('content-type', 'image/png');
      res.setHeader('cache-control', 'public, max-age=86400');
      res.send(buf);
    } catch (e) { res.status(500).json({ error: 'QR nahi ban paya' }); }
  });

  // The page a phone lands on after scanning.
  app.get('/verify/:code', (req, res) => {
    init();
    const code = String(req.params.code || '').toUpperCase();
    const row = db.prepare('SELECT * FROM rx_verifications WHERE code=?').get(code);
    const ok = row && !row.revoked;
    const v = ok ? (db.prepare('SELECT * FROM visits WHERE id=?').get(row.visit_id) || {}) : {};
    const p = ok ? (db.prepare('SELECT name, uhid FROM patients WHERE id=?').get(row.patient_id) || {}) : {};
    const doc = ok ? (db.prepare('SELECT name, reg_no, specialty FROM users WHERE id=?').get(row.doctor_id) || {}) : {};
    const items = ok ? (parse(v.items, []) || []) : [];
    const c = db.prepare('SELECT * FROM clinics WHERE id=1').get() || {};
    res.type('html').send(`<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><title>Prescription ${code}</title>
<style>body{margin:0;font-family:system-ui,-apple-system,Segoe UI,Roboto,sans-serif;background:#EEF6FF;color:#0A204B}
.wrap{max-width:560px;margin:0 auto;padding:24px}.card{background:#fff;border-radius:16px;padding:22px;box-shadow:0 10px 30px rgba(10,32,75,.08)}
h1{font-size:18px;margin:0 0 4px}.ok{color:#0E9F6E;font-weight:700}.bad{color:#E31C2D;font-weight:700}
table{width:100%;border-collapse:collapse;margin-top:14px}td{padding:7px 0;border-bottom:1px solid #EAF1FB;font-size:14px}
td:first-child{color:#5A6B85;width:45%}.pill{display:inline-block;background:#E6F7F0;color:#0E9F6E;border-radius:999px;padding:4px 10px;font-size:12px;font-weight:700}
.muted{color:#5A6B85;font-size:12px;margin-top:14px}</style></head><body><div class="wrap"><div class="card">
<h1>${c.name || 'Yash Clinic'}</h1>
${ok ? `<div class="pill">Genuine prescription</div><table>
<tr><td>Code</td><td><b>${row.code}</b></td></tr>
<tr><td>Patient</td><td>${(p.name || '').split(/\s+/).map((w) => w[0] + '*'.repeat(Math.max(1, w.length - 1))).join(' ')}${p.uhid ? ' · ' + p.uhid : ''}</td></tr>
<tr><td>Doctor</td><td>${doc.name || '—'}${doc.reg_no ? ' · Reg ' + doc.reg_no : ''}</td></tr>
<tr><td>Visit date</td><td>${v.date || (row.issued_on || '').slice(0, 10)}</td></tr>
<tr><td>Diagnosis</td><td>${v.diagnosis || '—'}</td></tr>
<tr><td>Medicines</td><td>${items.map((i) => i.name).filter(Boolean).join(', ') || '—'}</td></tr>
</table><p class="muted">Checked ${row.views + 1} times. This page confirms the prescription exists in the clinic's records; it never shows the full patient details.</p>`
      : `<div class="bad">Not found</div><p class="muted">${row && row.revoked ? 'This prescription has been cancelled by the clinic.' : 'No prescription carries this code.'}</p>`}
</div></div></body></html>`);
  });

  app.get('/api/rx-verifications', auth(['admin', 'doctor']), (req, res) => {
    init();
    const rows = db.prepare(`SELECT r.*, p.name patient_name, p.uhid, u.name doctor_name FROM rx_verifications r
      LEFT JOIN patients p ON p.id=r.patient_id LEFT JOIN users u ON u.id=r.doctor_id ORDER BY r.id DESC LIMIT 200`).all();
    res.json({ rows, total: rows.length, scanned: rows.filter((r) => r.views > 0).length });
  });
};

module.exports.drawQr = drawQr;
module.exports.makeCode = makeCode;
