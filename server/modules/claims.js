// Insurance / TPA claims: pre-auth, submission, query, approval, settlement.
const { parse, today, nowIso, audit, ensureTable, csv } = require('./util');

let ready = false;
function init() {
  if (ready) return;
  const d = require('../db').db;
  ensureTable(d, 'claims', `(
    id INTEGER PRIMARY KEY AUTOINCREMENT, patient_id INTEGER, invoice_id INTEGER,
    insurer TEXT, tpa TEXT, policy_no TEXT, claim_no TEXT, preauth_no TEXT, preauth_status TEXT DEFAULT 'not_started',
    diagnosis TEXT, claimed REAL DEFAULT 0, approved REAL DEFAULT 0, settled REAL DEFAULT 0,
    patient_share REAL DEFAULT 0, status TEXT DEFAULT 'draft', notes TEXT,
    submitted_at TEXT, settled_at TEXT, created_by INTEGER, created_at TEXT DEFAULT CURRENT_TIMESTAMP
  )`);
  ready = true;
}
function db() { init(); return require('../db').db; }

const STATUSES = ['draft', 'preauth_pending', 'preauth_approved', 'submitted', 'query', 'approved', 'settled', 'rejected'];

function out(r) { return { ...r, history: parse(r.notes, null) || r.notes || null }; }

function mount(app, ctx) {
  const { auth } = ctx;
  init();

  app.get('/api/claims', auth(['admin', 'reception']), (req, res) => {
    const d = db();
    let sql = `SELECT c.*, p.name patient_name, p.uhid, i.total invoice_total FROM claims c
      LEFT JOIN patients p ON p.id=c.patient_id LEFT JOIN invoices i ON i.id=c.invoice_id WHERE 1=1`;
    const a = [];
    if (req.query.status) { sql += ' AND c.status=?'; a.push(req.query.status); }
    if (req.query.from) { sql += ' AND date(c.created_at)>=?'; a.push(req.query.from); }
    res.json({ statuses: STATUSES, rows: d.prepare(sql + ' ORDER BY c.id DESC LIMIT 300').all(...a) });
  });

  app.post('/api/claims', auth(['admin', 'reception']), (req, res) => {
    const b = req.body || {};
    if (!b.patient_id || !b.insurer) return res.status(400).json({ error: 'Patient aur insurer chahiye' });
    const d = db();
    const inv = b.invoice_id ? d.prepare('SELECT * FROM invoices WHERE id=?').get(b.invoice_id) : null;
    const r = d.prepare(`INSERT INTO claims(patient_id,invoice_id,insurer,tpa,policy_no,claim_no,preauth_no,preauth_status,diagnosis,claimed,approved,patient_share,status,notes,created_by)
      VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`).run(b.patient_id, b.invoice_id || null, b.insurer, b.tpa || null, b.policy_no || null, b.claim_no || null,
      b.preauth_no || null, b.preauth_status || 'not_started', b.diagnosis || null, Number(b.claimed) || (inv ? Number(inv.total) : 0),
      Number(b.approved) || 0, Number(b.patient_share) || 0, b.status || 'draft', b.notes || null, req.user.id);
    audit(d, req.user.id, 'create', 'claim', r.lastInsertRowid, b.insurer);
    res.json(out(d.prepare('SELECT * FROM claims WHERE id=?').get(r.lastInsertRowid)));
  });

  app.put('/api/claims/:id', auth(['admin', 'reception']), (req, res) => {
    const d = db();
    const c = d.prepare('SELECT * FROM claims WHERE id=?').get(req.params.id);
    if (!c) return res.status(404).json({ error: 'Claim not found' });
    const b = req.body || {};
    const status = b.status || c.status;
    const submitted = status === 'submitted' && !c.submitted_at ? nowIso() : c.submitted_at;
    const settled = status === 'settled' ? (c.settled_at || nowIso()) : c.settled_at;
    d.prepare(`UPDATE claims SET insurer=?,tpa=?,policy_no=?,claim_no=?,preauth_no=?,preauth_status=?,diagnosis=?,claimed=?,approved=?,settled=?,patient_share=?,status=?,notes=?,submitted_at=?,settled_at=? WHERE id=?`)
      .run(b.insurer || c.insurer, b.tpa === undefined ? c.tpa : b.tpa, b.policy_no === undefined ? c.policy_no : b.policy_no,
        b.claim_no === undefined ? c.claim_no : b.claim_no, b.preauth_no === undefined ? c.preauth_no : b.preauth_no,
        b.preauth_status || c.preauth_status, b.diagnosis === undefined ? c.diagnosis : b.diagnosis,
        b.claimed === undefined ? c.claimed : Number(b.claimed), b.approved === undefined ? c.approved : Number(b.approved),
        b.settled === undefined ? c.settled : Number(b.settled), b.patient_share === undefined ? c.patient_share : Number(b.patient_share),
        status, b.notes === undefined ? c.notes : b.notes, submitted, settled, c.id);
    audit(d, req.user.id, 'update', 'claim', c.id, status);
    res.json(out(d.prepare('SELECT * FROM claims WHERE id=?').get(c.id)));
  });

  app.get('/api/claims/summary', auth(['admin', 'reception']), (req, res) => {
    const d = db();
    const rows = d.prepare('SELECT * FROM claims').all();
    const byInsurer = {};
    rows.forEach((r) => {
      const k = r.insurer || 'Unknown';
      byInsurer[k] = byInsurer[k] || { insurer: k, claims: 0, claimed: 0, approved: 0, settled: 0, pending: 0 };
      const b = byInsurer[k];
      b.claims++; b.claimed += Number(r.claimed || 0); b.approved += Number(r.approved || 0); b.settled += Number(r.settled || 0);
      if (!['settled', 'rejected'].includes(r.status)) b.pending++;
    });
    const totals = Object.values(byInsurer).reduce((s, b) => ({ claimed: s.claimed + b.claimed, approved: s.approved + b.approved, settled: s.settled + b.settled, pending: s.pending + b.pending }), { claimed: 0, approved: 0, settled: 0, pending: 0 });
    res.json({ by_insurer: Object.values(byInsurer), totals, by_status: STATUSES.map((s) => ({ status: s, count: rows.filter((r) => r.status === s).length })) });
  });

  app.get('/api/claims/export.csv', auth(['admin']), (req, res) => {
    const rows = db().prepare('SELECT c.*, p.name patient_name, p.uhid FROM claims c LEFT JOIN patients p ON p.id=c.patient_id ORDER BY c.id').all();
    res.type('text/csv').setHeader('Content-Disposition', 'attachment; filename="insurance-claims.csv"');
    res.send(csv([['Claim', 'Patient', 'UHID', 'Insurer', 'TPA', 'Policy', 'Preauth', 'Status', 'Claimed', 'Approved', 'Settled', 'Patient share', 'Submitted', 'Settled on'],
      ...rows.map((r) => [r.id, r.patient_name || '', r.uhid || '', r.insurer, r.tpa || '', r.policy_no || '', r.preauth_no || '', r.status, r.claimed, r.approved, r.settled, r.patient_share, r.submitted_at || '', r.settled_at || ''])]));
  });
}

module.exports = { mount, init, STATUSES };
