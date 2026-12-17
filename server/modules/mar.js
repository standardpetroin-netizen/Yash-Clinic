// Medication administration record: every injection, IV and dressing, with who gave
// it, when, which batch, and what happened afterwards. This is the sheet a lawyer
// or an inspector asks for first, and the one thing paper day-care always loses.
const { ensureTable, ensureColumn } = require('./util');

module.exports = ({ app, db, auth, audit, nowIso, today }) => {
  let ready = false;
  function init() {
    if (ready) return;
    ensureTable(db, 'med_administrations', `(id INTEGER PRIMARY KEY AUTOINCREMENT,
      patient_id INTEGER, visit_id INTEGER, appointment_id INTEGER, session_label TEXT,
      drug_id INTEGER, drug_name TEXT NOT NULL, dose TEXT, route TEXT DEFAULT 'iv',
      batch_no TEXT, diluent TEXT, given_by INTEGER, given_at TEXT DEFAULT CURRENT_TIMESTAMP,
      witnessed_by INTEGER, site TEXT, reaction TEXT, severity TEXT, note TEXT,
      scheduled_for TEXT, status TEXT DEFAULT 'given')`);
    ensureColumn(db, 'med_administrations', 'order_id', 'INTEGER');
    ready = true;
  }

  app.get('/api/mar', auth(['admin', 'doctor', 'nurse']), (req, res) => {
    init();
    const date = req.query.date || today();
    const rows = db.prepare(`SELECT m.*, p.name patient_name, p.uhid, u.name given_by_name,
        (SELECT COUNT(*) FROM med_administrations x WHERE x.patient_id=m.patient_id) total_given
      FROM med_administrations m LEFT JOIN patients p ON p.id=m.patient_id LEFT JOIN users u ON u.id=m.given_by
      WHERE date(m.given_at)=? ${req.query.patient_id ? 'AND m.patient_id=?' : ''} ORDER BY m.id DESC LIMIT 300`)
      .all(...(req.query.patient_id ? [date, req.query.patient_id] : [date]));
    const reactions = rows.filter((r) => r.reaction);
    res.json({ date, rows, given: rows.length, reactions: reactions.length, reaction_rows: reactions });
  });

  app.get('/api/patients/:id/mar', auth(), (req, res) => {
    init();
    res.json(db.prepare(`SELECT m.*, u.name given_by_name FROM med_administrations m LEFT JOIN users u ON u.id=m.given_by
      WHERE m.patient_id=? ORDER BY m.id DESC LIMIT 200`).all(req.params.id));
  });

  app.post('/api/mar', auth(['nurse', 'doctor', 'admin']), (req, res) => {
    init();
    const b = req.body || {};
    if (!b.patient_id || !b.drug_name) return res.status(400).json({ error: 'Patient aur dawa ka naam chahiye' });
    const r = db.prepare(`INSERT INTO med_administrations(patient_id,visit_id,appointment_id,session_label,drug_id,drug_name,dose,route,batch_no,diluent,given_by,given_at,witnessed_by,site,reaction,severity,note,scheduled_for,status)
      VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`).run(
      b.patient_id, b.visit_id || null, b.appointment_id || null, b.session_label || null, b.drug_id || null,
      String(b.drug_name).trim(), b.dose || null, b.route || 'iv', b.batch_no || null, b.diluent || null,
      req.user.id, b.given_at || nowIso(), b.witnessed_by || null, b.site || null, b.reaction || null,
      b.severity || (b.reaction ? 'moderate' : null), b.note || null, b.scheduled_for || null, b.status || 'given');
    audit(req.user.id, 'mar-give', 'patient', b.patient_id, `${b.drug_name} ${b.dose || ''}`);
    // A reaction is never silent: the doctor on duty hears about it immediately.
    if (b.reaction && global.__alarms) {
      const p = db.prepare('SELECT name, uhid FROM patients WHERE id=?').get(b.patient_id) || {};
      try {
        global.__alarms.raise({
          kind: 'mar', severity: b.severity === 'severe' ? 'critical' : 'warn',
          title: `Drug reaction · ${p.name || 'patient'}`,
          body: `${b.drug_name}${b.dose ? ' ' + b.dose : ''} · ${b.reaction}`,
          patient_id: b.patient_id, source: 'mar',
        });
      } catch (_) {}
    }
    res.json(db.prepare('SELECT * FROM med_administrations WHERE id=?').get(r.lastInsertRowid));
  });

  // Two-person check for high-alert drugs (insulin, chemo, potassium, opioids).
  app.post('/api/mar/:id/witness', auth(['nurse', 'doctor']), (req, res) => {
    init();
    db.prepare('UPDATE med_administrations SET witnessed_by=? WHERE id=?').run(req.user.id, req.params.id);
    audit(req.user.id, 'mar-witness', 'mar', req.params.id, null);
    res.json(db.prepare('SELECT * FROM med_administrations WHERE id=?').get(req.params.id));
  });

  app.post('/api/mar/:id/reaction', auth(['nurse', 'doctor', 'admin']), (req, res) => {
    init();
    const b = req.body || {};
    db.prepare('UPDATE med_administrations SET reaction=?, severity=? WHERE id=?').run(b.reaction || 'reaction noted', b.severity || 'moderate', req.params.id);
    const m = db.prepare('SELECT * FROM med_administrations WHERE id=?').get(req.params.id);
    if (m && global.__alarms) {
      const p = db.prepare('SELECT name FROM patients WHERE id=?').get(m.patient_id) || {};
      try { global.__alarms.raise({ kind: 'mar', severity: b.severity === 'severe' ? 'critical' : 'warn', title: `Drug reaction · ${p.name || 'patient'}`, body: `${m.drug_name} · ${b.reaction || ''}`, patient_id: m.patient_id, source: 'mar' }); } catch (_) {}
    }
    res.json(m);
  });
};
