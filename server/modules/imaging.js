// Imaging and text reports: an X-ray, a USG or an ECG interpretation is not a
// column of numbers, so the lab could not submit one. Here the lab writes findings
// and an impression, attaches the film or PDF, and the report lands on the doctor's
// Lab Results and in the patient's own records with the patient's details.
const { ensureTable, ensureColumn } = require('./util');

module.exports = ({ app, db, auth, audit, notify, J, parse, nowIso, patientOut }) => {
  let ready = false;
  function init() {
    if (ready) return;
    ensureColumn(db, 'lab_tests', 'kind', "TEXT DEFAULT 'pathology'");
    ensureColumn(db, 'lab_orders', 'findings', 'TEXT');
    ensureColumn(db, 'lab_orders', 'impression', 'TEXT');
    ensureColumn(db, 'lab_orders', 'reported_by_name', 'TEXT');
    ensureTable(db, 'lab_attachments', `(id INTEGER PRIMARY KEY AUTOINCREMENT, order_id INTEGER, patient_id INTEGER,
      title TEXT, mime TEXT, bytes INTEGER, file TEXT, uploaded_by INTEGER, created_at TEXT DEFAULT CURRENT_TIMESTAMP)`);
    // Imaging and interpretation tests: no numeric params, a written report instead.
    const have = db.prepare("SELECT COUNT(*) n FROM lab_tests WHERE kind='imaging'").get().n;
    if (!have) {
      const ins = db.prepare('INSERT INTO lab_tests(name,price,params,kind) VALUES(?,?,?,?)');
      ins.run('Chest X-Ray (PA view)', 400, J([]), 'imaging');
      ins.run('X-Ray Limb / Joint', 350, J([]), 'imaging');
      ins.run('USG Abdomen', 700, J([]), 'imaging');
      ins.run('USG Whole Abdomen', 900, J([]), 'imaging');
      ins.run('ECG (12-lead interpretation)', 250, J([]), 'imaging');
      ins.run('Dental X-Ray (RVG)', 300, J([]), 'imaging');
    }
    ready = true;
  }

  const kindOf = (testId) => {
    const t = db.prepare('SELECT kind, params FROM lab_tests WHERE id=?').get(testId);
    if (!t) return 'pathology';
    if (t.kind === 'imaging') return 'imaging';
    const params = parse(t.params, []);
    return params.length ? 'pathology' : 'imaging';
  };

  // ------------------------------------------------ the report the lab writes ---
  app.post('/api/lab/orders/:id/report-text', auth(['lab', 'admin', 'doctor']), (req, res) => {
    init();
    const o = db.prepare('SELECT o.*, t.name test_name FROM lab_orders o JOIN lab_tests t ON t.id=o.test_id WHERE o.id=?').get(Number(req.params.id));
    if (!o) return res.status(404).json({ error: 'Order nahi mila' });
    const b = req.body || {};
    const findings = String(b.findings || '').trim();
    const impression = String(b.impression || '').trim();
    if (findings.length < 3 && impression.length < 3) return res.status(400).json({ error: 'Findings ya impression likhein' });
    const by = String(b.reported_by || '').trim() || (db.prepare('SELECT name FROM users WHERE id=?').get(req.user.id) || {}).name || '';
    db.prepare("UPDATE lab_orders SET findings=?, impression=?, reported_by_name=?, status='reported', reported_at=?, source='manual' WHERE id=?")
      .run(findings || null, impression || null, by || null, nowIso(), o.id);
    const p = db.prepare('SELECT * FROM patients WHERE id=?').get(o.patient_id);
    if (o.doctor_id) notify(db.prepare('SELECT phone FROM users WHERE id=?').get(o.doctor_id)?.phone, `${o.test_name} report ready: ${p.name} (${p.uhid}).`, o.patient_id);
    notify(p.phone, `${o.test_name} report ready hai. App ke "My papers" mein dekh sakte hain.`, p.id);
    audit(req.user.id, 'lab_report', 'lab_order', o.id, J({ patient: p.uhid, test: o.test_name, impression: impression.slice(0, 80) }));
    res.json({ ok: true, id: o.id, status: 'reported' });
  });

  // ------------------------------------------- the film / scan / PDF attachment ---
  app.post('/api/lab/orders/:id/attach', auth(['lab', 'admin']), (req, res) => {
    init();
    const o = db.prepare('SELECT o.*, t.name test_name FROM lab_orders o JOIN lab_tests t ON t.id=o.test_id WHERE o.id=?').get(Number(req.params.id));
    if (!o) return res.status(404).json({ error: 'Order nahi mila' });
    const b = req.body || {};
    const file = String(b.file || '');
    if (file.length < 60) return res.status(400).json({ error: 'File khaali hai' });
    if (file.length > 8 * 1024 * 1024 * 1.4) return res.status(413).json({ error: 'File 8 MB se badi hai' });
    const mime = String(b.mime || (file.startsWith('data:application/pdf') ? 'application/pdf' : 'image/jpeg'));
    const bytes = Math.round(file.replace(/^data:[^,]+,/, '').length * 0.75);
    const title = String(b.title || '').trim() || `${o.test_name} film`;
    const enc = require('./security').encryptDataUri(file);
    let stored = enc;
    try { stored = require('./reliability').putEncryptedString(enc).uri; } catch (_) { /* keep inline when storage is off */ }
    const r = db.prepare('INSERT INTO lab_attachments(order_id,patient_id,title,mime,bytes,file,uploaded_by) VALUES(?,?,?,?,?,?,?)')
      .run(o.id, o.patient_id, title, mime, bytes, stored, req.user.id);
    // also into the case study timeline so the doctor sees it with the visit
    db.prepare('INSERT INTO documents(patient_id,visit_id,kind,title,content,source) VALUES(?,?,?,?,?,?)')
      .run(o.patient_id, o.visit_id || null, 'lab-image', title, J({ lab_attachment_id: r.lastInsertRowid, order_id: o.id, test: o.test_name, mime }), 'lab');
    audit(req.user.id, 'lab_attach', 'lab_order', o.id, J({ patient: o.patient_id, title, mime, bytes }));
    res.json({ id: r.lastInsertRowid, ok: true, bytes, mime });
  });

  app.get('/api/lab/orders/:id/attachments', auth(), (req, res) => {
    init();
    const o = db.prepare('SELECT patient_id FROM lab_orders WHERE id=?').get(Number(req.params.id));
    if (!o) return res.status(404).json({ error: 'Order nahi mila' });
    if (req.user.role === 'patient') {
      const own = db.prepare('SELECT 1 FROM patients p JOIN patients me ON me.phone=p.phone WHERE me.user_id=? AND p.id=?').get(req.user.id, o.patient_id);
      if (!own) return res.status(403).json({ error: 'Yeh aapki report nahi hai' });
    }
    res.json(db.prepare('SELECT id,title,mime,bytes,created_at FROM lab_attachments WHERE order_id=? ORDER BY id').all(Number(req.params.id)));
  });

  app.get('/api/lab/attachments/:id/file', auth(), (req, res) => {
    init();
    const a = db.prepare('SELECT * FROM lab_attachments WHERE id=?').get(Number(req.params.id));
    if (!a) return res.status(404).json({ error: 'File nahi mili' });
    if (req.user.role === 'patient') {
      const own = db.prepare('SELECT 1 FROM patients p JOIN patients me ON me.phone=p.phone WHERE me.user_id=? AND p.id=?').get(req.user.id, a.patient_id);
      if (!own) return res.status(403).json({ error: 'Yeh aapki report nahi hai' });
    }
    let stored = a.file || '';
    let mime = a.mime || 'application/octet-stream';
    try {
      if (String(stored).startsWith('file:')) stored = require('./reliability').getEncryptedString(stored);
      const m = /^data:([^;,]+)?(;base64)?,/.exec(String(stored));
      if (m && m[1]) mime = m[1];
    } catch (_) { /* fall through to the decryptor */ }
    let buf;
    try { buf = require('./security').decryptToBuffer(stored); } catch (e) {
      return res.status(500).json({ error: 'File padhi nahi ja saki: ' + e.message });
    }
    if (!buf || !buf.length) return res.status(500).json({ error: 'File khaali hai' });
    res.setHeader('Content-Type', mime);
    res.setHeader('Content-Disposition', `inline; filename="report-${a.id}"`);
    res.send(buf);
  });

  // The lab worklist needs the report text and a count of attached films.
  app.get('/api/lab/orders/:id/full', auth(), (req, res) => {
    init();
    const o = db.prepare(`SELECT o.*, t.name test_name, t.kind test_kind, t.params, p.name patient_name, p.uhid, p.age, p.gender, p.phone
      FROM lab_orders o JOIN lab_tests t ON t.id=o.test_id JOIN patients p ON p.id=o.patient_id WHERE o.id=?`).get(Number(req.params.id));
    if (!o) return res.status(404).json({ error: 'Order nahi mila' });
    res.json({
      ...o, params: parse(o.params, []), results: parse(o.results, []), report_kind: kindOf(o.test_id),
      attachments: db.prepare('SELECT id,title,mime,bytes,created_at FROM lab_attachments WHERE order_id=? ORDER BY id').all(o.id),
    });
  });

  // Patient's own imaging reports, with the impression and the film ids.
  app.get('/api/my/lab', auth(['patient']), (req, res) => {
    init();
    const me = db.prepare('SELECT id FROM patients WHERE user_id=?').get(req.user.id);
    if (!me) return res.status(404).json({ error: 'Record nahi mila' });
    const rows = db.prepare(`SELECT o.id, o.status, o.created_at, o.reported_at, o.findings, o.impression, o.reported_by_name,
        t.name test_name, t.kind test_kind FROM lab_orders o JOIN lab_tests t ON t.id=o.test_id
      WHERE o.patient_id=? ORDER BY o.id DESC`).all(me.id);
    res.json(rows.map((o) => ({ ...o, attachments: db.prepare('SELECT id,title,mime FROM lab_attachments WHERE order_id=?').all(o.id) })));
  });

  init();
  return { kindOf };
};
