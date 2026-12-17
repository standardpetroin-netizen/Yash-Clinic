// Quality and compliance: lab critical-value call-back and two-person report
// authorisation, procedure consent forms, referral letters, autoclave and
// bio-medical waste registers, licence expiry, and the DPDP data-rights desk.
const { PDF } = require('./pdf');
const { J, parse, today, nowIso, audit, ensureTable, ensureColumn, csv, pdfHeaders, inr } = require('./util');

function db() { return require('../db').db; }
let ready = false;
function init() {
  if (ready) return;
  const d = db();
  ['critical_called_to', 'critical_called_at', 'critical_called_by', 'critical_readback',
    'verified_by', 'verified_at', 'authorised_by', 'authorised_at'].forEach((c) => ensureColumn(d, 'lab_orders', c, c.endsWith('_by') || c.endsWith('_at') || c === 'critical_called_to' || c === 'critical_readback' ? 'TEXT' : 'TEXT'));
  ensureTable(d, 'consent_forms', `(id INTEGER PRIMARY KEY AUTOINCREMENT, patient_id INTEGER, procedure TEXT NOT NULL, body TEXT,
    risks TEXT, signature TEXT, witness TEXT, signed_at TEXT, file_uri TEXT, created_by INTEGER, created_at TEXT DEFAULT CURRENT_TIMESTAMP)`);
  ensureTable(d, 'autoclave_log', `(id INTEGER PRIMARY KEY AUTOINCREMENT, run_on TEXT, cycle_no TEXT, machine TEXT, temperature REAL,
    pressure REAL, minutes INTEGER, indicator TEXT, operator TEXT, load_items TEXT, notes TEXT, created_by INTEGER, created_at TEXT DEFAULT CURRENT_TIMESTAMP)`);
  ensureTable(d, 'bmw_log', `(id INTEGER PRIMARY KEY AUTOINCREMENT, date TEXT, category TEXT, weight_kg REAL, bags INTEGER,
    vendor TEXT, manifest_no TEXT, handed_to TEXT, notes TEXT, created_by INTEGER, created_at TEXT DEFAULT CURRENT_TIMESTAMP)`);
  ensureTable(d, 'licences', `(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, authority TEXT, number TEXT,
    issued_on TEXT, expires_on TEXT, owner TEXT, file_uri TEXT, notes TEXT, created_at TEXT DEFAULT CURRENT_TIMESTAMP)`);
  ensureTable(d, 'data_requests', `(id INTEGER PRIMARY KEY AUTOINCREMENT, patient_id INTEGER, type TEXT, details TEXT,
    status TEXT DEFAULT 'open', received_on TEXT, due_on TEXT, resolved_on TEXT, resolved_by INTEGER, resolution TEXT, created_at TEXT DEFAULT CURRENT_TIMESTAMP)`);
  ensureTable(d, 'breach_log', `(id INTEGER PRIMARY KEY AUTOINCREMENT, occurred_on TEXT, discovered_on TEXT, description TEXT,
    affected_people INTEGER, data_types TEXT, containment TEXT, reported_to TEXT, reported_on TEXT, created_by INTEGER, created_at TEXT DEFAULT CURRENT_TIMESTAMP)`);
  ready = true;
}

const CRITICAL_TEST = (o) => (o.results || []).some((r) => r.flag === 'H' || r.flag === 'L');

function labOrder(id) {
  return db().prepare(`SELECT o.*, t.name test_name, t.params FROM lab_orders o JOIN lab_tests t ON t.id=o.test_id WHERE o.id=?`).get(id);
}

function mount(app, ctx) {
  const { auth, notify } = ctx;
  init();

  // ---- lab: critical call-back, tech verify, pathologist authorise -----------
  app.get('/api/lab/pending-verification', auth(['lab', 'admin', 'doctor']), (req, res) => {
    const rows = db().prepare(`SELECT o.id, o.barcode, o.reported_at, o.verified_at, o.authorised_at, p.name patient, p.uhid, t.name test_name
      FROM lab_orders o JOIN patients p ON p.id=o.patient_id JOIN lab_tests t ON t.id=o.test_id
      WHERE o.reported_at IS NOT NULL ORDER BY o.id DESC LIMIT 100`).all();
    res.json({ rows, awaiting_verify: rows.filter((r) => !r.verified_at).length, awaiting_authorise: rows.filter((r) => r.verified_at && !r.authorised_at).length });
  });
  app.post('/api/lab/orders/:id/verify', auth(['lab', 'admin']), (req, res) => {
    const o = labOrder(Number(req.params.id));
    if (!o) return res.status(404).json({ error: 'Order nahi mila' });
    if (!o.reported_at) return res.status(400).json({ error: 'Pehle results daalein' });
    db().prepare('UPDATE lab_orders SET verified_by=?, verified_at=? WHERE id=?').run(req.user.id, nowIso(), o.id);
    audit(req.user.id, 'lab-verify', 'lab_order', o.id);
    res.json({ ok: true, next: 'Pathologist authorisation chahiye' });
  });
  app.post('/api/lab/orders/:id/authorise', auth(['doctor', 'admin']), (req, res) => {
    const o = labOrder(Number(req.params.id));
    if (!o) return res.status(404).json({ error: 'Order nahi mila' });
    if (!o.verified_at) return res.status(409).json({ error: 'Technician verification ke bina authorise nahi ho sakta' });
    if (Number(o.verified_by) === Number(req.user.id)) return res.status(409).json({ error: 'Do alag log chahiye: verify karne wala authorise nahi kar sakta' });
    db().prepare('UPDATE lab_orders SET authorised_by=?, authorised_at=?, status=? WHERE id=?').run(req.user.id, nowIso(), 'authorised', o.id);
    audit(req.user.id, 'lab-authorise', 'lab_order', o.id);
    res.json({ ok: true });
  });
  app.post('/api/lab/orders/:id/critical-callback', auth(['lab', 'doctor', 'admin', 'nurse']), (req, res) => {
    const o = labOrder(Number(req.params.id));
    if (!o) return res.status(404).json({ error: 'Order nahi mila' });
    const b = req.body || {};
    if (!b.called_to || !b.read_back) return res.status(400).json({ error: 'Kisko bataya aur read-back dono likhein' });
    db().prepare('UPDATE lab_orders SET critical_called_to=?, critical_called_at=?, critical_called_by=?, critical_readback=? WHERE id=?')
      .run(b.called_to, nowIso(), req.user.id, b.read_back, o.id);
    audit(req.user.id, 'critical-callback', 'lab_order', o.id, b.called_to);
    const p = db().prepare('SELECT name, phone FROM patients WHERE id=?').get(o.patient_id) || {};
    if (p.phone && notify) notify(p.phone, `Yash Clinic: ${o.test_name} ke results critical hain. Doctor se turant milein ya call karein.`, o.patient_id);
    res.json({ ok: true });
  });
  app.get('/api/lab/critical-log', auth(['lab', 'admin', 'doctor']), (req, res) => {
    const rows = db().prepare(`SELECT o.id, o.barcode, o.test_name, o.critical_called_to, o.critical_called_at, o.critical_readback, u.name by_name
      FROM (SELECT o.*, t.name test_name FROM lab_orders o JOIN lab_tests t ON t.id=o.test_id) o LEFT JOIN users u ON u.id=o.critical_called_by
      WHERE o.critical_called_at IS NOT NULL ORDER BY o.id DESC LIMIT 200`).all();
    res.json(rows);
  });

  // ---- consent forms ---------------------------------------------------------
  app.get('/api/consents', auth(), (req, res) => res.json(db().prepare('SELECT * FROM consent_forms WHERE patient_id=? ORDER BY id DESC').all(Number(req.query.patient_id))));
  app.post('/api/consents', auth(['doctor', 'nurse', 'reception', 'admin']), (req, res) => {
    init();
    const b = req.body || {};
    if (!b.patient_id || !b.procedure) return res.status(400).json({ error: 'patient_id aur procedure chahiye' });
    const body = b.body || `Main, ${b.patient_name || 'patient'}, ${b.procedure} ke liye apni sahmati deta/deti hoon. Mujhe iske fayde, jokhim aur vikalp samjhaye gaye hain aur maine sab prashn poochh liye hain.`;
    const r = db().prepare('INSERT INTO consent_forms(patient_id,procedure,body,risks,signature,witness,signed_at,created_by) VALUES(?,?,?,?,?,?,?,?)')
      .run(b.patient_id, b.procedure, body, b.risks || null, b.signature || null, b.witness || null, b.signed_at || nowIso(), req.user.id);
    audit(req.user.id, 'consent', 'patient', Number(b.patient_id), b.procedure);
    res.json({ ok: true, id: r.lastInsertRowid });
  });
  app.get('/api/consents/:id/pdf', auth(), (req, res) => {
    const c = db().prepare('SELECT * FROM consent_forms WHERE id=?').get(Number(req.params.id));
    if (!c) return res.status(404).json({ error: 'Not found' });
    const p = db().prepare('SELECT * FROM patients WHERE id=?').get(c.patient_id) || {};
    const clinic = db().prepare('SELECT * FROM clinics WHERE id=1').get() || {};
    const d = new PDF({ size: 'A5', margin: 34 });
    const W = d.width - 68;
    d.badge(34, 30, 22);
    d.text(clinic.name || 'Yash Clinic', 64, 38, { size: 15, bold: true });
    d.text(`${clinic.address || ''}`, 64, 54, { size: 8, color: [0.36, 0.44, 0.57] });
    d.text('INFORMED CONSENT', 34, 92, { size: 12, bold: true, color: [0.05, 0.31, 0.64] });
    d.hr(34, 104, d.width - 34);
    d.text(`Patient: ${p.name || ''}   UHID: ${p.uhid || ''}   Age/Sex: ${p.age || ''} / ${p.gender || ''}`, 34, 122, { size: 9 });
    d.text(`Procedure: ${c.procedure}`, 34, 138, { size: 9, bold: true });
    d.text(`Date: ${String(c.signed_at || '').slice(0, 10)}`, 34, 152, { size: 9 });
    d.paragraph(c.body || '', 34, 172, { size: 9, width: W, lineHeight: 13 });
    if (c.risks) d.paragraph('Risks explained: ' + c.risks, 34, d.y + 6, { size: 9, width: W, color: [0.7, 0.11, 0.12] });
    d.hr(34, d.height - 96, d.width - 34);
    d.text(`Patient / attendant signature: ${c.signature || '________________'}`, 34, d.height - 82, { size: 9 });
    d.text(`Witness: ${c.witness || '________________'}`, 34, d.height - 66, { size: 9 });
    d.text('Signed in the clinic. Copy kept in the patient record.', 34, d.height - 40, { size: 7.5, color: [0.55, 0.63, 0.74] });
    pdfHeaders(res, `consent-${c.id}.pdf`);
    res.send(d.build());
  });

  // ---- referral letter -------------------------------------------------------
  app.get('/api/visits/:id/referral.pdf', auth(['doctor', 'admin']), (req, res) => {
    const v = db().prepare('SELECT * FROM visits WHERE id=?').get(Number(req.params.id));
    if (!v) return res.status(404).json({ error: 'Visit nahi mila' });
    const p = db().prepare('SELECT * FROM patients WHERE id=?').get(v.patient_id) || {};
    const doc = db().prepare('SELECT * FROM users WHERE id=?').get(v.doctor_id) || {};
    const clinic = db().prepare('SELECT * FROM clinics WHERE id=1').get() || {};
    const rx = db().prepare('SELECT * FROM prescriptions WHERE visit_id=? ORDER BY id DESC LIMIT 1').get(v.id);
    const items = rx ? parse(rx.items, []) : [];
    const vit = db().prepare('SELECT * FROM vitals WHERE patient_id=? ORDER BY id DESC LIMIT 1').get(p.id) || {};
    const to = String(req.query.to || '');
    const d = new PDF({ size: 'A4', margin: 46 });
    const W = d.width - 92;
    d.badge(46, 34, 24);
    d.text(clinic.name || 'Yash Clinic', 78, 42, { size: 16, bold: true });
    d.text(clinic.address || '', 78, 58, { size: 8, color: [0.36, 0.44, 0.57] });
    d.text(`${clinic.phone || ''}`, 78, 70, { size: 8, color: [0.36, 0.44, 0.57] });
    d.text('REFERRAL LETTER', 46, 104, { size: 13, bold: true, color: [0.05, 0.31, 0.64] });
    d.text(String(v.created_at || today()).slice(0, 10), d.width - 150, 104, { size: 9, color: [0.36, 0.44, 0.57] });
    d.hr(46, 118, d.width - 46);
    d.text('To', 46, 136, { size: 8, color: [0.55, 0.63, 0.74] });
    d.text(to || 'The Consultant concerned', 46, 150, { size: 10.5, bold: true });
    d.text(`Patient: ${p.name || ''}   UHID: ${p.uhid || ''}   ${p.age || ''}y / ${p.gender || ''}`, 46, 174, { size: 10 });
    d.text(`Referred by: ${doc.name || ''}${doc.reg_no ? ' (Reg. ' + doc.reg_no + ')' : ''}`, 46, 190, { size: 9 });
    d.text('Reason for referral', 46, 214, { size: 8, color: [0.55, 0.63, 0.74] });
    d.paragraph(String(req.query.reason || v.diagnosis || 'Further evaluation and management.'), 46, 228, { size: 10, width: W });
    let y = d.y + 14;
    d.text('Summary', 46, y, { size: 8, color: [0.55, 0.63, 0.74] }); y += 14;
    const summary = [
      v.diagnosis ? `Diagnosis: ${v.diagnosis}${v.icd10 ? ' (ICD-10 ' + v.icd10 + ')' : ''}` : null,
      p.chronic ? `Known chronic: ${p.chronic}` : null,
      p.allergies ? `Allergies: ${p.allergies}` : null,
      (vit.bp_sys || vit.pulse) ? `Last vitals: BP ${vit.bp_sys || '-'}/${vit.bp_dia || '-'}, pulse ${vit.pulse || '-'}, SpO2 ${vit.spo2 || '-'}%, weight ${vit.weight || '-'}kg` : null,
      v.advice ? `Advice given: ${v.advice}` : null,
    ].filter(Boolean);
    summary.forEach((s) => { d.paragraph(s, 46, y, { size: 9.5, width: W, lineHeight: 13 }); y = d.y + 4; });
    if (items.length) {
      d.text('Medication at the time of referral', 46, y + 10, { size: 8, color: [0.55, 0.63, 0.74] });
      d.table({ x: 46, y: y + 24, widths: [W * 0.42, W * 0.24, W * 0.14, W * 0.2], header: ['Medicine', 'Dose', 'Days', 'Qty'], rows: items.map((i) => [i.name, i.dosage || '', String(i.days || ''), String(i.qty || '')]), size: 8.5 });
    }
    d.text('Thank you for seeing this patient.', 46, d.height - 96, { size: 9.5 });
    d.text(`${doc.name || ''}`, 46, d.height - 72, { size: 10, bold: true });
    d.text(`${doc.specialty || ''}${doc.reg_no ? ' • Reg. ' + doc.reg_no : ''}`, 46, d.height - 58, { size: 8, color: [0.36, 0.44, 0.57] });
    pdfHeaders(res, `referral-visit-${v.id}.pdf`);
    res.send(d.build());
  });

  // ---- autoclave + bio-medical waste + licences ------------------------------
  app.get('/api/compliance/autoclave', auth(['admin', 'nurse', 'lab']), (req, res) => {
    init();
    const from = req.query.from || today().slice(0, 8) + '01';
    res.json(db().prepare('SELECT a.*, u.name by_name FROM autoclave_log a LEFT JOIN users u ON u.id=a.created_by WHERE a.run_on >= ? ORDER BY a.id DESC LIMIT 200').all(from));
  });
  app.post('/api/compliance/autoclave', auth(['nurse', 'lab', 'admin']), (req, res) => {
    init();
    const b = req.body || {};
    if (!b.cycle_no) return res.status(400).json({ error: 'Cycle number chahiye' });
    const r = db().prepare('INSERT INTO autoclave_log(run_on,cycle_no,machine,temperature,pressure,minutes,indicator,operator,load_items,notes,created_by) VALUES(?,?,?,?,?,?,?,?,?,?,?)')
      .run(b.run_on || today(), b.cycle_no, b.machine || null, b.temperature || null, b.pressure || null, b.minutes || null, b.indicator || 'pass', b.operator || null, b.load_items || null, b.notes || null, req.user.id);
    audit(req.user.id, 'autoclave', 'cycle', r.lastInsertRowid, b.cycle_no);
    res.json({ ok: true, id: r.lastInsertRowid });
  });
  app.get('/api/compliance/bmw', auth(['admin', 'nurse', 'lab']), (req, res) => {
    init();
    res.json(db().prepare('SELECT * FROM bmw_log ORDER BY id DESC LIMIT 200').all());
  });
  app.post('/api/compliance/bmw', auth(['nurse', 'lab', 'admin']), (req, res) => {
    init();
    const b = req.body || {};
    if (!b.category || !b.weight_kg) return res.status(400).json({ error: 'Category aur weight chahiye' });
    const r = db().prepare('INSERT INTO bmw_log(date,category,weight_kg,bags,vendor,manifest_no,handed_to,notes,created_by) VALUES(?,?,?,?,?,?,?,?,?)')
      .run(b.date || today(), b.category, b.weight_kg, b.bags || null, b.vendor || null, b.manifest_no || null, b.handed_to || null, b.notes || null, req.user.id);
    audit(req.user.id, 'bmw', 'handover', r.lastInsertRowid, b.manifest_no || b.category);
    res.json({ ok: true, id: r.lastInsertRowid });
  });
  app.get('/api/compliance/licences', auth(['admin']), (req, res) => {
    init();
    const soon = new Date(Date.now() + 30 * 86400000).toISOString().slice(0, 10);
    res.json(db().prepare("SELECT * FROM licences ORDER BY COALESCE(expires_on,'9999')").all()
      .map((l) => ({ ...l, alert: l.expires_on ? (l.expires_on < today() ? 'expired' : l.expires_on <= soon ? 'expiring' : null) : null })));
  });
  app.post('/api/compliance/licences', auth(['admin']), (req, res) => {
    init();
    const b = req.body || {};
    if (!b.name) return res.status(400).json({ error: 'Licence ka naam chahiye' });
    const r = db().prepare('INSERT INTO licences(name,authority,number,issued_on,expires_on,owner,file_uri,notes) VALUES(?,?,?,?,?,?,?,?)')
      .run(b.name, b.authority || null, b.number || null, b.issued_on || null, b.expires_on || null, b.owner || null, b.file_uri || null, b.notes || null);
    res.json({ ok: true, id: r.lastInsertRowid });
  });
  app.put('/api/compliance/licences/:id', auth(['admin']), (req, res) => {
    const b = req.body || {};
    const l = db().prepare('SELECT * FROM licences WHERE id=?').get(Number(req.params.id));
    if (!l) return res.status(404).json({ error: 'Not found' });
    db().prepare('UPDATE licences SET name=?, authority=?, number=?, issued_on=?, expires_on=?, owner=?, notes=? WHERE id=?')
      .run(b.name ?? l.name, b.authority ?? l.authority, b.number ?? l.number, b.issued_on ?? l.issued_on, b.expires_on ?? l.expires_on, b.owner ?? l.owner, b.notes ?? l.notes, l.id);
    res.json({ ok: true });
  });
  app.get('/api/compliance/alerts', auth(['admin']), (req, res) => {
    init();
    const soon = new Date(Date.now() + 30 * 86400000).toISOString().slice(0, 10);
    const lic = db().prepare('SELECT * FROM licences WHERE expires_on IS NOT NULL AND expires_on <= ? ORDER BY expires_on').all(soon);
    const lastAuto = db().prepare('SELECT * FROM autoclave_log ORDER BY id DESC LIMIT 1').get();
    const lastBmw = db().prepare('SELECT * FROM bmw_log ORDER BY id DESC LIMIT 1').get();
    const stale = (d) => !d || (Date.now() - new Date(d + 'T00:00:00Z').getTime()) > 3 * 86400000;
    res.json({
      licences: lic.map((l) => ({ ...l, days: Math.round((new Date(l.expires_on) - new Date(today())) / 86400000) })),
      autoclave_stale: stale(lastAuto && lastAuto.run_on), last_autoclave: lastAuto || null,
      bmw_stale: stale(lastBmw && lastBmw.date), last_bmw: lastBmw || null,
    });
  });

  // ---- DPDP data-rights desk -------------------------------------------------
  app.get('/api/dpdp/notice', auth(['admin']), (req, res) => {
    init();
    const row = db().prepare("SELECT value FROM settings WHERE key='dpdp'").get();
    const cfg = row ? parse(row.value, {}) : {};
    res.json({
      notice: cfg.notice || 'Hum aapka naam, mobile number, umar, medical history aur treatment records rakhte hain sirf aapke ilaaj ke liye, billing ke liye aur law ke hisaab se. Aapki sahmati ke bina kisi teesre ko nahi diya jaata. Aap kabhi bhi apna record dekh sakte hain, theek karwa sakte hain ya delete karwa sakte hain.',
      purposes: cfg.purposes || ['Treatment', 'Billing and insurance', 'Statutory registers', 'Appointment reminders'],
      retention_years: cfg.retention_years || 7,
      dpo_name: cfg.dpo_name || '', dpo_phone: cfg.dpo_phone || '', dpo_email: cfg.dpo_email || '',
    });
  });
  app.post('/api/dpdp/notice', auth(['admin']), (req, res) => {
    init();
    const b = req.body || {};
    const row = db().prepare("SELECT value FROM settings WHERE key='dpdp'").get();
    const cfg = { ...(row ? parse(row.value, {}) : {}), ...b };
    db().prepare("INSERT OR REPLACE INTO settings(key,value) VALUES('dpdp',?)").run(J(cfg));
    res.json({ ok: true });
  });
  app.get('/api/dpdp/requests', auth(['admin']), (req, res) => {
    init();
    res.json(db().prepare('SELECT r.*, p.name patient, p.uhid FROM data_requests r LEFT JOIN patients p ON p.id=r.patient_id ORDER BY r.id DESC LIMIT 200').all());
  });
  app.post('/api/dpdp/requests', auth(), (req, res) => {
    init();
    const b = req.body || {};
    if (!b.type) return res.status(400).json({ error: 'Request type chahiye' });
    const due = new Date(Date.now() + 30 * 86400000).toISOString().slice(0, 10);
    const r = db().prepare('INSERT INTO data_requests(patient_id,type,details,status,received_on,due_on) VALUES(?,?,?,?,?,?)')
      .run(b.patient_id || null, b.type, b.details || null, 'open', today(), due);
    audit(req.user.id, 'dpdp-request', 'data_request', r.lastInsertRowid, b.type);
    res.json({ ok: true, id: r.lastInsertRowid, due_on: due });
  });
  app.put('/api/dpdp/requests/:id', auth(['admin']), (req, res) => {
    const b = req.body || {};
    const r0 = db().prepare('SELECT * FROM data_requests WHERE id=?').get(Number(req.params.id));
    if (!r0) return res.status(404).json({ error: 'Not found' });
    db().prepare('UPDATE data_requests SET status=?, resolution=?, resolved_on=?, resolved_by=? WHERE id=?')
      .run(b.status || 'closed', b.resolution || r0.resolution, today(), req.user.id, r0.id);
    res.json({ ok: true });
  });
  app.get('/api/dpdp/breaches', auth(['admin']), (req, res) => {
    init();
    res.json(db().prepare('SELECT * FROM breach_log ORDER BY id DESC LIMIT 100').all());
  });
  app.post('/api/dpdp/breaches', auth(['admin']), (req, res) => {
    init();
    const b = req.body || {};
    if (!b.description) return res.status(400).json({ error: 'Kya hua likhein' });
    const r = db().prepare('INSERT INTO breach_log(occurred_on,discovered_on,description,affected_people,data_types,containment,reported_to,reported_on,created_by) VALUES(?,?,?,?,?,?,?,?,?)')
      .run(b.occurred_on || today(), b.discovered_on || today(), b.description, b.affected_people || null, b.data_types || null, b.containment || null, b.reported_to || null, b.reported_on || null, req.user.id);
    audit(req.user.id, 'breach', 'dpdp', r.lastInsertRowid);
    res.json({ ok: true, id: r.lastInsertRowid });
  });
  app.get('/api/dpdp/summary', auth(['admin']), (req, res) => {
    init();
    const d = db();
    const open = d.prepare("SELECT COUNT(*) n FROM data_requests WHERE status='open'").get().n;
    const breaches = d.prepare('SELECT COUNT(*) n FROM breach_log').get().n;
    const row = d.prepare("SELECT value FROM settings WHERE key='dpdp'").get();
    const cfg = row ? parse(row.value, {}) : {};
    const years = Number(cfg.retention_years || 7);
    const cutoff = new Date(Date.now() - years * 365 * 86400000).toISOString().slice(0, 10);
    const old = d.prepare('SELECT COUNT(*) n FROM visits WHERE date(created_at) < ?').get(cutoff).n;
    res.json({ open_requests: open, breaches, retention_years: years, retention_cutoff: cutoff, records_past_retention: old, dpo: { name: cfg.dpo_name || '', phone: cfg.dpo_phone || '', email: cfg.dpo_email || '' } });
  });
}

module.exports = { mount, CRITICAL_TEST };
