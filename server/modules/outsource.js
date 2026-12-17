// Tests sent out to a bigger lab (SRL, Dr Lal, Metropolis): what it cost us, what we
// charged, how long the report took, and which referral lab is actually worth it.
const { ensureTable, ensureColumn } = require('./util');

const LABS = ['SRL', 'Dr Lal PathLabs', 'Metropolis', 'Thyrocare', 'Local reference lab'];

module.exports = ({ app, db, auth, audit, parse, nowIso, today }) => {
  let ready = false;
  function init() {
    if (ready) return;
    ensureTable(db, 'outsourced_tests', `(id INTEGER PRIMARY KEY AUTOINCREMENT, patient_id INTEGER, order_id INTEGER,
      test_name TEXT NOT NULL, lab TEXT, cost REAL DEFAULT 0, price REAL DEFAULT 0, sent_on TEXT DEFAULT CURRENT_TIMESTAMP,
      expected_on TEXT, received_on TEXT, status TEXT DEFAULT 'sent', awb TEXT, report_ref TEXT, note TEXT, created_by INTEGER)`);
    ensureColumn(db, 'outsourced_tests', 'tat_hours', 'REAL');
    ready = true;
  }
  const hours = (a, b) => {
    const t1 = Date.parse(a), t2 = Date.parse(b);
    return isNaN(t1) || isNaN(t2) ? null : Math.round(((t2 - t1) / 3600000) * 10) / 10;
  };
  const out = (r) => ({ ...r, margin: Math.round((Number(r.price || 0) - Number(r.cost || 0)) * 100) / 100, tat_hours: r.received_on ? hours(r.sent_on, r.received_on) : null, overdue: r.status !== 'received' && r.expected_on ? r.expected_on < today() : false });

  app.get('/api/labs/outsource', auth(['lab', 'admin', 'doctor']), (req, res) => res.json({ labs: LABS }));

  app.post('/api/lab/outsource', auth(['lab', 'admin']), (req, res) => {
    init();
    const b = req.body || {};
    if (!b.patient_id || !b.test_name) return res.status(400).json({ error: 'Patient aur test chahiye' });
    const r = db.prepare('INSERT INTO outsourced_tests(patient_id,order_id,test_name,lab,cost,price,sent_on,expected_on,status,awb,note,created_by) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)')
      .run(b.patient_id, b.order_id || null, String(b.test_name).trim(), b.lab || LABS[0], Number(b.cost || 0), Number(b.price || 0),
      b.sent_on || nowIso(), b.expected_on || null, b.status || 'sent', b.awb || null, b.note || null, req.user.id);
    audit(req.user.id, 'lab-outsource', 'patient', b.patient_id, `${b.test_name} → ${b.lab || LABS[0]}`);
    res.json(out(db.prepare('SELECT * FROM outsourced_tests WHERE id=?').get(r.lastInsertRowid)));
  });

  app.get('/api/lab/outsource', auth(['lab', 'admin', 'doctor']), (req, res) => {
    init();
    let sql = `SELECT o.*, p.name patient_name, p.uhid FROM outsourced_tests o LEFT JOIN patients p ON p.id=o.patient_id`;
    const a = [];
    if (req.query.status) { sql += ' WHERE o.status=?'; a.push(req.query.status); }
    const rows = db.prepare(sql + ' ORDER BY o.id DESC LIMIT 300').all(...a).map(out);
    const pending = rows.filter((r) => r.status !== 'received');
    const byLab = {};
    rows.forEach((r) => {
      const k = r.lab || '—';
      byLab[k] = byLab[k] || { lab: k, tests: 0, cost: 0, revenue: 0, margin: 0, tat_hours: [] };
      byLab[k].tests += 1; byLab[k].cost += Number(r.cost || 0); byLab[k].revenue += Number(r.price || 0);
      if (r.tat_hours != null) byLab[k].tat_hours.push(r.tat_hours);
    });
    const summary = Object.values(byLab).map((l) => ({ lab: l.lab, tests: l.tests, cost: Math.round(l.cost), revenue: Math.round(l.revenue), margin: Math.round(l.revenue - l.cost), avg_tat_hours: l.tat_hours.length ? Math.round((l.tat_hours.reduce((s, x) => s + x, 0) / l.tat_hours.length) * 10) / 10 : null }));
    res.json({ rows, pending: pending.length, overdue: rows.filter((r) => r.overdue).length, summary });
  });

  app.patch('/api/lab/outsource/:id', auth(['lab', 'admin']), (req, res) => {
    init();
    const b = req.body || {};
    const r = db.prepare('SELECT * FROM outsourced_tests WHERE id=?').get(req.params.id);
    if (!r) return res.status(404).json({ error: 'Record nahi mila' });
    const received = b.status === 'received' ? (b.received_on || nowIso()) : r.received_on;
    db.prepare('UPDATE outsourced_tests SET status=COALESCE(?,status), received_on=?, report_ref=COALESCE(?,report_ref), note=COALESCE(?,note), tat_hours=? WHERE id=?')
      .run(b.status || null, received, b.report_ref || null, b.note || null, received ? hours(r.sent_on, received) : null, r.id);
    res.json(out(db.prepare('SELECT * FROM outsourced_tests WHERE id=?').get(r.id)));
  });
};
