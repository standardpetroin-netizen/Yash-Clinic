// Day-care and inpatient beds: a bed board, admission, nursing notes, charges
// and a discharge that turns into a normal invoice. Dialysis, chemo, endoscopy
// and observation patients all sit on a bed for a few hours; without this the
// clinic cannot say who is on which bed or what that bed has earned.
const { ensureTable, ensureColumn } = require('./util');

const ZONES = ['day_care', 'observation', 'procedure', 'icu', 'private', 'general'];
const BED_TYPES = { hourly: 'Hourly', daily: 'Daily', procedure: 'Per procedure' };

module.exports = ({ app, db, auth, audit, nowIso, today, J }) => {
  let ready = false;
  function init() {
    if (ready) return;
    ensureTable(db, 'beds', `(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT, zone TEXT DEFAULT 'day_care',
      kind TEXT DEFAULT 'hourly', rate REAL DEFAULT 0, status TEXT DEFAULT 'free',
      note TEXT, created_at TEXT DEFAULT CURRENT_TIMESTAMP)`);
    ensureTable(db, 'admissions', `(id INTEGER PRIMARY KEY AUTOINCREMENT, patient_id INTEGER, bed_id INTEGER,
      doctor_id INTEGER, reason TEXT, package_name TEXT, package_amount REAL DEFAULT 0,
      admitted_at TEXT, expected_hours REAL, discharged_at TEXT, status TEXT DEFAULT 'active',
      advice TEXT, invoice_id INTEGER, admitted_by INTEGER, created_at TEXT DEFAULT CURRENT_TIMESTAMP)`);
    ensureTable(db, 'nursing_notes', `(id INTEGER PRIMARY KEY AUTOINCREMENT, admission_id INTEGER, shift TEXT,
      bp_sys INTEGER, bp_dia INTEGER, pulse INTEGER, temp REAL, spo2 INTEGER, pain INTEGER,
      intake_ml INTEGER, output_ml INTEGER, note TEXT, by_user INTEGER, created_at TEXT DEFAULT CURRENT_TIMESTAMP)`);
    ensureTable(db, 'admission_charges', `(id INTEGER PRIMARY KEY AUTOINCREMENT, admission_id INTEGER,
      category TEXT DEFAULT 'service', item TEXT, qty REAL DEFAULT 1, rate REAL DEFAULT 0,
      gst_pct REAL DEFAULT 0, by_user INTEGER, created_at TEXT DEFAULT CURRENT_TIMESTAMP)`);
    ensureColumn(db, 'admissions', 'expected_hours', 'REAL');
    ready = true;
  }

  const bedCharge = (bed, hours) => {
    if (!bed) return { qty: 0, amount: 0 };
    const rate = Number(bed.rate || 0);
    if (bed.kind === 'daily') { const d = Math.max(1, Math.ceil(hours / 24)); return { qty: d, amount: d * rate, unit: 'day' }; }
    if (bed.kind === 'procedure') return { qty: 1, amount: rate, unit: 'procedure' };
    const h = Math.max(1, Math.ceil(hours)); return { qty: h, amount: h * rate, unit: 'hour' };
  };

  function charges(admissionId) {
    init();
    return db.prepare('SELECT * FROM admission_charges WHERE admission_id=? ORDER BY id').all(admissionId)
      .map((c) => ({ ...c, amount: Math.round(Number(c.qty) * Number(c.rate) * 100) / 100 }));
  }

  function hours(adm) {
    const from = Date.parse(adm.admitted_at || adm.created_at || nowIso());
    const to = adm.discharged_at ? Date.parse(adm.discharged_at) : Date.now();
    if (isNaN(from) || isNaN(to)) return 0;
    return Math.max(0, (to - from) / 3600000);
  }

  function bill(adm) {
    const bed = db.prepare('SELECT * FROM beds WHERE id=?').get(adm.bed_id);
    const h = hours(adm);
    const bedPart = bedCharge(bed, h);
    const items = charges(adm.id);
    const lines = [];
    if (bedPart.amount > 0) lines.push({ item: (bed && bed.name) || 'Bed', category: 'bed', qty: bedPart.qty, rate: Number(bed.rate || 0), gst_pct: 0, amount: bedPart.amount });
    items.forEach((c) => lines.push({ item: c.item, category: c.category, qty: Number(c.qty), rate: Number(c.rate), gst_pct: Number(c.gst_pct || 0), amount: c.amount }));
    if (Number(adm.package_amount || 0) > 0) lines.push({ item: adm.package_name || 'Package', category: 'package', qty: 1, rate: Number(adm.package_amount), gst_pct: 0, amount: Number(adm.package_amount) });
    const sub = lines.reduce((s, l) => s + l.amount, 0);
    const gst = lines.reduce((s, l) => s + (l.amount * Number(l.gst_pct || 0)) / 100, 0);
    return { lines, hours: Math.round(h * 10) / 10, bed: bedPart, subtotal: Math.round(sub * 100) / 100, gst: Math.round(gst * 100) / 100, total: Math.round((sub + gst) * 100) / 100 };
  }

  function one(id) {
    init();
    const adm = db.prepare(`SELECT a.*, p.name patient_name, p.uhid, p.phone, u.name doctor_name, b.name bed_name, b.zone, b.kind bed_kind, b.rate bed_rate
      FROM admissions a LEFT JOIN patients p ON p.id=a.patient_id LEFT JOIN users u ON u.id=a.doctor_id
      LEFT JOIN beds b ON b.id=a.bed_id WHERE a.id=?`).get(id);
    if (!adm) return null;
    return {
      ...adm,
      hours: Math.round(hours(adm) * 10) / 10,
      notes: db.prepare('SELECT n.*, u.name by_name FROM nursing_notes n LEFT JOIN users u ON u.id=n.by_user WHERE n.admission_id=? ORDER BY n.id DESC').all(id),
      charges: charges(id),
      bill: bill(adm),
    };
  }

  app.get('/api/beds', auth(), (req, res) => {
    init();
    res.json(db.prepare('SELECT * FROM beds ORDER BY zone, name').all());
  });

  app.post('/api/beds', auth(['admin', 'reception', 'nurse']), (req, res) => {
    init();
    const b = req.body || {};
    if (!b.name) return res.status(400).json({ error: 'bed ka naam chahiye' });
    const kind = BED_TYPES[b.kind] ? b.kind : 'hourly';
    const zone = ZONES.includes(b.zone) ? b.zone : 'day_care';
    const r = db.prepare('INSERT INTO beds(name,zone,kind,rate,note) VALUES(?,?,?,?,?)')
      .run(String(b.name).trim(), zone, kind, Number(b.rate || 0), b.note || null);
    audit(req.user.id, 'bed.create', 'bed', r.lastInsertRowid, b.name);
    res.json(db.prepare('SELECT * FROM beds WHERE id=?').get(r.lastInsertRowid));
  });

  app.put('/api/beds/:id', auth(['admin', 'reception', 'nurse']), (req, res) => {
    init();
    const bed = db.prepare('SELECT * FROM beds WHERE id=?').get(req.params.id);
    if (!bed) return res.status(404).json({ error: 'Not found' });
    const b = req.body || {};
    if (b.status === 'maintenance' && db.prepare("SELECT COUNT(*) n FROM admissions WHERE bed_id=? AND status='active'").get(bed.id).n > 0)
      return res.status(400).json({ error: 'bed par patient hai' });
    db.prepare('UPDATE beds SET name=?, zone=?, kind=?, rate=?, status=?, note=? WHERE id=?').run(
      b.name !== undefined ? String(b.name) : bed.name,
      b.zone !== undefined && ZONES.includes(b.zone) ? b.zone : bed.zone,
      b.kind !== undefined && BED_TYPES[b.kind] ? b.kind : bed.kind,
      b.rate !== undefined ? Number(b.rate) : bed.rate,
      b.status !== undefined ? String(b.status) : bed.status,
      b.note !== undefined ? b.note : bed.note,
      bed.id);
    res.json(db.prepare('SELECT * FROM beds WHERE id=?').get(bed.id));
  });

  // The board: every bed with its occupant, how long and what it has earned so far.
  app.get('/api/beds/board', auth(), (req, res) => {
    init();
    const beds = db.prepare('SELECT * FROM beds ORDER BY zone, name').all();
    const active = db.prepare(`SELECT a.*, p.name patient_name, p.uhid, u.name doctor_name FROM admissions a
      LEFT JOIN patients p ON p.id=a.patient_id LEFT JOIN users u ON u.id=a.doctor_id WHERE a.status='active'`).all();
    const rows = beds.map((bed) => {
      const adm = active.find((a) => Number(a.bed_id) === Number(bed.id));
      const b = adm ? bill(adm) : null;
      return {
        ...bed,
        occupied: !!adm,
        admission_id: adm ? adm.id : null,
        patient_id: adm ? adm.patient_id : null,
        patient_name: adm ? adm.patient_name : null,
        uhid: adm ? adm.uhid : null,
        doctor_name: adm ? adm.doctor_name : null,
        reason: adm ? adm.reason : null,
        admitted_at: adm ? adm.admitted_at : null,
        hours: adm ? Math.round(hours(adm) * 10) / 10 : 0,
        running_total: b ? b.total : 0,
        overdue: adm && adm.expected_hours ? hours(adm) > Number(adm.expected_hours) : false,
      };
    });
    const free = rows.filter((r) => !r.occupied && r.status !== 'maintenance').length;
    res.json({
      rows,
      summary: {
        beds: rows.length, free, occupied: rows.filter((r) => r.occupied).length,
        maintenance: rows.filter((r) => r.status === 'maintenance').length,
        running_total: Math.round(rows.reduce((s, r) => s + Number(r.running_total || 0), 0) * 100) / 100,
        overdue: rows.filter((r) => r.overdue).length,
      },
    });
  });

  app.post('/api/admissions', auth(['admin', 'reception', 'nurse', 'doctor']), (req, res) => {
    init();
    const b = req.body || {};
    const patient = db.prepare('SELECT * FROM patients WHERE id=?').get(b.patient_id);
    if (!patient) return res.status(400).json({ error: 'patient chahiye' });
    const bed = b.bed_id ? db.prepare('SELECT * FROM beds WHERE id=?').get(b.bed_id) : null;
    if (b.bed_id && !bed) return res.status(400).json({ error: 'bed nahi mila' });
    if (bed && bed.status === 'maintenance') return res.status(400).json({ error: 'bed maintenance mein hai' });
    if (bed) {
      const taken = db.prepare("SELECT id FROM admissions WHERE bed_id=? AND status='active'").get(bed.id);
      if (taken) return res.status(409).json({ error: 'bed par pehle se patient hai', admission_id: taken.id });
    }
    const r = db.prepare(`INSERT INTO admissions(patient_id,bed_id,doctor_id,reason,package_name,package_amount,admitted_at,expected_hours,admitted_by)
      VALUES(?,?,?,?,?,?,?,?,?)`).run(patient.id, bed ? bed.id : null, b.doctor_id || null, b.reason || null,
      b.package_name || null, Number(b.package_amount || 0), nowIso(), b.expected_hours != null ? Number(b.expected_hours) : null, req.user.id);
    if (bed) db.prepare("UPDATE beds SET status='occupied' WHERE id=?").run(bed.id);
    audit(req.user.id, 'admission.create', 'admission', r.lastInsertRowid, `${patient.name} -> ${bed ? bed.name : 'no bed'}`);
    res.json(one(r.lastInsertRowid));
  });

  app.get('/api/admissions', auth(), (req, res) => {
    init();
    const status = req.query.status;
    let sql = `SELECT a.*, p.name patient_name, p.uhid, u.name doctor_name, b.name bed_name, b.zone FROM admissions a
      LEFT JOIN patients p ON p.id=a.patient_id LEFT JOIN users u ON u.id=a.doctor_id LEFT JOIN beds b ON b.id=a.bed_id WHERE 1=1`;
    const args = [];
    if (status === 'active') sql += " AND a.status='active'";
    if (status === 'closed') sql += " AND a.status<>'active'";
    if (req.query.patient_id) { sql += ' AND a.patient_id=?'; args.push(req.query.patient_id); }
    const rows = db.prepare(sql + ' ORDER BY a.id DESC LIMIT 100').all(...args);
    res.json(rows.map((a) => ({ ...a, hours: Math.round(hours(a) * 10) / 10, running_total: bill(a).total })));
  });

  app.get('/api/admissions/:id', auth(), (req, res) => {
    const a = one(req.params.id);
    if (!a) return res.status(404).json({ error: 'Not found' });
    res.json(a);
  });

  app.post('/api/admissions/:id/note', auth(['nurse', 'doctor', 'admin']), (req, res) => {
    init();
    const adm = db.prepare('SELECT * FROM admissions WHERE id=?').get(req.params.id);
    if (!adm) return res.status(404).json({ error: 'Not found' });
    if (adm.status !== 'active') return res.status(400).json({ error: 'admission band hai' });
    const b = req.body || {};
    if (!b.note && b.bp_sys == null && b.spo2 == null && b.pulse == null) return res.status(400).json({ error: 'note ya ek reading chahiye' });
    const num = (v) => (v === undefined || v === null || v === '' ? null : Number(v));
    const r = db.prepare(`INSERT INTO nursing_notes(admission_id,shift,bp_sys,bp_dia,pulse,temp,spo2,pain,intake_ml,output_ml,note,by_user)
      VALUES(?,?,?,?,?,?,?,?,?,?,?,?)`).run(adm.id, b.shift || null, num(b.bp_sys), num(b.bp_dia), num(b.pulse), num(b.temp),
      num(b.spo2), num(b.pain), num(b.intake_ml), num(b.output_ml), b.note || null, req.user.id);
    audit(req.user.id, 'admission.note', 'admission', adm.id, (b.note || '').slice(0, 120));
    res.json(db.prepare('SELECT * FROM nursing_notes WHERE id=?').get(r.lastInsertRowid));
  });

  app.post('/api/admissions/:id/charge', auth(['nurse', 'doctor', 'admin', 'reception']), (req, res) => {
    init();
    const adm = db.prepare('SELECT * FROM admissions WHERE id=?').get(req.params.id);
    if (!adm) return res.status(404).json({ error: 'Not found' });
    if (adm.status !== 'active') return res.status(400).json({ error: 'admission band hai' });
    const b = req.body || {};
    if (!b.item || b.rate == null) return res.status(400).json({ error: 'item aur rate chahiye' });
    const r = db.prepare('INSERT INTO admission_charges(admission_id,category,item,qty,rate,gst_pct,by_user) VALUES(?,?,?,?,?,?,?)')
      .run(adm.id, b.category || 'service', String(b.item), Number(b.qty || 1), Number(b.rate), Number(b.gst_pct || 0), req.user.id);
    res.json({ ok: true, id: r.lastInsertRowid, bill: bill(adm) });
  });

  // Discharge frees the bed and raises one normal invoice, so the money path is
  // exactly the same one reception already reconciles at night.
  app.post('/api/admissions/:id/discharge', auth(['admin', 'doctor', 'nurse']), (req, res) => {
    init();
    const adm = db.prepare('SELECT * FROM admissions WHERE id=?').get(req.params.id);
    if (!adm) return res.status(404).json({ error: 'Not found' });
    if (adm.status !== 'active') return res.status(400).json({ error: 'pehle se discharge ho chuka' });
    const b = req.body || {};
    const at = nowIso();
    db.prepare("UPDATE admissions SET status='discharged', discharged_at=?, advice=? WHERE id=?").run(at, b.advice || null, adm.id);
    if (adm.bed_id) db.prepare("UPDATE beds SET status='free' WHERE id=?").run(adm.bed_id);
    const closed = db.prepare('SELECT * FROM admissions WHERE id=?').get(adm.id);
    const b2 = bill(closed);
    let invoiceId = null;
    try {
      const items = b2.lines.map((l) => ({ item: l.item, qty: l.qty, rate: l.rate, gst_pct: l.gst_pct, amount: l.amount }));
      const r = db.prepare(`INSERT INTO invoices(patient_id,kind,items,subtotal,discount,gst,total,doctor_id,created_by)
        VALUES(?,?,?,?,?,?,?,?,?)`).run(adm.patient_id, 'daycare', J(items), b2.subtotal, 0, b2.gst, b2.total, adm.doctor_id || null, req.user.id);
      invoiceId = r.lastInsertRowid;
      db.prepare('UPDATE admissions SET invoice_id=? WHERE id=?').run(invoiceId, adm.id);
    } catch (e) {
      console.error('[ipd] invoice:', e.message);
    }
    audit(req.user.id, 'admission.discharge', 'admission', adm.id, `total ${b2.total} invoice ${invoiceId || 'none'}`);
    res.json({ ok: true, admission: one(adm.id), bill: b2, invoice_id: invoiceId });
  });

  app.get('/api/ipd/summary', auth(), (req, res) => {
    init();
    const d = today();
    const beds = db.prepare('SELECT COUNT(*) n FROM beds').get().n;
    const active = db.prepare("SELECT COUNT(*) n FROM admissions WHERE status='active'").get().n;
    const todayAdm = db.prepare('SELECT COUNT(*) n FROM admissions WHERE date(admitted_at)=?').get(d).n;
    const todayOut = db.prepare("SELECT COUNT(*) n FROM admissions WHERE status='discharged' AND date(discharged_at)=?").get(d).n;
    const earned = db.prepare("SELECT COALESCE(SUM(total),0) s FROM invoices WHERE kind='daycare' AND date(created_at)=?").get(d).s;
    const running = db.prepare("SELECT * FROM admissions WHERE status='active'").all().reduce((s, a) => s + bill(a).total, 0);
    res.json({ beds, occupied: active, free: Math.max(0, beds - active), admitted_today: todayAdm, discharged_today: todayOut,
      billed_today: Math.round(Number(earned) * 100) / 100, running_total: Math.round(running * 100) / 100 });
  });

  return { bill, hours };
};
