// Antenatal card: LMP to EDD, the visit schedule, TT and IFA, and the danger signs
// that must not wait for the next appointment. India's OPD runs on this card.
const { ensureTable, ensureColumn } = require('./util');

function addDays(iso, n) {
  const d = new Date(String(iso) + 'T00:00:00Z');
  if (isNaN(d)) return null;
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
}
// Naegele: LMP + 280 days.
const eddFrom = (lmp) => (lmp ? addDays(lmp, 280) : null);
const weeksAt = (lmp, on) => {
  if (!lmp || !on) return null;
  const a = Date.parse(String(lmp) + 'T00:00:00Z');
  const b = Date.parse(String(on) + 'T00:00:00Z');
  if (isNaN(a) || isNaN(b)) return null;
  return Math.floor((b - a) / (7 * 86400000));
};
const DANGER = ['bleeding', 'severe headache', 'blurred vision', 'fever', 'reduced fetal movement', 'swelling of face or hands', 'convulsion', 'water breaking'];

module.exports = ({ app, db, auth, audit, J, parse, nowIso, today }) => {
  let ready = false;
  function init() {
    if (ready) return;
    ensureTable(db, 'anc_cards', `(id INTEGER PRIMARY KEY AUTOINCREMENT, patient_id INTEGER UNIQUE,
      lmp TEXT, edd TEXT, gravida INTEGER, para INTEGER, abortions INTEGER, live_births INTEGER,
      blood_group TEXT, risk TEXT DEFAULT 'low', high_risk_reason TEXT, height REAL, pre_pregnancy_weight REAL,
      registered_on TEXT DEFAULT CURRENT_TIMESTAMP, status TEXT DEFAULT 'active', notes TEXT, created_by INTEGER)`);
    ensureTable(db, 'anc_visits', `(id INTEGER PRIMARY KEY AUTOINCREMENT, card_id INTEGER, visit_no INTEGER,
      on_date TEXT, weeks INTEGER, weight REAL, bp_sys INTEGER, bp_dia INTEGER, hb REAL, urine_albumin TEXT,
      urine_sugar TEXT, fundal_height REAL, fetal_heart INTEGER, presentation TEXT, edema TEXT,
      tt_dose TEXT, ifa_given INTEGER DEFAULT 0, calcium_given INTEGER DEFAULT 0, danger_signs TEXT,
      advice TEXT, next_visit TEXT, recorded_by INTEGER, created_at TEXT DEFAULT CURRENT_TIMESTAMP)`);
    ensureColumn(db, 'anc_cards', 'next_visit', 'TEXT');
    ready = true;
  }
  const cardOut = (c) => {
    if (!c) return null;
    const weeks = weeksAt(c.lmp, today());
    return { ...c, weeks: weeks === null ? null : weeks, trimester: weeks === null ? null : weeks < 13 ? 1 : weeks < 28 ? 2 : 3, edd: c.edd || eddFrom(c.lmp) };
  };

  app.post('/api/anc', auth(['doctor', 'nurse', 'reception', 'admin']), (req, res) => {
    init();
    const b = req.body || {};
    if (!b.patient_id) return res.status(400).json({ error: 'Patient chahiye' });
    const existing = db.prepare('SELECT * FROM anc_cards WHERE patient_id=?').get(b.patient_id);
    const edd = b.edd || eddFrom(b.lmp);
    if (existing) {
      db.prepare('UPDATE anc_cards SET lmp=COALESCE(?,lmp), edd=COALESCE(?,edd), gravida=COALESCE(?,gravida), para=COALESCE(?,para), blood_group=COALESCE(?,blood_group), risk=COALESCE(?,risk), high_risk_reason=COALESCE(?,high_risk_reason), height=COALESCE(?,height), notes=COALESCE(?,notes) WHERE id=?')
        .run(b.lmp || null, edd || null, b.gravida || null, b.para || null, b.blood_group || null, b.risk || null, b.high_risk_reason || null, b.height || null, b.notes || null, existing.id);
      return res.json(cardOut(db.prepare('SELECT * FROM anc_cards WHERE id=?').get(existing.id)));
    }
    const r = db.prepare(`INSERT INTO anc_cards(patient_id,lmp,edd,gravida,para,abortions,live_births,blood_group,risk,high_risk_reason,height,pre_pregnancy_weight,notes,created_by)
      VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?)`).run(b.patient_id, b.lmp || null, edd || null, b.gravida || null, b.para || null,
      b.abortions || 0, b.live_births || null, b.blood_group || null, b.risk || 'low', b.high_risk_reason || null,
      b.height || null, b.pre_pregnancy_weight || null, b.notes || null, req.user.id);
    audit(req.user.id, 'anc-register', 'patient', b.patient_id, `EDD ${edd || '—'}`);
    res.json(cardOut(db.prepare('SELECT * FROM anc_cards WHERE id=?').get(r.lastInsertRowid)));
  });

  app.get('/api/patients/:id/anc', auth(), (req, res) => {
    init();
    const card = db.prepare('SELECT * FROM anc_cards WHERE patient_id=?').get(req.params.id);
    if (!card) return res.json({ card: null, visits: [], schedule: [], danger_signs: DANGER });
    const visits = db.prepare('SELECT * FROM anc_visits WHERE card_id=? ORDER BY visit_no').all(card.id)
      .map((v) => ({ ...v, danger_signs: parse(v.danger_signs, []) }));
    const weeks = weeksAt(card.lmp, today());
    // The schedule the nurse checks off: 12, 16, 20, 24, 28, 30, 32, 34, 36, then weekly.
    const planned = [12, 16, 20, 24, 28, 30, 32, 34, 36, 37, 38, 39, 40];
    const schedule = planned.map((w) => ({ week: w, due_on: card.lmp ? addDays(card.lmp, w * 7) : null, done: visits.some((v) => v.weeks !== null && Math.abs((v.weeks || 0) - w) <= 1) }));
    res.json({ card: cardOut(card), visits, schedule, danger_signs: DANGER, due_now: weeks !== null && schedule.some((s) => !s.done && s.week >= weeks && s.week <= weeks + 2) });
  });

  app.post('/api/anc/:id/visit', auth(['doctor', 'nurse']), (req, res) => {
    init();
    const card = db.prepare('SELECT * FROM anc_cards WHERE id=?').get(req.params.id);
    if (!card) return res.status(404).json({ error: 'ANC card nahi mila' });
    const b = req.body || {};
    const n = (db.prepare('SELECT COUNT(*) c FROM anc_visits WHERE card_id=?').get(card.id) || {}).c + 1;
    const on = b.on_date || today();
    const weeks = b.weeks != null ? b.weeks : weeksAt(card.lmp, on);
    const signs = Array.isArray(b.danger_signs) ? b.danger_signs : [];
    const r = db.prepare(`INSERT INTO anc_visits(card_id,visit_no,on_date,weeks,weight,bp_sys,bp_dia,hb,urine_albumin,urine_sugar,fundal_height,fetal_heart,presentation,edema,tt_dose,ifa_given,calcium_given,danger_signs,advice,next_visit,recorded_by)
      VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`).run(card.id, n, on, weeks, b.weight || null, b.bp_sys || null, b.bp_dia || null,
      b.hb || null, b.urine_albumin || null, b.urine_sugar || null, b.fundal_height || null, b.fetal_heart || null,
      b.presentation || null, b.edema || null, b.tt_dose || null, b.ifa_given ? 1 : 0, b.calcium_given ? 1 : 0,
      J(signs), b.advice || null, b.next_visit || null, req.user.id);
    // Danger signs and a high BP move the card to high risk and ring the doctor.
    const highRisk = signs.length > 0 || Number(b.bp_sys || 0) >= 140 || Number(b.hb || 99) < 8;
    if (highRisk) {
      db.prepare("UPDATE anc_cards SET risk='high', high_risk_reason=COALESCE(?,high_risk_reason) WHERE id=?").run(signs.join(', ') || 'high BP / low Hb', card.id);
      if (global.__alarms) {
        const p = db.prepare('SELECT name FROM patients WHERE id=?').get(card.patient_id) || {};
        try { global.__alarms.raise({ kind: 'anc', severity: signs.length ? 'critical' : 'warn', title: `ANC high risk · ${p.name || 'patient'}`, body: signs.length ? signs.join(', ') : `BP ${b.bp_sys || '—'}/${b.bp_dia || '—'} · Hb ${b.hb || '—'}`, patient_id: card.patient_id, source: 'anc' }); } catch (_) {}
      }
    }
    if (b.next_visit) db.prepare('UPDATE anc_cards SET next_visit=? WHERE id=?').run(b.next_visit, card.id);
    audit(req.user.id, 'anc-visit', 'patient', card.patient_id, `week ${weeks}`);
    res.json(db.prepare('SELECT * FROM anc_visits WHERE id=?').get(r.lastInsertRowid));
  });

  // Everyone whose next ANC visit is due or overdue.
  app.get('/api/anc/due', auth(['admin', 'doctor', 'nurse', 'reception']), (req, res) => {
    init();
    const rows = db.prepare(`SELECT c.*, p.name patient_name, p.phone, p.uhid,
        (SELECT MAX(on_date) FROM anc_visits v WHERE v.card_id=c.id) last_visit,
        (SELECT COUNT(*) FROM anc_visits v WHERE v.card_id=c.id) visits
      FROM anc_cards c JOIN patients p ON p.id=c.patient_id WHERE c.status='active'`).all()
      .map((c) => ({ ...cardOut(c), overdue: c.next_visit ? c.next_visit < today() : false }));
    res.json({ rows, due: rows.filter((r) => r.next_visit && r.next_visit <= today()).length, high_risk: rows.filter((r) => r.risk === 'high').length });
  });
};
