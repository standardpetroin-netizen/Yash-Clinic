// Follow-up recall engine, no-show tracking, reschedule and patient feedback.
// The clinic's own list of "who should come back and hasn't" - the thing that
// keeps an OPD full without buying ads.
const { parse, today, nowIso, audit, ensureTable, ensureColumn } = require('./util');
const MSG = require('./messaging');

let ready = false;
function init() {
  if (ready) return;
  const d = require('../db').db;
  ensureTable(d, 'recalls', `(
    id INTEGER PRIMARY KEY AUTOINCREMENT, patient_id INTEGER, visit_id INTEGER, doctor_id INTEGER,
    due_date TEXT, reason TEXT, status TEXT DEFAULT 'due', contacted_at TEXT, channel TEXT,
    note TEXT, created_at TEXT DEFAULT CURRENT_TIMESTAMP
  )`);
  ensureTable(d, 'feedback', `(
    id INTEGER PRIMARY KEY AUTOINCREMENT, patient_id INTEGER, visit_id INTEGER, score INTEGER,
    comment TEXT, tags TEXT, created_at TEXT DEFAULT CURRENT_TIMESTAMP
  )`);
  ensureColumn(d, 'appointments', 'reminder_sent', 'INTEGER DEFAULT 0');
  ensureColumn(d, 'appointments', 'rescheduled_from', 'TEXT');
  ready = true;
}

function db() { init(); return require('../db').db; }

// Pull follow-up dates out of visits into recall rows (idempotent).
function scan() {
  const d = db();
  const rows = d.prepare(`SELECT v.id, v.patient_id, v.doctor_id, v.follow_up_date, v.diagnosis FROM visits v
    WHERE v.follow_up_date IS NOT NULL AND v.follow_up_date != ''
      AND NOT EXISTS (SELECT 1 FROM recalls r WHERE r.visit_id=v.id)`).all();
  let made = 0;
  rows.forEach((v) => {
    d.prepare('INSERT INTO recalls(patient_id,visit_id,doctor_id,due_date,reason) VALUES(?,?,?,?,?)')
      .run(v.patient_id, v.id, v.doctor_id, v.follow_up_date, v.diagnosis || 'Follow-up');
    made++;
  });
  // Appointments in the past that were never marked seen are no-shows.
  const ns = d.prepare("UPDATE appointments SET status='no_show' WHERE status='booked' AND date < ?").run(today());
  return { recalls_created: made, no_shows_marked: ns.changes || 0 };
}

function list(days) {
  const d = db();
  const horizon = new Date(Date.now() + (days || 7) * 86400000).toISOString().slice(0, 10);
  return d.prepare(`SELECT r.*, p.name, p.phone, p.uhid, u.name doctor FROM recalls r
    JOIN patients p ON p.id=r.patient_id LEFT JOIN users u ON u.id=r.doctor_id
    WHERE r.status='due' AND r.due_date<=? ORDER BY r.due_date`).all(horizon);
}

function mount(app, ctx) {
  const { auth } = ctx;

  app.get('/api/recalls', auth(['admin', 'doctor', 'nurse', 'reception']), (req, res) => {
    scan();
    const d = db();
    const days = Number(req.query.days) || 7;
    const rows = list(days);
    const overdue = rows.filter((r) => r.due_date < today()).length;
    res.json({ window_days: days, rows, overdue, due_today: rows.filter((r) => r.due_date === today()).length });
  });

  app.post('/api/recalls/scan', auth(['admin', 'nurse', 'reception']), (req, res) => res.json(scan()));

  app.post('/api/recalls/:id/contact', auth(['admin', 'nurse', 'reception', 'doctor']), (req, res) => {
    const d = db();
    const r = d.prepare('SELECT r.*, p.name, p.phone FROM recalls r JOIN patients p ON p.id=r.patient_id WHERE r.id=?').get(req.params.id);
    if (!r) return res.status(404).json({ error: 'Recall not found' });
    const id = MSG.send('followup_due', r.phone, { name: r.name, date: r.due_date, phone: (db().prepare('SELECT phone FROM clinics WHERE id=1').get() || {}).phone }, { patient_id: r.patient_id, created_by: req.user.id });
    d.prepare("UPDATE recalls SET contacted_at=?, status='contacted', channel=? WHERE id=?").run(nowIso(), 'whatsapp', r.id);
    audit(d, req.user.id, 'contact', 'recall', r.id, 'message ' + id);
    res.json({ ok: true, message_id: id });
  });

  app.post('/api/recalls/:id/done', auth(['admin', 'nurse', 'reception', 'doctor']), (req, res) => {
    const d = db();
    d.prepare("UPDATE recalls SET status='done', note=? WHERE id=?").run((req.body || {}).note || null, req.params.id);
    audit(d, req.user.id, 'done', 'recall', req.params.id);
    res.json({ ok: true });
  });

  app.get('/api/reports/no-shows', auth(['admin', 'reception', 'doctor']), (req, res) => {
    const d = db();
    const from = req.query.from || today().slice(0, 8) + '01'; const to = req.query.to || today();
    scan();
    const rows = d.prepare(`SELECT a.*, p.name, p.phone, p.uhid, u.name doctor FROM appointments a JOIN patients p ON p.id=a.patient_id LEFT JOIN users u ON u.id=a.doctor_id
      WHERE a.date BETWEEN ? AND ? AND a.status='no_show' ORDER BY a.date DESC`).all(from, to);
    const booked = d.prepare('SELECT COUNT(*) n FROM appointments WHERE date BETWEEN ? AND ?').get(from, to).n;
    res.json({ from, to, rows, booked, no_shows: rows.length, rate_pct: booked ? Math.round((rows.length / booked) * 1000) / 10 : 0 });
  });

  app.post('/api/appointments/:id/reschedule', auth(['reception', 'admin', 'doctor', 'nurse']), (req, res) => {
    const d = db();
    const a = d.prepare('SELECT a.*, p.name, p.phone FROM appointments a JOIN patients p ON p.id=a.patient_id WHERE a.id=?').get(req.params.id);
    if (!a) return res.status(404).json({ error: 'Appointment not found' });
    const { date, time } = req.body || {};
    if (!date) return res.status(400).json({ error: 'Nayi date chahiye' });
    d.prepare("UPDATE appointments SET date=?, time=?, status='booked', reminder_sent=0, rescheduled_from=? WHERE id=?")
      .run(date, time || a.time, a.date + ' ' + a.time, a.id);
    MSG.send('appointment_confirmed', a.phone, { name: a.name, date, time: time || a.time, doctor: '' }, { patient_id: a.patient_id, created_by: req.user.id });
    audit(d, req.user.id, 'reschedule', 'appointment', a.id, a.date + ' -> ' + date);
    res.json(d.prepare('SELECT * FROM appointments WHERE id=?').get(a.id));
  });

  // Patient books or moves their own appointment from the app.
  app.post('/api/my/appointments/:id/reschedule', auth(['patient']), (req, res) => {
    const d = db();
    const me = d.prepare('SELECT * FROM patients WHERE user_id=?').get(req.user.id);
    if (!me) return res.status(403).json({ error: 'Patient profile nahi mila' });
    const a = d.prepare('SELECT * FROM appointments WHERE id=? AND patient_id=?').get(req.params.id, me.id);
    if (!a) return res.status(404).json({ error: 'Appointment not found' });
    const { date, time } = req.body || {};
    if (!date) return res.status(400).json({ error: 'Nayi date chahiye' });
    d.prepare("UPDATE appointments SET date=?, time=?, status='booked', reminder_sent=0, rescheduled_from=? WHERE id=?").run(date, time || a.time, a.date + ' ' + a.time, a.id);
    MSG.send('appointment_confirmed', me.phone, { name: me.name, date, time: time || a.time, doctor: '' }, { patient_id: me.id });
    res.json(d.prepare('SELECT * FROM appointments WHERE id=?').get(a.id));
  });

  app.post('/api/feedback', auth(['patient']), (req, res) => {
    const d = db();
    const me = d.prepare('SELECT * FROM patients WHERE user_id=?').get(req.user.id);
    if (!me) return res.status(403).json({ error: 'Patient profile nahi mila' });
    const b = req.body || {};
    const score = Math.max(1, Math.min(5, Number(b.score) || 0));
    if (!score) return res.status(400).json({ error: 'Rating 1 se 5 ke beech chahiye' });
    const r = d.prepare('INSERT INTO feedback(patient_id,visit_id,score,comment,tags) VALUES(?,?,?,?,?)')
      .run(me.id, b.visit_id || null, score, b.comment || null, b.tags ? JSON.stringify(b.tags) : null);
    if (score <= 2) {
      const admins = d.prepare("SELECT phone FROM users WHERE role='admin' AND active=1").all();
      admins.forEach((a) => MSG.queue({ phone: a.phone, channel: 'push', body: `Yash Clinic feedback: ${me.name} ne ${score}/5 diya. "${String(b.comment || '').slice(0, 90)}" - turant call karein.`, patient_id: me.id }));
    }
    res.json({ id: r.lastInsertRowid, score });
  });

  app.get('/api/feedback', auth(['admin']), (req, res) => {
    const d = db();
    const rows = d.prepare('SELECT f.*, p.name, p.uhid FROM feedback f JOIN patients p ON p.id=f.patient_id ORDER BY f.id DESC LIMIT 200').all();
    const n = rows.length;
    const promoters = rows.filter((r) => r.score >= 4).length;
    const detractors = rows.filter((r) => r.score <= 2).length;
    res.json({ rows, count: n, average: n ? Math.round((rows.reduce((s, r) => s + r.score, 0) / n) * 10) / 10 : 0, nps: n ? Math.round(((promoters - detractors) / n) * 100) : 0, promoters, detractors });
  });

  // Nightly job: recalls, no-shows, tomorrow's reminders.
  app.post('/api/jobs/daily', auth(['admin']), (req, res) => {
    const scanRes = scan();
    const rem = MSG.runReminders(req.user.id);
    audit(db(), req.user.id, 'job', 'daily', null, JSON.stringify(scanRes));
    res.json({ ...scanRes, reminders: rem });
  });
}

module.exports = { mount, scan, list };
