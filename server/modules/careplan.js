// Chronic care plans: diabetes and hypertension are not one visit, they are a target
// and a date. This keeps the target, records every check-in against it, and says out
// loud whether the patient is in control or drifting.
const { ensureTable, ensureColumn } = require('./util');

const DEFAULTS = {
  dm: { hba1c: 7.0, fasting: 130, post: 180, weight: null, bp_sys: 130, bp_dia: 80 },
  htn: { bp_sys: 130, bp_dia: 80, weight: null },
  both: { hba1c: 7.0, fasting: 130, post: 180, bp_sys: 130, bp_dia: 80 },
  thyroid: { tsh: 4.2 },
  copd: { spo2: 92 },
  ckd: { bp_sys: 130, bp_dia: 80, creatinine: 1.3 },
};

module.exports = ({ app, db, auth, audit, J, parse, nowIso, today }) => {
  let ready = false;
  function init() {
    if (ready) return;
    ensureTable(db, 'care_plans', `(id INTEGER PRIMARY KEY AUTOINCREMENT, patient_id INTEGER, condition TEXT DEFAULT 'dm',
      targets TEXT, review_every_days INTEGER DEFAULT 90, next_review TEXT, started_on TEXT DEFAULT CURRENT_TIMESTAMP,
      status TEXT DEFAULT 'active', medicine_list TEXT, advice TEXT, created_by INTEGER)`);
    ensureTable(db, 'care_checkins', `(id INTEGER PRIMARY KEY AUTOINCREMENT, plan_id INTEGER, on_date TEXT,
      hba1c REAL, fasting REAL, post REAL, bp_sys INTEGER, bp_dia INTEGER, weight REAL, tsh REAL, spo2 INTEGER,
      creatinine REAL, foot_exam TEXT, adherence INTEGER, symptoms TEXT, note TEXT, recorded_by INTEGER,
      created_at TEXT DEFAULT CURRENT_TIMESTAMP)`);
    ensureColumn(db, 'care_plans', 'last_checkin', 'TEXT');
    ready = true;
  }

  const inControl = (plan, c) => {
    const t = parse(plan.targets, DEFAULTS[plan.condition] || DEFAULTS.dm) || {};
    const misses = [];
    const cmp = (key, val, label, higherBad = true) => {
      if (t[key] == null || val == null || val === '') return;
      const bad = higherBad ? Number(val) > Number(t[key]) : Number(val) < Number(t[key]);
      if (bad) misses.push(`${label} ${val} (target ${higherBad ? '≤' : '≥'} ${t[key]})`);
    };
    cmp('hba1c', c.hba1c, 'HbA1c');
    cmp('fasting', c.fasting, 'Fasting');
    cmp('post', c.post, 'Post-meal');
    cmp('bp_sys', c.bp_sys, 'Systolic');
    cmp('bp_dia', c.bp_dia, 'Diastolic');
    cmp('tsh', c.tsh, 'TSH');
    cmp('creatinine', c.creatinine, 'Creatinine');
    cmp('spo2', c.spo2, 'SpO2', false);
    return { in_control: misses.length === 0, misses };
  };

  app.post('/api/care-plans', auth(['doctor', 'admin']), (req, res) => {
    init();
    const b = req.body || {};
    if (!b.patient_id) return res.status(400).json({ error: 'Patient chahiye' });
    const condition = b.condition || 'dm';
    const targets = { ...(DEFAULTS[condition] || DEFAULTS.dm), ...(b.targets || {}) };
    const every = Number(b.review_every_days || 90);
    const next = b.next_review || (() => { const d = new Date(); d.setDate(d.getDate() + every); return d.toISOString().slice(0, 10); })();
    const r = db.prepare('INSERT INTO care_plans(patient_id,condition,targets,review_every_days,next_review,medicine_list,advice,created_by) VALUES(?,?,?,?,?,?,?,?)')
      .run(b.patient_id, condition, J(targets), every, next, b.medicine_list || null, b.advice || null, req.user.id);
    audit(req.user.id, 'care-plan', 'patient', b.patient_id, condition);
    const plan = db.prepare('SELECT * FROM care_plans WHERE id=?').get(r.lastInsertRowid);
    res.json({ ...plan, targets: parse(plan.targets, {}) });
  });

  app.get('/api/patients/:id/care-plans', auth(), (req, res) => {
    init();
    const plans = db.prepare('SELECT * FROM care_plans WHERE patient_id=? ORDER BY id DESC').all(req.params.id).map((p) => {
      const checkins = db.prepare('SELECT * FROM care_checkins WHERE plan_id=? ORDER BY on_date').all(p.id);
      const last = checkins[checkins.length - 1] || null;
      return { ...p, targets: parse(p.targets, {}), checkins, last, verdict: last ? inControl(p, last) : null, overdue: p.next_review ? p.next_review < today() : false };
    });
    res.json(plans);
  });

  app.post('/api/care-plans/:id/checkin', auth(['doctor', 'nurse', 'admin']), (req, res) => {
    init();
    const plan = db.prepare('SELECT * FROM care_plans WHERE id=?').get(req.params.id);
    if (!plan) return res.status(404).json({ error: 'Care plan nahi mila' });
    const b = req.body || {};
    const on = b.on_date || today();
    const r = db.prepare(`INSERT INTO care_checkins(plan_id,on_date,hba1c,fasting,post,bp_sys,bp_dia,weight,tsh,spo2,creatinine,foot_exam,adherence,symptoms,note,recorded_by)
      VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`).run(plan.id, on, b.hba1c || null, b.fasting || null, b.post || null,
      b.bp_sys || null, b.bp_dia || null, b.weight || null, b.tsh || null, b.spo2 || null, b.creatinine || null,
      b.foot_exam || null, b.adherence != null ? Number(b.adherence) : null, b.symptoms || null, b.note || null, req.user.id);
    const every = Number(plan.review_every_days || 90);
    const d = new Date(String(on) + 'T00:00:00Z'); d.setUTCDate(d.getUTCDate() + every);
    db.prepare('UPDATE care_plans SET next_review=?, last_checkin=? WHERE id=?').run(d.toISOString().slice(0, 10), on, plan.id);
    const c = db.prepare('SELECT * FROM care_checkins WHERE id=?').get(r.lastInsertRowid);
    res.json({ checkin: c, verdict: inControl(plan, c), next_review: d.toISOString().slice(0, 10) });
  });

  // Every chronic patient who has drifted past their review date.
  app.get('/api/care-plans/due', auth(['admin', 'doctor', 'reception', 'nurse']), (req, res) => {
    init();
    const rows = db.prepare(`SELECT c.*, p.name patient_name, p.phone, p.uhid FROM care_plans c JOIN patients p ON p.id=c.patient_id
      WHERE c.status='active' ORDER BY c.next_review`).all().map((p) => ({ ...p, targets: parse(p.targets, {}), overdue: p.next_review ? p.next_review < today() : false }));
    res.json({ rows, due: rows.filter((r) => r.overdue).length });
  });
};
