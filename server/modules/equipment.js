// Equipment register with calibration and AMC due alerts. A machine that drifts
// silently is worse than a machine that is down.
const { today, audit, ensureTable } = require('./util');

let ready = false;
function init() {
  if (ready) return;
  const d = require('../db').db;
  ensureTable(d, 'equipment', `(
    id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT, category TEXT, make TEXT, model TEXT, serial TEXT,
    location TEXT, vendor TEXT, vendor_phone TEXT, installed_on TEXT, warranty_till TEXT,
    amc_vendor TEXT, amc_till TEXT, last_calibration TEXT, calibration_due TEXT, status TEXT DEFAULT 'in_use',
    notes TEXT, created_at TEXT DEFAULT CURRENT_TIMESTAMP
  )`);
  ready = true;
}
function db() { init(); return require('../db').db; }

function withAlerts(rows) {
  const soon = new Date(Date.now() + 30 * 86400000).toISOString().slice(0, 10);
  return rows.map((r) => ({
    ...r,
    calibration_alert: r.calibration_due ? (r.calibration_due < today() ? 'overdue' : r.calibration_due <= soon ? 'due_soon' : null) : null,
    amc_alert: r.amc_till ? (r.amc_till < today() ? 'expired' : r.amc_till <= soon ? 'expiring' : null) : null,
    warranty_alert: r.warranty_till ? (r.warranty_till < today() ? 'expired' : null) : null,
  }));
}

function mount(app, ctx) {
  const { auth } = ctx;

  app.get('/api/equipment', auth(['admin', 'doctor', 'nurse', 'lab', 'pharmacy']), (req, res) => {
    const rows = withAlerts(db().prepare('SELECT * FROM equipment ORDER BY name').all());
    res.json({ rows, attention: rows.filter((r) => r.calibration_alert || r.amc_alert) });
  });

  app.post('/api/equipment', auth(['admin']), (req, res) => {
    const b = req.body || {};
    if (!b.name) return res.status(400).json({ error: 'Machine ka naam chahiye' });
    const d = db();
    const r = d.prepare(`INSERT INTO equipment(name,category,make,model,serial,location,vendor,vendor_phone,installed_on,warranty_till,amc_vendor,amc_till,last_calibration,calibration_due,status,notes)
      VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`).run(b.name, b.category || null, b.make || null, b.model || null, b.serial || null, b.location || null,
      b.vendor || null, b.vendor_phone || null, b.installed_on || null, b.warranty_till || null, b.amc_vendor || null, b.amc_till || null,
      b.last_calibration || null, b.calibration_due || null, b.status || 'in_use', b.notes || null);
    audit(d, req.user.id, 'create', 'equipment', r.lastInsertRowid, b.name);
    res.json(d.prepare('SELECT * FROM equipment WHERE id=?').get(r.lastInsertRowid));
  });

  app.post('/api/equipment/:id/calibrate', auth(['admin', 'lab', 'nurse']), (req, res) => {
    const d = db();
    const e = d.prepare('SELECT * FROM equipment WHERE id=?').get(req.params.id);
    if (!e) return res.status(404).json({ error: 'Not found' });
    const date = (req.body || {}).date || today();
    const next = new Date(new Date(date).getTime() + 365 * 86400000).toISOString().slice(0, 10);
    d.prepare('UPDATE equipment SET last_calibration=?, calibration_due=?, notes=? WHERE id=?')
      .run(date, next, (req.body || {}).note || e.notes, e.id);
    audit(d, req.user.id, 'calibrate', 'equipment', e.id, date);
    res.json(d.prepare('SELECT * FROM equipment WHERE id=?').get(e.id));
  });

  // Take the machines already talking to the clinic and register them.
  app.post('/api/equipment/seed-from-devices', auth(['admin']), (req, res) => {
    const d = db();
    const devs = d.prepare('SELECT * FROM devices').all();
    let added = 0;
    devs.forEach((v) => {
      const exists = d.prepare('SELECT 1 FROM equipment WHERE serial=? OR name=?').get(v.serial || v.name, v.name);
      if (exists) return;
      d.prepare('INSERT INTO equipment(name,category,make,model,serial,location,status,notes) VALUES(?,?,?,?,?,?,?,?)')
        .run(v.name, v.kind || v.category || 'device', v.make || null, v.model || null, v.serial || null, v.location || null, 'in_use', 'Registered from connected devices');
      added++;
    });
    res.json({ added, total: devs.length });
  });
}

module.exports = { mount, withAlerts };
