// Lab quality: Westgard rules on every QC run, and a rejection path that creates the
// recollection instead of losing the sample. An inspector asks for both.
const { ensureTable, ensureColumn } = require('./util');

module.exports = ({ app, db, auth, audit, J, parse, nowIso, today }) => {
  let ready = false;
  function init() {
    if (ready) return;
    ensureTable(db, 'lab_qc_runs', `(id INTEGER PRIMARY KEY AUTOINCREMENT, analyte TEXT, level TEXT DEFAULT 'normal',
      lot TEXT, instrument TEXT, value REAL, target_mean REAL, target_sd REAL, on_date TEXT DEFAULT CURRENT_TIMESTAMP,
      recorded_by INTEGER, note TEXT)`);
    ensureTable(db, 'lab_rejections', `(id INTEGER PRIMARY KEY AUTOINCREMENT, order_id INTEGER, patient_id INTEGER,
      reason TEXT, detail TEXT, rejected_by INTEGER, rejected_at TEXT DEFAULT CURRENT_TIMESTAMP,
      recollection_order_id INTEGER)`);
    ensureColumn(db, 'lab_orders', 'rejected_reason', 'TEXT');
    ready = true;
  }

  // Westgard: 1-3s, 2-2s, R-4s, 4-1s and 10x, judged against the run's own mean/SD.
  function judge(run, history) {
    const sd = Number(run.target_sd || 0), mean = Number(run.target_mean || 0), v = Number(run.value || 0);
    const z = sd ? (v - mean) / sd : 0;
    const zs = history.map((h) => (h.target_sd ? (Number(h.value) - Number(h.target_mean)) / Number(h.target_sd) : 0)).concat([z]);
    const rules = [];
    if (Math.abs(z) > 3) rules.push({ rule: '1-3s', text: 'One point beyond 3 SD: reject the run.' });
    const last2 = zs.slice(-2);
    if (last2.length === 2 && Math.abs(last2[0]) > 2 && Math.abs(last2[1]) > 2 && Math.sign(last2[0]) === Math.sign(last2[1])) rules.push({ rule: '2-2s', text: 'Two points beyond 2 SD on the same side: reject.' });
    if (last2.length === 2 && Math.abs(last2[0] - last2[1]) > 4) rules.push({ rule: 'R-4s', text: 'Range between two points above 4 SD: reject.' });
    const last4 = zs.slice(-4);
    if (last4.length === 4 && last4.every((x) => Math.abs(x) > 1) && last4.every((x) => Math.sign(x) === Math.sign(last4[0]))) rules.push({ rule: '4-1s', text: 'Four points beyond 1 SD on one side: warning.' });
    const last10 = zs.slice(-10);
    if (last10.length === 10 && last10.every((x) => Math.sign(x) === Math.sign(last10[0]))) rules.push({ rule: '10x', text: 'Ten points on one side of the mean: systematic bias.' });
    const reject = rules.some((r) => ['1-3s', '2-2s', 'R-4s'].includes(r.rule));
    return { z: Math.round(z * 100) / 100, rules, reject, band: reject ? 'reject' : rules.length ? 'warning' : 'in_control' };
  }

  app.post('/api/lab/qc', auth(['lab', 'admin']), (req, res) => {
    init();
    const b = req.body || {};
    if (!b.analyte || b.value == null) return res.status(400).json({ error: 'Analyte aur value chahiye' });
    const history = db.prepare('SELECT * FROM lab_qc_runs WHERE analyte=? AND level=? ORDER BY id DESC LIMIT 9').all(b.analyte, b.level || 'normal').reverse();
    const r = db.prepare('INSERT INTO lab_qc_runs(analyte,level,lot,instrument,value,target_mean,target_sd,on_date,recorded_by,note) VALUES(?,?,?,?,?,?,?,?,?,?)')
      .run(b.analyte, b.level || 'normal', b.lot || null, b.instrument || null, Number(b.value), Number(b.target_mean || 0), Number(b.target_sd || 0), b.on_date || nowIso(), req.user.id, b.note || null);
    const run = db.prepare('SELECT * FROM lab_qc_runs WHERE id=?').get(r.lastInsertRowid);
    const verdict = judge(run, history);
    if (verdict.reject) {
      audit(req.user.id, 'qc-reject', 'lab_qc', run.id, `${b.analyte} ${b.value}`);
      if (global.__alarms) { try { global.__alarms.raise({ kind: 'qc', severity: 'warn', title: `QC rejected · ${b.analyte}`, body: verdict.rules.map((x) => x.rule).join(', '), source: 'lab-qc' }); } catch (_) {} }
    }
    res.json({ run, verdict });
  });

  app.get('/api/lab/qc/:analyte', auth(['lab', 'admin', 'doctor']), (req, res) => {
    init();
    const level = req.query.level || 'normal';
    const runs = db.prepare('SELECT * FROM lab_qc_runs WHERE analyte=? AND level=? ORDER BY id DESC LIMIT 30').all(req.params.analyte, level).reverse();
    const last = runs[runs.length - 1] || null;
    const mean = last ? Number(last.target_mean) : 0;
    const sd = last ? Number(last.target_sd) : 0;
    res.json({
      analyte: req.params.analyte, level, runs,
      mean, sd, upper2: mean + 2 * sd, lower2: mean - 2 * sd, upper3: mean + 3 * sd, lower3: mean - 3 * sd,
      verdict: last ? judge(last, runs.slice(0, -1)) : null,
      out_of_control: runs.filter((r) => judge(r, []).reject).length,
    });
  });

  app.get('/api/lab/qc', auth(['lab', 'admin', 'doctor']), (req, res) => {
    init();
    const analytes = db.prepare('SELECT DISTINCT analyte FROM lab_qc_runs ORDER BY analyte').all().map((a) => a.analyte);
    const rows = analytes.map((a) => {
      const runs = db.prepare("SELECT * FROM lab_qc_runs WHERE analyte=? ORDER BY id DESC LIMIT 30").all(a).reverse();
      const last = runs[runs.length - 1];
      return { analyte: a, runs: runs.length, last_value: last ? last.value : null, last_at: last ? last.on_date : null, verdict: last ? judge(last, runs.slice(0, -1)) : null };
    });
    res.json({ analytes: rows, rejected: rows.filter((r) => r.verdict && r.verdict.reject).length });
  });

  // Rejection with a reason, and the recollection order created in the same breath.
  app.post('/api/lab/orders/:id/reject', auth(['lab', 'admin']), (req, res) => {
    init();
    const o = db.prepare('SELECT * FROM lab_orders WHERE id=?').get(req.params.id);
    if (!o) return res.status(404).json({ error: 'Order nahi mila' });
    const b = req.body || {};
    const reason = b.reason || 'haemolysed';
    const bc = 'LB' + Date.now().toString().slice(-7);
    const re = db.prepare('INSERT INTO lab_orders(visit_id,patient_id,doctor_id,test_id,barcode) VALUES(?,?,?,?,?)')
      .run(o.visit_id || null, o.patient_id, o.doctor_id || null, o.test_id, bc);
    db.prepare("UPDATE lab_orders SET status='rejected', rejected_reason=? WHERE id=?").run(reason, o.id);
    const r = db.prepare('INSERT INTO lab_rejections(order_id,patient_id,reason,detail,rejected_by,recollection_order_id) VALUES(?,?,?,?,?,?)')
      .run(o.id, o.patient_id, reason, b.detail || null, req.user.id, re.lastInsertRowid);
    audit(req.user.id, 'lab-reject', 'lab_order', o.id, reason);
    res.json({ rejection: db.prepare('SELECT * FROM lab_rejections WHERE id=?').get(r.lastInsertRowid), recollection: { id: re.lastInsertRowid, barcode: bc } });
  });

  app.get('/api/lab/rejections', auth(['lab', 'admin', 'doctor']), (req, res) => {
    init();
    const rows = db.prepare(`SELECT r.*, p.name patient_name, p.uhid, t.name test_name, u.name rejected_by_name
      FROM lab_rejections r LEFT JOIN patients p ON p.id=r.patient_id LEFT JOIN lab_tests t ON t.id=(SELECT test_id FROM lab_orders o WHERE o.id=r.order_id)
      LEFT JOIN users u ON u.id=r.rejected_by ORDER BY r.id DESC LIMIT 200`).all();
    const byReason = {};
    rows.forEach((r) => { byReason[r.reason] = (byReason[r.reason] || 0) + 1; });
    res.json({ rows, total: rows.length, by_reason: byReason });
  });
};
