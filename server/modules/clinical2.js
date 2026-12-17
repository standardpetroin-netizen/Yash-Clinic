// Two things a doctor cannot do by hand across twenty patients: score every set of
// vitals for quiet deterioration, and see one analyte as a line across visits.
const { ensureColumn, ensureTable } = require('./util');
const EWS = require('./ews');

module.exports = ({ app, db, auth, audit, J, parse, nowIso }) => {
  let ready = false;
  function init() {
    if (ready) return;
    const d = db;
    ['ews_score', 'ews_band'].forEach((c) => ensureColumn(d, 'vitals', c, c === 'ews_score' ? 'INTEGER' : 'TEXT'));
    ensureTable(d, 'ews_history', `(id INTEGER PRIMARY KEY AUTOINCREMENT, patient_id INTEGER, vitals_id INTEGER, score INTEGER, band TEXT, parts TEXT, created_at TEXT DEFAULT CURRENT_TIMESTAMP)`);
    ready = true;
  }

  // ---- early warning score ------------------------------------------------
  app.post('/api/clinical/ews', auth(['nurse', 'doctor', 'reception', 'admin']), (req, res) => {
    init();
    const b = req.body || {};
    const r = EWS.news2(b);
    res.json({ ...r, color: EWS.bandColor(r.band) });
  });

  // Latest score for one patient, plus the direction of travel.
  app.get('/api/patients/:id/ews', auth(), (req, res) => {
    init();
    const rows = db.prepare('SELECT * FROM vitals WHERE patient_id=? ORDER BY id DESC LIMIT 10').all(req.params.id);
    const scored = rows.map((v) => ({ v, s: EWS.news2({ resp_rate: v.resp_rate, spo2: v.spo2, bp_sys: v.bp_sys, pulse: v.pulse, temp: v.temp }) }))
      .filter((x) => x.s.score !== null);
    if (!scored.length) return res.json({ score: null, band: 'no_data', advice: 'Abhi vitals nahi hain', history: [] });
    const now = scored[0];
    const prev = scored[1];
    res.json({
      score: now.s.score, band: now.s.band, parts: now.s.parts, advice: now.s.advice,
      color: EWS.bandColor(now.s.band), at: now.v.created_at,
      previous: prev ? prev.s.score : null,
      trend: prev ? (now.s.score > prev.s.score ? 'worsening' : now.s.score < prev.s.score ? 'improving' : 'same') : 'first',
      history: scored.slice(0, 10).reverse().map((x) => ({ score: x.s.score, band: x.s.band, at: x.v.created_at })),
    });
  });

  // Every patient in the clinic today, worst first: the nurse sees who is slipping.
  app.get('/api/ews/board', auth(['nurse', 'doctor', 'admin', 'reception']), (req, res) => {
    init();
    const day = String(req.query.date || '').trim() || new Date().toISOString().slice(0, 10);
    const rows = db.prepare(`SELECT v.*, p.name patient_name, p.uhid FROM vitals v JOIN patients p ON p.id=v.patient_id
      WHERE date(v.created_at)=? ORDER BY v.id DESC`).all(day);
    const seen = new Set();
    const out = [];
    for (const v of rows) {
      if (seen.has(v.patient_id)) continue;
      seen.add(v.patient_id);
      const s = EWS.news2({ resp_rate: v.resp_rate, spo2: v.spo2, bp_sys: v.bp_sys, pulse: v.pulse, temp: v.temp });
      out.push({ patient_id: v.patient_id, patient_name: v.patient_name, uhid: v.uhid, score: s.score, band: s.band, color: EWS.bandColor(s.band), advice: s.advice, at: v.created_at, parts: s.parts });
    }
    out.sort((a, b) => (b.score ?? -1) - (a.score ?? -1));
    res.json({ date: day, patients: out, high: out.filter((x) => x.band === 'high' || x.band === 'medium').length });
  });

  // ---- lab trends across visits -------------------------------------------
  // Results are free-form JSON per order, so we normalise every numeric value into
  // a series keyed by the analyte name. One call gives the whole chart set.
  function series(patientId, only) {
    init();
    const orders = db.prepare(`SELECT o.id, o.created_at, o.results, t.name test_name FROM lab_orders o
      LEFT JOIN lab_tests t ON t.id=o.test_id WHERE o.patient_id=? AND o.results IS NOT NULL ORDER BY o.id ASC`).all(patientId);
    const map = new Map();
    for (const o of orders) {
      const r = parse(o.results, null);
      // Results are stored either as the lab's array of {code,name,value,unit} or
      // as a plain name->value map (older rows, imported reports). Handle both.
      const pairs = Array.isArray(r)
        ? r.map((x) => [x.name || x.code, x.value, x.unit, x.low, x.high, x.flag])
        : Object.entries(r || {}).map(([k, v]) => [k, v]);
      for (const [rawName, rawVal, unitIn, low, high, flag] of pairs) {
        if (rawName == null || rawVal == null) continue;
        const m = String(rawVal).match(/-?\d+(\.\d+)?/);
        if (!m) continue;
        const unit = unitIn || (String(rawVal).match(/[a-zA-Z%\/^]+$/) || [''])[0];
        const key = String(rawName).trim();
        if (only && key.toLowerCase() !== String(only).toLowerCase()) continue;
        if (!map.has(key)) map.set(key, []);
        map.get(key).push({ date: o.created_at, value: Number(m[0]), raw: String(rawVal), unit, low: low ?? null, high: high ?? null, flag: flag || null, test: o.test_name, order_id: o.id });
      }
    }
    return [...map.entries()].map(([name, points]) => {
      const first = points[0], last = points[points.length - 1];
      return {
        analyte: name, unit: last.unit, points, count: points.length,
        latest: last.value, previous: points.length > 1 ? points[points.length - 2].value : null,
        change: points.length > 1 ? Math.round((last.value - first.value) * 100) / 100 : 0,
      };
    }).sort((a, b) => b.count - a.count || a.analyte.localeCompare(b.analyte));
  }

  app.get('/api/patients/:id/trends', auth(), (req, res) => {
    const all = series(req.params.id, req.query.analyte);
    res.json({ patient_id: Number(req.params.id), analytes: all.map((s) => ({ analyte: s.analyte, unit: s.unit, count: s.count, latest: s.latest, previous: s.previous, change: s.change })) });
  });

  app.get('/api/patients/:id/trends/:analyte', auth(), (req, res) => {
    const hit = series(req.params.id, req.params.analyte)[0];
    if (!hit) return res.status(404).json({ error: 'Is test ka koi result nahi mila' });
    res.json(hit);
  });

  // ---- waitlist ------------------------------------------------------------
  // A full slot is not a lost patient: they wait in order and the first person in
  // line is offered a cancelled slot.
  ensureTable(db, 'waitlist', `(id INTEGER PRIMARY KEY AUTOINCREMENT, patient_id INTEGER, doctor_id INTEGER,
    date TEXT, name TEXT, phone TEXT, reason TEXT, priority TEXT DEFAULT 'normal', status TEXT DEFAULT 'waiting',
    position INTEGER, note TEXT, created_by INTEGER, created_at TEXT DEFAULT CURRENT_TIMESTAMP, offered_at TEXT)`);

  const POS = { emergency: 0, senior: 1, vip: 2, followup: 3, normal: 4 };

  function renumber(date, doctorId) {
    const rows = db.prepare("SELECT id, priority FROM waitlist WHERE date=? AND COALESCE(doctor_id,0)=COALESCE(?,0) AND status IN ('waiting','offered') ORDER BY id").all(date, doctorId || null);
    rows.sort((a, b) => (POS[a.priority] ?? 4) - (POS[b.priority] ?? 4) || a.id - b.id);
    rows.forEach((r, i) => db.prepare('UPDATE waitlist SET position=? WHERE id=?').run(i + 1, r.id));
  }

  app.get('/api/waitlist', auth(), (req, res) => {
    const date = String(req.query.date || '').trim() || new Date().toISOString().slice(0, 10);
    const rows = db.prepare(`SELECT w.*, p.name patient_name, p.uhid, u.name doctor_name FROM waitlist w
      LEFT JOIN patients p ON p.id=w.patient_id LEFT JOIN users u ON u.id=w.doctor_id
      WHERE w.date=? AND w.status IN ('waiting','offered') ORDER BY w.position, w.id`).all(date);
    res.json({ date, list: rows, waiting: rows.filter((r) => r.status === 'waiting').length, offered: rows.filter((r) => r.status === 'offered').length });
  });

  app.post('/api/waitlist', auth(['reception', 'nurse', 'admin']), (req, res) => {
    const b = req.body || {};
    const date = b.date || new Date().toISOString().slice(0, 10);
    const p = b.patient_id ? db.prepare('SELECT * FROM patients WHERE id=?').get(b.patient_id) : null;
    const r = db.prepare('INSERT INTO waitlist(patient_id,doctor_id,date,name,phone,reason,priority,note,created_by) VALUES(?,?,?,?,?,?,?,?,?)')
      .run(b.patient_id || null, b.doctor_id || null, date, b.name || (p && p.name) || null, b.phone || (p && p.phone) || null, b.reason || null, b.priority || 'normal', b.note || null, req.user.id);
    renumber(date, b.doctor_id);
    audit(req.user.id, 'waitlist-add', 'waitlist', r.lastInsertRowid, b.name || (p && p.name));
    res.json(db.prepare('SELECT * FROM waitlist WHERE id=?').get(r.lastInsertRowid));
  });

  // Offer the slot to the first in line when an appointment is cancelled.
  app.post('/api/waitlist/offer', auth(['reception', 'admin']), (req, res) => {
    const b = req.body || {};
    const date = b.date || new Date().toISOString().slice(0, 10);
    const next = db.prepare("SELECT * FROM waitlist WHERE date=? AND status='waiting' AND (doctor_id IS ? OR doctor_id=?) ORDER BY position, id LIMIT 1")
      .get(date, b.doctor_id || null, b.doctor_id || null);
    if (!next) return res.status(404).json({ error: 'Waitlist khaali hai' });
    db.prepare("UPDATE waitlist SET status='offered', offered_at=?, note=COALESCE(?,note) WHERE id=?").run(nowIso(), b.slot ? 'Slot: ' + b.slot : null, next.id);
    try {
      const MSGM = require('./messaging');
      if (next.phone) MSGM.queue({ phone: next.phone, channel: 'push', title: 'Slot khali hua', body: `Yash Clinic: aaj ${b.slot || ''} ka slot khali hai. Aa sakte hain.`, template: 'waitlist_offer', patient_id: next.patient_id || null });
    } catch (_) {}
    audit(req.user.id, 'waitlist-offer', 'waitlist', next.id, b.slot || null);
    res.json(db.prepare('SELECT * FROM waitlist WHERE id=?').get(next.id));
  });

  app.post('/api/waitlist/:id/done', auth(['reception', 'admin']), (req, res) => {
    const w = db.prepare('SELECT * FROM waitlist WHERE id=?').get(req.params.id);
    if (!w) return res.status(404).json({ error: 'Waitlist entry nahi mili' });
    db.prepare("UPDATE waitlist SET status=? WHERE id=?").run(req.body.status === 'left' ? 'left' : 'booked', w.id);
    renumber(w.date, w.doctor_id);
    res.json({ ok: true });
  });

  return { init };
};
