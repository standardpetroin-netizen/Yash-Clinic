// The three papers a clinic hands over by hand: a discharge summary, a referral
// letter, and a certificate on the letterhead. All PDF, all signed with the
// doctor's name and registration number.
const { PDF } = require('./pdf');
const { ensureTable, ensureColumn, parse } = require('./util');

const BRAND = '#0C4EA2', MUTED = '#5A6B85', INK = '#0A204B';

module.exports = ({ app, db, auth, audit, nowIso, today }) => {
  let ready = false;
  function init() {
    if (ready) return;
    ensureTable(db, 'discharge_summaries', `(id INTEGER PRIMARY KEY AUTOINCREMENT, visit_id INTEGER, patient_id INTEGER,
      kind TEXT DEFAULT 'discharge', diagnosis TEXT, course TEXT, procedures TEXT, investigations TEXT,
      condition_at_discharge TEXT, medicines TEXT, advice TEXT, follow_up TEXT, referred_to TEXT, reason TEXT,
      admitted_on TEXT, discharged_on TEXT, doctor_id INTEGER, created_at TEXT DEFAULT CURRENT_TIMESTAMP)`);
    ensureColumn(db, 'discharge_summaries', 'verify_code', 'TEXT');
    ready = true;
  }
  const clinic = () => db.prepare('SELECT * FROM clinics WHERE id=1').get() || {};

  function header(d, c, title, sub) {
    d.badge(26, 24, 22);
    d.text(c.name || 'Yash Clinic', 56, 26, { size: 13, bold: true, color: BRAND });
    d.text([c.address, c.phone, c.email].filter(Boolean).join('  |  '), 56, 41, { size: 7, color: MUTED });
    d.text(title, 26, 72, { size: 13, bold: true, color: INK });
    if (sub) d.text(sub, 26, 88, { size: 8.5, color: MUTED });
    d.line(26, 96, 569, 96, { color: BRAND, width: 1 });
  }
  function block(d, y, label, text, width = 543) {
    if (!text) return y;
    d.text(label, 26, y, { size: 7.5, bold: true, color: BRAND });
    const lines = d.wrap ? d.wrap(String(text), width, 9) : [String(text)];
    let yy = y + 12;
    lines.slice(0, 14).forEach((l) => { d.text(l, 26, yy, { size: 9, color: INK }); yy += 12; });
    return yy + 4;
  }
  function signature(d, doc, y) {
    d.line(26, y, 190, y, { color: MUTED, width: .7 });
    d.text(doc.name || 'Doctor', 26, y + 12, { size: 9.5, bold: true, color: INK });
    d.text([doc.specialty, doc.reg_no ? 'Reg No ' + doc.reg_no : null].filter(Boolean).join(' · '), 26, y + 24, { size: 7.5, color: MUTED });
    d.text('Signature', 26, y + 36, { size: 7, color: MUTED });
  }
  const patientOut = (p) => p || {};

  // ---- discharge summary / referral letter --------------------------------
  app.post('/api/visits/:id/summary', auth(['doctor', 'admin']), (req, res) => {
    init();
    const v = db.prepare('SELECT * FROM visits WHERE id=?').get(req.params.id);
    if (!v) return res.status(404).json({ error: 'Visit nahi mila' });
    const b = req.body || {};
    const kind = b.kind === 'referral' ? 'referral' : 'discharge';
    const items = parse(v.items, []) || [];
    const meds = b.medicines || items.map((i) => `${i.name} ${i.dose || ''} ${i.freq || ''} ${i.days ? i.days + 'd' : ''}`.trim()).join('; ');
    const r = db.prepare(`INSERT INTO discharge_summaries(visit_id,patient_id,kind,diagnosis,course,procedures,investigations,condition_at_discharge,medicines,advice,follow_up,referred_to,reason,admitted_on,discharged_on,doctor_id)
      VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`).run(v.id, v.patient_id, kind, b.diagnosis || v.diagnosis || null, b.course || null,
      b.procedures || null, b.investigations || null, b.condition_at_discharge || null, meds || null, b.advice || v.advice || null,
      b.follow_up || v.follow_up_date || null, b.referred_to || null, b.reason || null, b.admitted_on || v.date || null,
      b.discharged_on || today(), v.doctor_id || req.user.id);
    audit(req.user.id, 'summary-' + kind, 'visit', v.id, b.referred_to || null);
    res.json(db.prepare('SELECT * FROM discharge_summaries WHERE id=?').get(r.lastInsertRowid));
  });

  app.get('/api/visits/:id/summary', auth(), (req, res) => {
    init();
    res.json(db.prepare('SELECT * FROM discharge_summaries WHERE visit_id=? ORDER BY id DESC').all(req.params.id));
  });

  // The admin console lists every paper the clinic has issued.
  app.get('/api/summaries', auth(['admin', 'doctor', 'reception']), (req, res) => {
    init();
    const rows = db.prepare(`SELECT s.*, p.name patient_name, p.uhid FROM discharge_summaries s
      LEFT JOIN patients p ON p.id=s.patient_id ORDER BY s.id DESC LIMIT 200`).all();
    res.json({ rows, total: rows.length });
  });

  app.get('/api/summaries/:id/pdf', auth(), (req, res) => {
    init();
    const s = db.prepare('SELECT * FROM discharge_summaries WHERE id=?').get(req.params.id);
    if (!s) return res.status(404).json({ error: 'Summary nahi mila' });
    const p = patientOut(db.prepare('SELECT * FROM patients WHERE id=?').get(s.patient_id));
    const doc = db.prepare('SELECT name, specialty, reg_no FROM users WHERE id=?').get(s.doctor_id) || {};
    const c = clinic();
    const isRef = s.kind === 'referral';
    const d = new PDF({ size: 'A4', margin: 26 });
    header(d, c, isRef ? 'Referral letter' : 'Discharge summary', `${p.name || ''}${p.uhid ? ' · ' + p.uhid : ''} · ${p.age ? p.age + 'y' : ''} ${p.gender || ''}`);
    let y = 116;
    d.text(`Date: ${(s.discharged_on || today())}`, 400, y - 4, { size: 8.5, color: MUTED, align: 'right' });
    y = block(d, y + 8, isRef ? 'Referred to' : 'Admitted / visit', isRef ? (s.referred_to || '—') : `${s.admitted_on || '—'} to ${s.discharged_on || '—'}`);
    if (isRef) y = block(d, y, 'Reason for referral', s.reason);
    y = block(d, y, 'Diagnosis', s.diagnosis);
    y = block(d, y, 'Course in clinic', s.course);
    y = block(d, y, 'Procedures', s.procedures);
    y = block(d, y, 'Investigations', s.investigations);
    y = block(d, y, 'Condition at discharge', s.condition_at_discharge);
    y = block(d, y, 'Medicines', s.medicines);
    y = block(d, y, 'Advice', s.advice);
    y = block(d, y, 'Follow-up', s.follow_up);
    signature(d, doc, Math.min(y + 26, 720));
    const buf = d.build();
    res.setHeader('content-type', 'application/pdf');
    res.setHeader('content-disposition', `inline; filename="${isRef ? 'referral' : 'discharge'}-${s.id}.pdf"`);
    res.send(buf);
  });

  // ---- certificate on the letterhead --------------------------------------
  app.get('/api/certificates/:id/pdf', auth(), (req, res) => {
    const doc = db.prepare('SELECT * FROM documents WHERE id=?').get(req.params.id);
    if (!doc) return res.status(404).json({ error: 'Certificate nahi mila' });
    const p = patientOut(db.prepare('SELECT * FROM patients WHERE id=?').get(doc.patient_id));
    const doctor = db.prepare('SELECT name, specialty, reg_no FROM users WHERE id=?').get(doc.created_by || doc.user_id || 0) || {};
    const c = clinic();
    const d = new PDF({ size: 'A4', margin: 26 });
    header(d, c, doc.title || 'Medical certificate', `${p.name || ''}${p.uhid ? ' · ' + p.uhid : ''}`);
    let y = 120;
    const body = String(doc.content || '');
    body.split(/\n+/).forEach((para) => { if (para.trim()) { y = block(d, y, '', para) + 6; } });
    d.text('This certificate is issued on the basis of the clinic record for the above patient.', 26, y + 4, { size: 8, color: MUTED });
    signature(d, doctor, Math.min(y + 60, 700));
    d.text(`Certificate ID ${doc.id} · verified at ${(process.env.PUBLIC_URL || 'https://justdeal24x7.com')}/verify-certificate/${doc.id}`, 26, 800, { size: 7, color: MUTED });
    res.setHeader('content-type', 'application/pdf');
    res.setHeader('content-disposition', `inline; filename="certificate-${doc.id}.pdf"`);
    res.send(d.build());
  });

  // A certificate carries its own public check, like a prescription.
  app.get('/api/verify-certificate/:id', (req, res) => {
    const doc = db.prepare("SELECT * FROM documents WHERE id=? AND kind='certificate'").get(req.params.id);
    if (!doc) return res.status(404).json({ valid: false });
    const p = db.prepare('SELECT name, uhid FROM patients WHERE id=?').get(doc.patient_id) || {};
    res.json({ valid: true, id: doc.id, title: doc.title, patient: String(p.name || '').replace(/^(.)(\w*)/, (m, a, b) => a + '*'.repeat(b.length)), uhid: p.uhid || null, issued_on: (doc.created_at || '').slice(0, 10) });
  });
};
