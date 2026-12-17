// Clinical depth: vaccination register, growth percentiles, problem list,
// weight-based dose calculator, doctor's own Rx templates and favourites.
const { J, parse, today, nowIso, audit, ensureTable, ensureColumn } = require('./util');

function db() { return require('../db').db; }

// ---- India routine immunisation (UIP + IAP common private practice) ----------
const VACCINES = [
  { key: 'bcg', name: 'BCG', age: 0, dose: 'Birth' },
  { key: 'opv0', name: 'OPV-0', age: 0, dose: 'Birth' },
  { key: 'hepb1', name: 'Hepatitis B-1', age: 0, dose: 'Birth' },
  { key: 'penta1', name: 'Pentavalent-1 (DPT+HepB+Hib)', age: 42, dose: '6 weeks' },
  { key: 'opv1', name: 'OPV-1', age: 42, dose: '6 weeks' },
  { key: 'ipv1', name: 'IPV-1', age: 42, dose: '6 weeks' },
  { key: 'rota1', name: 'Rotavirus-1', age: 42, dose: '6 weeks' },
  { key: 'pcv1', name: 'PCV-1', age: 42, dose: '6 weeks' },
  { key: 'penta2', name: 'Pentavalent-2', age: 70, dose: '10 weeks' },
  { key: 'opv2', name: 'OPV-2', age: 70, dose: '10 weeks' },
  { key: 'rota2', name: 'Rotavirus-2', age: 70, dose: '10 weeks' },
  { key: 'penta3', name: 'Pentavalent-3', age: 98, dose: '14 weeks' },
  { key: 'opv3', name: 'OPV-3', age: 98, dose: '14 weeks' },
  { key: 'ipv2', name: 'IPV-2', age: 98, dose: '14 weeks' },
  { key: 'rota3', name: 'Rotavirus-3', age: 98, dose: '14 weeks' },
  { key: 'pcv2', name: 'PCV-2', age: 98, dose: '14 weeks' },
  { key: 'mr1', name: 'Measles-Rubella-1', age: 273, dose: '9 months' },
  { key: 'je1', name: 'JE-1', age: 273, dose: '9 months' },
  { key: 'vita1', name: 'Vitamin A-1', age: 273, dose: '9 months' },
  { key: 'hepa1', name: 'Hepatitis A-1', age: 365, dose: '12 months' },
  { key: 'mr2', name: 'Measles-Rubella-2', age: 450, dose: '15 months' },
  { key: 'var1', name: 'Varicella-1', age: 450, dose: '15 months' },
  { key: 'pcvb', name: 'PCV booster', age: 450, dose: '15 months' },
  { key: 'hepa2', name: 'Hepatitis A-2', age: 547, dose: '18 months' },
  { key: 'dptb1', name: 'DPT booster-1', age: 480, dose: '16-18 months' },
  { key: 'opvb', name: 'OPV booster', age: 480, dose: '16-18 months' },
  { key: 'vita2', name: 'Vitamin A-2', age: 547, dose: '18 months' },
  { key: 'typh', name: 'Typhoid conjugate', age: 730, dose: '2 years' },
  { key: 'var2', name: 'Varicella-2', age: 1642, dose: '4-6 years' },
  { key: 'dptb2', name: 'DPT booster-2', age: 1825, dose: '5 years' },
  { key: 'hpv', name: 'HPV (girls)', age: 3287, dose: '9 years' },
  { key: 'td10', name: 'Td', age: 3652, dose: '10 years' },
];

// WHO weight/height-for-age reference points (median, SD). Linear interpolation
// between points is plenty for a percentile band on a clinic chart.
const WFA = {
  M: [[0, 3.3, 0.4], [1, 4.5, 0.55], [2, 5.6, 0.65], [3, 6.4, 0.75], [4, 7.0, 0.85], [5, 7.5, 0.9], [6, 7.9, 0.95], [7, 8.3, 1.0], [8, 8.6, 1.05], [9, 8.9, 1.1], [10, 9.2, 1.15], [11, 9.4, 1.2], [12, 9.6, 1.25], [15, 10.3, 1.4], [18, 10.9, 1.5], [21, 11.5, 1.6], [24, 12.2, 1.7], [36, 14.3, 2.0], [48, 16.3, 2.3], [60, 18.3, 2.6]],
  F: [[0, 3.2, 0.4], [1, 4.2, 0.5], [2, 5.1, 0.6], [3, 5.8, 0.7], [4, 6.4, 0.8], [5, 6.9, 0.85], [6, 7.3, 0.9], [7, 7.6, 0.95], [8, 7.9, 1.0], [9, 8.2, 1.05], [10, 8.5, 1.1], [11, 8.7, 1.15], [12, 8.9, 1.2], [15, 9.6, 1.3], [18, 10.2, 1.45], [21, 10.9, 1.55], [24, 11.5, 1.65], [36, 13.9, 2.0], [48, 16.1, 2.4], [60, 18.2, 2.7]],
};
const HFA = {
  M: [[0, 49.9, 2.0], [6, 67.6, 2.3], [12, 75.7, 2.6], [18, 82.3, 2.9], [24, 87.1, 3.2], [36, 96.1, 3.6], [48, 103.3, 4.0], [60, 110.0, 4.3]],
  F: [[0, 49.1, 2.0], [6, 65.7, 2.3], [12, 74.0, 2.6], [18, 80.7, 2.9], [24, 85.7, 3.2], [36, 95.1, 3.7], [48, 102.7, 4.1], [60, 109.4, 4.5]],
};

function interp(table, months) {
  if (!table.length) return null;
  if (months <= table[0][0]) return [table[0][1], table[0][2]];
  if (months >= table[table.length - 1][0]) return [table[table.length - 1][1], table[table.length - 1][2]];
  for (let i = 1; i < table.length; i++) {
    if (months <= table[i][0]) {
      const [m0, v0, s0] = table[i - 1]; const [m1, v1, s1] = table[i];
      const t = (months - m0) / (m1 - m0);
      return [v0 + (v1 - v0) * t, s0 + (s1 - s0) * t];
    }
  }
  return null;
}

// Abramowitz-Stegun normal CDF, good to 1e-7.
function normCdf(z) {
  const t = 1 / (1 + 0.2316419 * Math.abs(z));
  const d = 0.3989423 * Math.exp(-z * z / 2);
  const p = d * t * (0.3193815 + t * (-0.3565638 + t * (1.781478 + t * (-1.821256 + t * 1.330274))));
  return z > 0 ? 1 - p : p;
}

const monthsBetween = (dob, on) => {
  const a = new Date(dob + 'T00:00:00Z'); const b = new Date(on + 'T00:00:00Z');
  return (b - a) / (1000 * 60 * 60 * 24 * 30.4375);
};
const addDays = (d, n) => new Date(new Date(d + 'T00:00:00Z').getTime() + n * 86400000).toISOString().slice(0, 10);

let ready = false;
function init() {
  if (ready) return;
  const d = db();
  ensureColumn(d, 'patients', 'dob', 'TEXT');
  ensureColumn(d, 'patients', 'referral_source', "TEXT DEFAULT 'walk-in'");
  ensureTable(d, 'vaccinations', `(id INTEGER PRIMARY KEY AUTOINCREMENT, patient_id INTEGER, vaccine_key TEXT, vaccine TEXT, dose_label TEXT,
    given_on TEXT, batch_no TEXT, site TEXT, given_by INTEGER, notes TEXT, next_due TEXT, created_at TEXT DEFAULT CURRENT_TIMESTAMP)`);
  ensureTable(d, 'problems', `(id INTEGER PRIMARY KEY AUTOINCREMENT, patient_id INTEGER, code TEXT, title TEXT NOT NULL,
    since TEXT, status TEXT DEFAULT 'active', notes TEXT, created_by INTEGER, created_at TEXT DEFAULT CURRENT_TIMESTAMP, resolved_at TEXT)`);
  ensureTable(d, 'rx_templates', `(id INTEGER PRIMARY KEY AUTOINCREMENT, doctor_id INTEGER, name TEXT NOT NULL, diagnosis TEXT,
    items TEXT, advice TEXT, lab_test_ids TEXT, created_at TEXT DEFAULT CURRENT_TIMESTAMP)`);
  ensureTable(d, 'rx_favourites', `(id INTEGER PRIMARY KEY AUTOINCREMENT, doctor_id INTEGER, drug_id INTEGER, created_at TEXT DEFAULT CURRENT_TIMESTAMP)`);
  d.exec('CREATE INDEX IF NOT EXISTS idx_vax_patient ON vaccinations(patient_id, vaccine_key)');
  ready = true;
}

// Which doses are due, given, overdue or upcoming for one child.
function scheduleFor(patientId) {
  init();
  const d = db();
  const p = d.prepare('SELECT id, name, dob, age, gender FROM patients WHERE id=?').get(patientId);
  if (!p) return { error: 'Patient nahi mila' };
  if (!p.dob) return { patient: p, needs_dob: true, rows: [] };
  const ageYears = (Date.now() - new Date(p.dob + 'T00:00:00Z').getTime()) / (365.25 * 86400000);
  // The childhood schedule has nothing to say about a 54 year old.
  if (ageYears > 16) return { patient: p, not_applicable: true, age_years: Math.floor(ageYears), rows: [], counts: {}, next: null };
  const given = d.prepare('SELECT * FROM vaccinations WHERE patient_id=?').all(patientId);
  const byKey = {};
  given.forEach((g) => { byKey[g.vaccine_key] = g; });
  const on = today();
  const rows = VACCINES.map((v) => {
    const due = addDays(p.dob, v.age);
    const g = byKey[v.key];
    const state = g ? 'given' : due < on ? 'overdue' : due <= addDays(on, 14) ? 'due' : 'upcoming';
    return { ...v, due_date: due, status: state, given_on: g ? g.given_on : null, batch_no: g ? g.batch_no : null, record_id: g ? g.id : null };
  });
  const counts = rows.reduce((a, r) => { a[r.status] = (a[r.status] || 0) + 1; return a; }, {});
  return { patient: p, today: on, rows, counts, next: rows.find((r) => r.status !== 'given') || null };
}

// Every child in the clinic with something due in the next N days.
function dueList(days = 7) {
  init();
  const d = db();
  const cutoff = new Date(Date.now() - 16 * 365.25 * 86400000).toISOString().slice(0, 10);
  const kids = d.prepare("SELECT id, name, uhid, phone, dob, gender FROM patients WHERE dob IS NOT NULL AND dob != '' AND dob > ?").all(cutoff);
  const out = [];
  const until = addDays(today(), Number(days) || 7);
  kids.forEach((k) => {
    const s = scheduleFor(k.id);
    (s.rows || []).forEach((r) => {
      if (r.status === 'overdue' || (r.status === 'due' && r.due_date <= until)) {
        out.push({ patient_id: k.id, name: k.name, uhid: k.uhid, phone: k.phone, vaccine: r.name, due_date: r.due_date, status: r.status, key: r.key });
      }
    });
  });
  out.sort((a, b) => (a.due_date < b.due_date ? -1 : 1));
  return out;
}

function growth(patientId) {
  init();
  const d = db();
  const p = d.prepare('SELECT * FROM patients WHERE id=?').get(patientId);
  if (!p) return { error: 'Patient nahi mila' };
  const vitals = d.prepare('SELECT date(created_at) d, weight, height, bmi FROM vitals WHERE patient_id=? AND (weight IS NOT NULL OR height IS NOT NULL) ORDER BY id').all(patientId);
  const sex = /^f/i.test(p.gender || '') ? 'F' : 'M';
  const points = vitals.map((v) => {
    const months = p.dob ? monthsBetween(p.dob, v.d) : null;
    let wfa = null; let hfa = null;
    if (months != null && months >= 0 && months <= 60) {
      const w = interp(WFA[sex], months); const h = interp(HFA[sex], months);
      if (w && v.weight) wfa = { z: (v.weight - w[0]) / w[1], pct: Math.round(normCdf((v.weight - w[0]) / w[1]) * 1000) / 10, median: w[0] };
      if (h && v.height) hfa = { z: (v.height - h[0]) / h[1], pct: Math.round(normCdf((v.height - h[0]) / h[1]) * 1000) / 10, median: h[0] };
    }
    return { date: v.d, months: months != null ? Math.round(months * 10) / 10 : null, weight: v.weight, height: v.height, bmi: v.bmi, wfa, hfa };
  });
  return { patient: { id: p.id, name: p.name, dob: p.dob, gender: p.gender, age: p.age }, sex, points, reference: months => months };
}

// mg/kg -> how many ml of the syrup on the shelf.
function parseStrength(s) {
  const str = String(s || '');
  const perMl = str.match(/([\d.]+)\s*mg\s*\/\s*([\d.]+)\s*ml/i);
  if (perMl) return { mgPerMl: Number(perMl[1]) / Number(perMl[2]), kind: 'liquid' };
  const mg = str.match(/([\d.]+)\s*mg/i);
  if (mg) return { mgPerUnit: Number(mg[1]), kind: /ml|syrup|susp/i.test(str) ? 'liquid' : 'solid' };
  const gm = str.match(/([\d.]+)\s*(g|gm)\b/i);
  if (gm) return { mgPerUnit: Number(gm[1]) * 1000, kind: 'solid' };
  return null;
}

function dose({ drug_id, weight_kg, per_kg, max_mg }) {
  init();
  const d = db();
  const drug = d.prepare('SELECT * FROM drugs WHERE id=?').get(drug_id);
  if (!drug) return { error: 'Drug nahi mila' };
  const w = Number(weight_kg); const pk = Number(per_kg) || 0;
  if (!w || !pk) return { error: 'Weight aur mg/kg dono chahiye' };
  const total = Math.round(w * pk * 100) / 100;
  const capped = max_mg && total > Number(max_mg) ? Number(max_mg) : total;
  const st = parseStrength(drug.strength);
  let amount = null; let unit = null;
  if (st && st.kind === 'liquid' && st.mgPerMl) { amount = Math.round((capped / st.mgPerMl) * 10) / 10; unit = 'ml'; }
  else if (st && st.mgPerUnit) { amount = Math.round((capped / st.mgPerUnit) * 10) / 10; unit = 'tablet(s)'; }
  return {
    drug: { id: drug.id, name: drug.name, strength: drug.strength, form: drug.form },
    weight_kg: w, per_kg_mg: pk, total_mg: total, given_mg: capped, capped: capped !== total,
    amount, unit, strength_parsed: st,
    note: amount == null ? 'Is dawa ka strength parse nahi hua, package insert dekhein' : null,
  };
}

function mount(app, ctx) {
  const { auth } = ctx;
  init();

  app.get('/api/clinical/vaccines/schedule', auth(), (req, res) => res.json(scheduleFor(Number(req.query.patient_id))));
  app.get('/api/clinical/vaccines/due', auth(['admin', 'reception', 'nurse', 'doctor']), (req, res) => res.json(dueList(req.query.days)));
  app.post('/api/clinical/vaccines', auth(['nurse', 'doctor', 'reception', 'admin']), (req, res) => {
    init();
    const b = req.body || {};
    if (!b.patient_id || !b.vaccine_key) return res.status(400).json({ error: 'patient_id aur vaccine_key chahiye' });
    const meta = VACCINES.find((v) => v.key === b.vaccine_key);
    const r = db().prepare('INSERT INTO vaccinations(patient_id,vaccine_key,vaccine,dose_label,given_on,batch_no,site,given_by,notes,next_due) VALUES(?,?,?,?,?,?,?,?,?,?)')
      .run(b.patient_id, b.vaccine_key, (meta && meta.name) || b.vaccine || b.vaccine_key, (meta && meta.dose) || null,
        b.given_on || today(), b.batch_no || null, b.site || null, req.user.id, b.notes || null, b.next_due || null);
    audit(req.user.id, 'vaccinate', 'patient', Number(b.patient_id), b.vaccine_key);
    res.json({ ok: true, id: r.lastInsertRowid, schedule: scheduleFor(Number(b.patient_id)) });
  });
  app.delete('/api/clinical/vaccines/:id', auth(['admin', 'nurse']), (req, res) => {
    db().prepare('DELETE FROM vaccinations WHERE id=?').run(Number(req.params.id));
    audit(req.user.id, 'unvaccinate', 'vaccination', Number(req.params.id));
    res.json({ ok: true });
  });

  app.get('/api/clinical/growth', auth(), (req, res) => res.json(growth(Number(req.query.patient_id))));

  app.get('/api/clinical/problems', auth(), (req, res) => res.json(db().prepare('SELECT * FROM problems WHERE patient_id=? ORDER BY status, id DESC').all(Number(req.query.patient_id))));
  app.post('/api/clinical/problems', auth(['doctor', 'nurse', 'admin']), (req, res) => {
    init();
    const b = req.body || {};
    if (!b.patient_id || !b.title) return res.status(400).json({ error: 'patient_id aur title chahiye' });
    const r = db().prepare('INSERT INTO problems(patient_id,code,title,since,status,notes,created_by) VALUES(?,?,?,?,?,?,?)')
      .run(b.patient_id, b.code || null, b.title, b.since || today(), b.status || 'active', b.notes || null, req.user.id);
    audit(req.user.id, 'problem', 'patient', Number(b.patient_id), b.title);
    res.json({ ok: true, id: r.lastInsertRowid });
  });
  app.put('/api/clinical/problems/:id', auth(['doctor', 'nurse', 'admin']), (req, res) => {
    const b = req.body || {};
    const p = db().prepare('SELECT * FROM problems WHERE id=?').get(Number(req.params.id));
    if (!p) return res.status(404).json({ error: 'Not found' });
    db().prepare('UPDATE problems SET status=?, notes=COALESCE(?,notes), resolved_at=? WHERE id=?')
      .run(b.status || p.status, b.notes ?? p.notes, (b.status === 'resolved' ? nowIso() : p.resolved_at), p.id);
    res.json({ ok: true });
  });

  app.get('/api/clinical/dose', auth(), (req, res) => res.json(dose({ drug_id: Number(req.query.drug_id), weight_kg: req.query.weight, per_kg: req.query.per_kg, max_mg: req.query.max_mg })));

  app.get('/api/rx/templates', auth(['doctor', 'admin']), (req, res) => {
    init();
    const rows = db().prepare('SELECT * FROM rx_templates WHERE doctor_id=? OR doctor_id IS NULL ORDER BY id DESC').all(req.user.id);
    res.json(rows.map((r) => ({ ...r, items: parse(r.items, []), lab_test_ids: parse(r.lab_test_ids, []) })));
  });
  app.post('/api/rx/templates', auth(['doctor', 'admin']), (req, res) => {
    init();
    const b = req.body || {};
    if (!b.name) return res.status(400).json({ error: 'Naam chahiye' });
    const r = db().prepare('INSERT INTO rx_templates(doctor_id,name,diagnosis,items,advice,lab_test_ids) VALUES(?,?,?,?,?,?)')
      .run(req.user.id, b.name, b.diagnosis || null, J(b.items || []), b.advice || null, J(b.lab_test_ids || []));
    res.json({ ok: true, id: r.lastInsertRowid });
  });
  app.delete('/api/rx/templates/:id', auth(['doctor', 'admin']), (req, res) => {
    db().prepare('DELETE FROM rx_templates WHERE id=? AND (doctor_id=? OR doctor_id IS NULL)').run(Number(req.params.id), req.user.id);
    res.json({ ok: true });
  });

  app.get('/api/rx/favourites', auth(['doctor', 'admin']), (req, res) => {
    init();
    res.json(db().prepare('SELECT f.id, f.drug_id, d.name, d.strength, d.form, d.generic FROM rx_favourites f JOIN drugs d ON d.id=f.drug_id WHERE f.doctor_id=? ORDER BY f.id DESC').all(req.user.id));
  });
  app.post('/api/rx/favourites', auth(['doctor', 'admin']), (req, res) => {
    init();
    const id = Number((req.body || {}).drug_id);
    if (!id) return res.status(400).json({ error: 'drug_id chahiye' });
    const ex = db().prepare('SELECT id FROM rx_favourites WHERE doctor_id=? AND drug_id=?').get(req.user.id, id);
    if (ex) return res.json({ ok: true, id: ex.id });
    const r = db().prepare('INSERT INTO rx_favourites(doctor_id,drug_id) VALUES(?,?)').run(req.user.id, id);
    res.json({ ok: true, id: r.lastInsertRowid });
  });
  app.delete('/api/rx/favourites/:drugId', auth(['doctor', 'admin']), (req, res) => {
    db().prepare('DELETE FROM rx_favourites WHERE doctor_id=? AND drug_id=?').run(req.user.id, Number(req.params.drugId));
    res.json({ ok: true });
  });

  app.get('/api/rx/last', auth(['doctor', 'admin']), (req, res) => {
    const pid = Number(req.query.patient_id);
    const rx = db().prepare('SELECT * FROM prescriptions WHERE patient_id=? ORDER BY id DESC LIMIT 1').get(pid);
    if (!rx) return res.json(null);
    const v = db().prepare('SELECT * FROM visits WHERE id=?').get(rx.visit_id) || {};
    res.json({ ...rx, items: parse(rx.items, []), diagnosis: v.diagnosis || null, advice: v.advice || null, visit_date: (rx.created_at || '').slice(0, 10) });
  });
}

module.exports = { mount, scheduleFor, dueList, growth, dose, VACCINES, parseStrength, normCdf };
