// The clinic paperwork layer: consent forms a patient actually signs, a plain
// statement of what they paid, their own reports in the app, an honest DPDP
// purge, an emergency tray that is checked instead of assumed, and a UPI QR
// that needs no gateway and no commission.
const { ensureTable, ensureColumn } = require('./util');
const { PDF } = require('./pdf');

const CONSENT_TEMPLATES = {
  procedure: {
    title: 'Consent for a procedure',
    body: [
      'I, {name}, aged {age}, of {city}, agree to have the procedure "{procedure}" done at Yash Clinic by Dr {doctor}.',
      'The doctor has explained to me, in a language I understand, what the procedure involves, why it is being done, the expected benefit, and the risks including pain, bleeding, infection, bruising, fainting and, rarely, allergy to a medicine or a dressing reaction.',
      'I have told the clinic about my allergies, my current medicines, whether I am pregnant or breastfeeding, and my long term illnesses (diabetes, blood pressure, heart, kidney, thyroid).',
      'I understand that I may refuse this procedure at any time, that I may ask for a second opinion, and that no guarantee of a cure has been given to me.',
      'I agree that photographs of the treated area may be kept in my record for my own follow up, and will not be shared publicly without my written permission.',
    ],
  },
  day_care: {
    title: 'Consent for day-care treatment',
    body: [
      'I, {name}, aged {age}, of {city}, agree to be treated as a day-care patient at Yash Clinic for "{procedure}".',
      'I understand I will be observed on a bed for a few hours, that my blood pressure, pulse and oxygen will be checked, and that I will be allowed home only when the doctor and nurse are satisfied.',
      'I have been told about the medicines that will be given, including any injection, and about the warning signs for which I must come back at once: breathlessness, chest pain, swelling at the injection site, rash, fever, vomiting, or feeling faint.',
      'I agree to stay until discharge is recorded, and to follow the advice and review date given to me.',
      'I will not drive myself home after a sedative or an injection that can cause drowsiness.',
    ],
  },
  injection: {
    title: 'Consent for an injection or infusion',
    body: [
      'I, {name}, aged {age}, agree to receive "{procedure}" at Yash Clinic.',
      'I have been told why it is being given, how long it takes, and the possible side effects: pain or swelling at the site, redness, fever, shivering, rash, dizziness and, rarely, a severe allergic reaction.',
      'I have told the clinic about my allergies and about any earlier reaction to an injection or a drip.',
      'I understand the nurse will watch me for at least 15 minutes after starting, and that I should tell the staff at once if I feel uneasy.',
    ],
  },
  teleconsult: {
    title: 'Consent for a teleconsultation',
    body: [
      'I, {name}, agree to be consulted by Dr {doctor} over a video or voice call.',
      'I understand that a teleconsultation has limits: the doctor cannot examine me physically, and may ask me to visit the clinic or a hospital for tests or examination.',
      'I agree that the doctor may give advice, prescribe medicines and share a prescription with me over the phone or app.',
      'I understand my call is not recorded, my details are kept private, and the doctor may stop the consultation and ask me to come in if it is not safe to advise me remotely.',
    ],
  },
  lab_sample: {
    title: 'Consent for a blood or sample test',
    body: [
      'I, {name}, aged {age}, agree to give a blood or other sample for "{procedure}" at Yash Clinic.',
      'I have been told how the sample will be taken, that it may hurt briefly, and that a bruise may form at the site.',
      'I understand the sample will be used only for the tests ordered, that results go to me and to my doctor, and that my leftover sample is discarded safely as per biomedical waste rules.',
      'I agree to inform the lab staff before the test if I am on a blood thinner, have fainted during a previous blood test, or have a needle injury history.',
    ],
  },
};

module.exports = ({ app, db, auth, audit, J, parse, nowIso, today }) => {
  let ready = false;
  function init() {
    if (ready) return;
    ensureTable(db, 'consents', `(id INTEGER PRIMARY KEY AUTOINCREMENT, patient_id INTEGER, visit_id INTEGER,
      kind TEXT DEFAULT 'procedure', title TEXT, body TEXT, fields TEXT, sign_name TEXT, sign_data TEXT,
      signed_at TEXT, witness TEXT, lang TEXT DEFAULT 'en', created_by INTEGER, revoked INTEGER DEFAULT 0,
      created_at TEXT DEFAULT CURRENT_TIMESTAMP)`);
    ensureTable(db, 'emergency_checks', `(id INTEGER PRIMARY KEY AUTOINCREMENT, item TEXT, checked_on TEXT,
      ok INTEGER DEFAULT 1, expires_on TEXT, note TEXT, by_user INTEGER, created_at TEXT DEFAULT CURRENT_TIMESTAMP)`);
    ensureTable(db, 'emergency_contacts', `(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT, kind TEXT,
      phone TEXT, address TEXT, note TEXT)`);
    ensureColumn(db, 'invoices', 'upi_ref', 'TEXT');
    ensureColumn(db, 'patients', 'city', 'TEXT');
    ensureColumn(db, 'patients', 'email', 'TEXT');
    ensureColumn(db, 'patients', 'aadhaar', 'TEXT');
    ensureColumn(db, 'patients', 'anonymised_at', 'TEXT');
    ensureColumn(db, 'patients', 'anonymised_note', 'TEXT');
    ready = true;
  }

  const settings = (key, dflt) => {
    try { const r = db.prepare('SELECT value FROM settings WHERE key=?').get(key); return r ? parse(r.value, dflt) : dflt; } catch { return dflt; }
  };
  const money = (n) => 'Rs ' + Number(n || 0).toFixed(2);

  // ---------------------------------------------------------------- consent ---
  function fill(tpl, vals) {
    return tpl.replace(/\{(\w+)\}/g, (m, k) => (vals[k] === undefined || vals[k] === null || vals[k] === '' ? '—' : String(vals[k])));
  }

  app.get('/api/consent-templates', auth(), (req, res) => {
    res.json(Object.entries(CONSENT_TEMPLATES).map(([kind, t]) => ({ kind, title: t.title })));
  });

  app.post('/api/consents', auth(['doctor', 'nurse', 'reception', 'admin']), (req, res) => {
    init();
    const b = req.body || {};
    const p = db.prepare('SELECT * FROM patients WHERE id=?').get(b.patient_id);
    if (!p) return res.status(404).json({ error: 'Patient nahi mila' });
    const kind = CONSENT_TEMPLATES[b.kind] ? b.kind : 'procedure';
    const tpl = CONSENT_TEMPLATES[kind];
    const doc = b.doctor_id ? db.prepare('SELECT name FROM users WHERE id=?').get(b.doctor_id) : null;
    const age = p.dob ? Math.max(0, Math.floor((Date.now() - new Date(p.dob).getTime()) / 31557600000)) : (p.age || '—');
    const vals = {
      name: p.name, age, city: p.city || '—', procedure: b.procedure || b.subject || tpl.title,
      doctor: (doc && doc.name) || b.doctor_name || '—',
    };
    const body = tpl.body.map((line) => fill(line, vals));
    const r = db.prepare(`INSERT INTO consents(patient_id,visit_id,kind,title,body,fields,sign_name,sign_data,signed_at,witness,lang,created_by)
      VALUES(?,?,?,?,?,?,?,?,?,?,?,?)`).run(
      p.id, b.visit_id || null, kind, tpl.title, J(body), J(vals),
      b.sign_name || p.name, b.sign_data || null, b.sign_name ? nowIso() : null, b.witness || null, b.lang || 'en', req.user.id);
    audit(req.user.id, 'consent', 'patient', p.id, tpl.title);
    res.json({ ok: true, id: r.lastInsertRowid, title: tpl.title, body, signed: !!b.sign_name });
  });

  app.get('/api/consents', auth(), (req, res) => {
    init();
    const pid = Number(req.query.patient_id || 0);
    const rows = pid
      ? db.prepare('SELECT c.*, p.name patient_name, p.uhid FROM consents c LEFT JOIN patients p ON p.id=c.patient_id WHERE c.patient_id=? ORDER BY c.id DESC').all(pid)
      : db.prepare('SELECT c.*, p.name patient_name, p.uhid FROM consents c LEFT JOIN patients p ON p.id=c.patient_id ORDER BY c.id DESC LIMIT 200').all();
    res.json({ rows: rows.map((r) => ({ ...r, body: parse(r.body, []), fields: parse(r.fields, {}) })), total: rows.length });
  });

  app.post('/api/consents/:id/sign', auth(['doctor', 'nurse', 'reception', 'admin']), (req, res) => {
    init();
    const b = req.body || {};
    const c = db.prepare('SELECT * FROM consents WHERE id=?').get(Number(req.params.id));
    if (!c) return res.status(404).json({ error: 'Consent nahi mila' });
    db.prepare('UPDATE consents SET sign_name=?, sign_data=?, signed_at=?, witness=? WHERE id=?')
      .run(b.sign_name || c.sign_name, b.sign_data || c.sign_data, nowIso(), b.witness || c.witness, c.id);
    audit(req.user.id, 'consent-sign', 'patient', c.patient_id, 'signed');
    res.json({ ok: true });
  });

  app.get('/api/consents/:id/pdf', auth(), (req, res) => {
    init();
    const c = db.prepare('SELECT c.*, p.name patient_name, p.uhid, p.age, p.phone, p.city FROM consents c LEFT JOIN patients p ON p.id=c.patient_id WHERE c.id=?').get(Number(req.params.id));
    if (!c) return res.status(404).json({ error: 'Consent nahi mila' });
    const clinic = settings('clinic', { name: 'Yash Clinic', address: '', phone: '', city: '' });
    const d = new PDF({ size: 'A4', margin: 40 });
    const body = parse(c.body, []) || [];
    d.text(clinic.name || 'Yash Clinic', 26, 46, { size: 15, bold: true });
    d.text([clinic.address, clinic.city, clinic.phone].filter(Boolean).join(' · '), 26, 64, { size: 8 });
    d.text(c.title, 26, 92, { size: 12, bold: true });
    d.text(`${c.patient_name || ''} · UHID ${c.uhid || '—'} · ${c.phone || ''}`, 26, 108, { size: 9 });
    let y = 128;
    body.forEach((line, i) => {
      const lines = d.wrap ? d.wrap(`${i + 1}. ${line}`, 543, 10) : [`${i + 1}. ${line}`];
      lines.forEach((l) => { d.text(l, 26, y, { size: 9.5 }); y += 13; });
      y += 4;
    });
    y = Math.min(y + 10, 690);
    d.line(26, y, 220, y, { width: 0.7 });
    d.text(c.sign_name || c.patient_name || '', 26, y + 11, { size: 10, bold: true });
    d.text(`Patient / attendant signature${c.signed_at ? ' · signed ' + String(c.signed_at).slice(0, 16).replace('T', ' ') : ' · not yet signed'}`, 26, y + 23, { size: 7.5 });
    if (c.witness) { d.line(300, y, 494, y, { width: 0.7 }); d.text(c.witness, 300, y + 11, { size: 10, bold: true }); d.text('Witness', 300, y + 23, { size: 7.5 }); }
    d.text('Kept in the patient record. A copy is given on request.', 26, d.H - 24, { size: 7 });
    res.setHeader('Content-Type', 'application/pdf');
    res.setHeader('Content-Disposition', `inline; filename="consent-${c.id}.pdf"`);
    res.send(d.build());
  });

  // -------------------------------------------------------------- statement ---
  function statement(pid) {
    init();
    const p = db.prepare('SELECT * FROM patients WHERE id=?').get(pid);
    if (!p) return null;
    const invoices = db.prepare('SELECT * FROM invoices WHERE patient_id=? ORDER BY id').all(pid);
    const payments = [];
    invoices.forEach((inv) => {
      (parse(inv.payments, []) || []).forEach((pay) => payments.push({
        invoice_id: inv.id, kind: inv.kind, at: pay.at || inv.created_at, amount: Number(pay.amount || 0),
        mode: pay.mode || 'cash', ref: pay.ref || pay.utr || null, by: pay.by || null,
      }));
    });
    const billed = invoices.reduce((s, i) => s + Number(i.total || 0), 0);
    const paid = invoices.reduce((s, i) => s + Number(i.paid || 0), 0);
    const w = db.prepare('SELECT balance FROM wallets WHERE patient_id=?').get(pid);
    return {
      patient: { id: p.id, name: p.name, uhid: p.uhid, phone: p.phone, city: p.city },
      billed, paid, due: Math.round((billed - paid) * 100) / 100, wallet: Number((w && w.balance) || 0),
      invoices: invoices.map((i) => ({ id: i.id, kind: i.kind, total: Number(i.total || 0), paid: Number(i.paid || 0), status: i.status, at: i.created_at })),
      payments: payments.sort((a, b) => String(a.at).localeCompare(String(b.at))),
    };
  }

  app.get('/api/patients/:id/statement', auth(), (req, res) => {
    const s = statement(Number(req.params.id));
    if (!s) return res.status(404).json({ error: 'Patient nahi mila' });
    res.json(s);
  });

  app.get('/api/patients/:id/statement.pdf', auth(), (req, res) => {
    const s = statement(Number(req.params.id));
    if (!s) return res.status(404).json({ error: 'Patient nahi mila' });
    const clinic = settings('clinic', { name: 'Yash Clinic', address: '', phone: '', city: '' });
    const d = new PDF({ size: 'A4', margin: 40 });
    d.text(clinic.name || 'Yash Clinic', 26, 46, { size: 15, bold: true });
    d.text([clinic.address, clinic.city, clinic.phone].filter(Boolean).join(' · '), 26, 64, { size: 8 });
    d.text('Patient statement', 26, 92, { size: 12, bold: true });
    d.text(`${s.patient.name} · UHID ${s.patient.uhid || '—'} · ${s.patient.phone || ''}`, 26, 108, { size: 9 });
    d.text(`As on ${today()}`, 460, 108, { size: 8 });
    let y = 132;
    const row = (a, b, c, dcol, e) => {
      d.text(String(a), 26, y, { size: 8.5 }); d.text(String(b), 250, y, { size: 8.5 });
      d.text(String(c), 350, y, { size: 8.5 }); d.text(String(dcol), 430, y, { size: 8.5 });
      if (e !== undefined) d.text(String(e), 500, y, { size: 8.5 });
      y += 13;
    };
    d.text('Bill', 26, y, { size: 8, bold: true }); d.text('Kind', 250, y, { size: 8, bold: true });
    d.text('Total', 350, y, { size: 8, bold: true }); d.text('Paid', 430, y, { size: 8, bold: true });
    d.text('Status', 500, y, { size: 8, bold: true }); y += 6; d.line(26, y, 543, y); y += 12;
    s.invoices.forEach((i) => row('#' + i.id, i.kind, money(i.total), money(i.paid), i.status));
    y += 6; d.line(26, y, 543, y); y += 14;
    d.text('Payments', 26, y, { size: 8, bold: true }); d.text('Mode', 250, y, { size: 8, bold: true });
    d.text('Amount', 350, y, { size: 8, bold: true }); d.text('When', 430, y, { size: 8, bold: true }); y += 6;
    d.line(26, y, 543, y); y += 12;
    s.payments.forEach((p) => row('Bill #' + p.invoice_id, p.mode + (p.ref ? ' · ' + p.ref : ''), money(p.amount), String(p.at || '').slice(0, 10)));
    if (y < 660) {
      y += 8;
      d.text(`Billed ${money(s.billed)}    Paid ${money(s.paid)}    Due ${money(s.due)}`, 26, y, { size: 10, bold: true });
      if (s.wallet) d.text(`Advance with clinic ${money(s.wallet)}`, 26, y + 15, { size: 9 });
    }
    d.text('Computer generated. Please tell us within 7 days if anything looks wrong.', 26, d.H - 24, { size: 7 });
    res.setHeader('Content-Type', 'application/pdf');
    res.setHeader('Content-Disposition', `inline; filename="statement-${s.patient.id}.pdf"`);
    res.send(d.build());
  });

  // ------------------------------------------------- patient's own records ---
  // Everything a patient should be able to open themselves, and nothing else.
  function myPatientId(req) {
    const u = req.user || {};
    if (u.role !== 'patient') return null;
    const p = db.prepare('SELECT id FROM patients WHERE user_id=? OR id=?').get(u.id, u.patient_id || 0);
    return p ? p.id : null;
  }

  app.get('/api/my/records', auth(['patient']), (req, res) => {
    init();
    const pid = myPatientId(req);
    if (!pid) return res.status(404).json({ error: 'Record nahi mila' });
    const p = db.prepare('SELECT * FROM patients WHERE id=?').get(pid);
    const rx = db.prepare('SELECT r.*, u.name doctor_name FROM prescriptions r LEFT JOIN users u ON u.id=r.doctor_id WHERE r.patient_id=? ORDER BY r.id DESC').all(pid)
      .map((r) => ({ id: r.id, at: r.created_at, doctor: r.doctor_name, items: parse(r.items, []) }));
    let att = {};
    try { att = Object.fromEntries(db.prepare('SELECT order_id, COUNT(*) n FROM lab_attachments GROUP BY order_id').all().map((r) => [r.order_id, r.n])); } catch (_) {}
    const lab = db.prepare(`SELECT o.*, t.name test_name FROM lab_orders o LEFT JOIN lab_tests t ON t.id=o.test_id
      WHERE o.patient_id=? ORDER BY o.id DESC`).all(pid)
      .map((o) => ({ id: o.id, test: o.test_name, status: o.status, at: o.created_at, reported_at: o.reported_at,
        findings: o.findings || null, impression: o.impression || null, reported_by: o.reported_by_name || null,
        attachment_count: att[o.id] || 0, results: parse(o.results, null) }));
    const docs = db.prepare('SELECT id, kind, title, created_at FROM documents WHERE patient_id=? ORDER BY id DESC').all(pid);
    const consents = db.prepare('SELECT id, kind, title, signed_at FROM consents WHERE patient_id=? ORDER BY id DESC').all(pid);
    const st = statement(pid);
    res.json({ patient: { name: p.name, uhid: p.uhid, phone: p.phone }, prescriptions: rx, labs: lab, documents: docs, consents, statement: { billed: st.billed, paid: st.paid, due: st.due, wallet: st.wallet } });
  });

  app.get('/api/my/prescriptions/:id/pdf', auth(['patient']), (req, res, next) => {
    const pid = myPatientId(req);
    const r = db.prepare('SELECT patient_id FROM prescriptions WHERE id=?').get(Number(req.params.id));
    if (!r || r.patient_id !== pid) return res.status(403).json({ error: 'Yeh aapka record nahi hai' });
    return next();
  }, (req, res) => res.redirect(307, `/api/prescriptions/${req.params.id}/pdf`));

  app.get('/api/my/lab/:id/report.pdf', auth(['patient']), (req, res, next) => {
    const pid = myPatientId(req);
    const o = db.prepare('SELECT patient_id FROM lab_orders WHERE id=?').get(Number(req.params.id));
    if (!o || o.patient_id !== pid) return res.status(403).json({ error: 'Yeh aapki report nahi hai' });
    return next();
  }, (req, res) => res.redirect(307, `/api/lab/orders/${req.params.id}/report.pdf`));

  app.get('/api/my/statement.pdf', auth(['patient']), (req, res) => {
    const pid = myPatientId(req);
    if (!pid) return res.status(404).json({ error: 'Record nahi mila' });
    res.redirect(307, `/api/patients/${pid}/statement.pdf`);
  });

  // ------------------------------------------------------------------ DPDP ---
  function purgePreview(years) {
    init();
    const cutoff = new Date(Date.now() - years * 365 * 86400000).toISOString().slice(0, 10);
    const stale = db.prepare(`SELECT COUNT(*) n FROM patients p WHERE NOT EXISTS
      (SELECT 1 FROM visits v WHERE v.patient_id=p.id AND date(v.created_at) >= ?)`).get(cutoff).n;
    const already = db.prepare('SELECT COUNT(*) n FROM patients WHERE anonymised_at IS NOT NULL').get().n;
    return { cutoff, stale_patients: stale, anonymised_already: already };
  }

  app.get('/api/dpdp/purge/preview', auth(['admin']), (req, res) => {
    init();
    const years = Number(req.query.years || settings('dpdp', {}).retention_years || 7);
    res.json({ ...purgePreview(years), retention_years: years });
  });

  // Anonymise, never delete the clinical trail: bills and visit counts stay for
  // statutory audit, the person stops being identifiable.
  app.post('/api/dpdp/purge', auth(['admin']), (req, res) => {
    init();
    const b = req.body || {};
    const years = Number(b.years || settings('dpdp', {}).retention_years || 7);
    const dry = b.dry_run !== false;
    const pv = purgePreview(years);
    if (dry) return res.json({ ok: true, dry_run: true, ...pv });
    const rows = db.prepare(`SELECT p.id, p.name, p.uhid FROM patients p WHERE p.anonymised_at IS NULL AND NOT EXISTS
      (SELECT 1 FROM visits v WHERE v.patient_id=p.id AND date(v.created_at) >= ?)`).all(pv.cutoff);
    const upd = db.prepare(`UPDATE patients SET name=?, phone=?, aadhaar=NULL, abha_id=NULL, address=NULL, city=NULL,
      email=NULL, anonymised_at=?, anonymised_note=? WHERE id=?`);
    let done = 0;
    rows.forEach((p) => {
      upd.run(`Retired record ${p.uhid || p.id}`, `0000000000`, nowIso(), `DPDP retention purge after ${years} years`, p.id);
      done += 1;
    });
    audit(req.user.id, 'dpdp-purge', 'patients', null, `${done} records anonymised after ${years} years`);
    res.json({ ok: true, dry_run: false, anonymised: done, cutoff: pv.cutoff, years });
  });

  // Fulfil one person's erasure request the same way, on their own id.
  app.post('/api/dpdp/requests/:id/purge', auth(['admin']), (req, res) => {
    init();
    const r = db.prepare('SELECT * FROM data_requests WHERE id=?').get(Number(req.params.id));
    if (!r) return res.status(404).json({ error: 'Request nahi mila' });
    if (!r.patient_id) return res.status(400).json({ error: 'Is request par patient nahi hai' });
    const b = req.body || {};
    if (b.confirm !== true) return res.status(400).json({ error: 'Confirm chahiye: yeh record hamesha ke liye badal dega' });
    const p = db.prepare('SELECT * FROM patients WHERE id=?').get(r.patient_id);
    if (!p) return res.status(404).json({ error: 'Patient nahi mila' });
    db.prepare(`UPDATE patients SET name=?, phone=?, aadhaar=NULL, abha_id=NULL, address=NULL, city=NULL, email=NULL,
      anonymised_at=?, anonymised_note=? WHERE id=?`)
      .run(`Erased record ${p.uhid || p.id}`, '0000000000', nowIso(), 'DPDP erasure request ' + r.id, p.id);
    db.prepare("UPDATE data_requests SET status='closed', resolution=?, resolved_on=?, resolved_by=? WHERE id=?")
      .run('Identity erased, clinical trail kept anonymised', today(), req.user.id, r.id);
    audit(req.user.id, 'dpdp-erase', 'patient', p.id, 'request ' + r.id);
    res.json({ ok: true, erased: p.id });
  });


  // ---------------------------------------------------- quick visit (web) ---
  // A doctor on a laptop should not need a drug picker: type the medicines,
  // and the visit closes with a prescription, a pharmacy order and a bill.
  app.post('/api/visits/:id/quick-complete', auth(['doctor', 'admin']), (req, res) => {
    init();
    const b = req.body || {};
    let visit = db.prepare('SELECT * FROM visits WHERE id=?').get(Number(req.params.id));
    if (!visit && b.appointment_id) {
      const appt = db.prepare('SELECT * FROM appointments WHERE id=?').get(Number(b.appointment_id));
      if (!appt) return res.status(404).json({ error: 'Appointment nahi mila' });
      const found = db.prepare('SELECT * FROM visits WHERE appointment_id=?').get(appt.id);
      if (found) visit = found;
      else {
        const r = db.prepare('INSERT INTO visits(appointment_id,patient_id,doctor_id,template) VALUES(?,?,?,?)')
          .run(appt.id, appt.patient_id, appt.doctor_id, 'general');
        visit = db.prepare('SELECT * FROM visits WHERE id=?').get(r.lastInsertRowid);
      }
    }
    if (!visit) return res.status(404).json({ error: 'Visit nahi mila' });
    const meds = Array.isArray(b.medicines) ? b.medicines.filter((m) => m && m.name) : [];
    const full = [];
    for (const m of meds) {
      let d = db.prepare('SELECT * FROM drugs WHERE lower(name)=lower(?)').get(String(m.name).trim());
      if (!d) {
        const ins = db.prepare('INSERT INTO drugs(name,generic,form,strength,price,gst) VALUES(?,?,?,?,?,?)')
          .run(String(m.name).trim(), m.generic || null, m.form || 'tablet', m.strength || null, Number(m.price || 0), 12);
        d = db.prepare('SELECT * FROM drugs WHERE id=?').get(ins.lastInsertRowid);
      }
      const days = Number(m.days || 5);
      const perDay = String(m.dosage || '1-0-1').split('-').reduce((a, x) => a + Number(x || 0), 0);
      full.push({ drug_id: d.id, name: d.name, generic: d.generic, strength: d.strength, form: d.form, dosage: m.dosage || '1-0-1', days, timing: m.timing || 'after food', qty: perDay * days });
    }
    db.prepare(`UPDATE visits SET diagnosis=COALESCE(?,diagnosis), advice=COALESCE(?,advice),
      follow_up_date=COALESCE(?,follow_up_date), status='completed' WHERE id=?`)
      .run(b.diagnosis || null, b.advice || null, b.follow_up_date || null, visit.id);
    if (visit.appointment_id) db.prepare("UPDATE appointments SET status='completed', ended_at=? WHERE id=?").run(nowIso(), visit.appointment_id);
    let rxId = null;
    if (full.length) {
      const r = db.prepare('INSERT INTO prescriptions(visit_id,patient_id,doctor_id,items,language) VALUES(?,?,?,?,?)')
        .run(visit.id, visit.patient_id, visit.doctor_id, J(full), b.language || 'en');
      rxId = r.lastInsertRowid;
      db.prepare('INSERT INTO pharmacy_orders(visit_id,patient_id,prescription_id) VALUES(?,?,?)').run(visit.id, visit.patient_id, rxId);
    }
    const doc = db.prepare('SELECT * FROM users WHERE id=?').get(visit.doctor_id) || {};
    let invoiceId = null;
    const ex = db.prepare("SELECT id FROM invoices WHERE visit_id=? AND kind='opd'").get(visit.id);
    if (ex) invoiceId = ex.id;
    else {
      const fee = Number(doc.fee || 0);
      invoiceId = db.prepare(`INSERT INTO invoices(patient_id,visit_id,kind,items,subtotal,gst,total,doctor_id,created_by)
        VALUES(?,?,?,?,?,?,?,?,?)`).run(visit.patient_id, visit.id, 'opd',
        J([{ item: 'Consultation - ' + (doc.name || 'doctor'), qty: 1, rate: fee, amount: fee }]), fee, 0, fee, doc.id || null, req.user.id).lastInsertRowid;
    }
    audit(req.user.id, 'quick-complete', 'visit', visit.id, `${full.length} medicines`);
    res.json({ ok: true, visit_id: visit.id, prescription_id: rxId, invoice_id: invoiceId });
  });

  // A QR drawn on the clinic's own server, so no outside service is called.
  app.get('/api/invoices/:id/upi.png', auth(), async (req, res) => {
    init();
    const inv = db.prepare('SELECT * FROM invoices WHERE id=?').get(Number(req.params.id));
    if (!inv) return res.status(404).json({ error: 'Bill nahi mila' });
    const pay = settings('payments', {});
    const vpa = pay.vpa || process.env.UPI_VPA || '';
    if (!vpa) return res.status(400).json({ error: 'UPI ID set nahi hai' });
    const due = Math.max(0, Number(inv.total || 0) - Number(inv.paid || 0));
    const name = pay.payee || settings('clinic', {}).name || 'Yash Clinic';
    const link = `upi://pay?pa=${encodeURIComponent(vpa)}&pn=${encodeURIComponent(name)}&am=${due.toFixed(2)}&cu=INR&tn=${encodeURIComponent('Bill ' + inv.id)}`;
    try {
      const QR = require('qrcode');
      const buf = await QR.toBuffer(link, { type: 'png', width: 320, margin: 1 });
      res.setHeader('Content-Type', 'image/png');
      res.send(buf);
    } catch (e) { res.status(500).json({ error: 'QR nahi ban paya' }); }
  });

  // ------------------------------------------------- emergency readiness ---
  const TRAY = [
    'Oxygen cylinder full and gauge working', 'Ambu bag with mask (adult + child)', 'Suction machine working',
    'Adrenaline 1:1000 ampoules in date', 'Hydrocortisone / dexamethasone in date', 'Atropine ampoules in date',
    'Deriphyllin / salbutamol nebuliser in date', 'IV fluids (NS, RL) in date', 'IV cannula, drip sets, tourniquet',
    'Glucose 25% ampoules', 'BP apparatus and stethoscope', 'Pulse oximeter with charged battery',
    'Glucometer with strips in date', 'Emergency drug list printed and visible', 'Crash cart seal intact',
  ];

  app.get('/api/emergency/readiness', auth(['admin', 'doctor', 'nurse']), (req, res) => {
    init();
    const checks = db.prepare(`SELECT * FROM emergency_checks ORDER BY id DESC LIMIT 400`).all();
    const latest = {};
    checks.forEach((c) => { if (!latest[c.item]) latest[c.item] = c; });
    const items = TRAY.map((item) => {
      const c = latest[item];
      const overdue = c ? (today() > String(c.expires_on || today())) : true;
      return { item, checked_on: c ? c.checked_on : null, ok: c ? !!c.ok : false, expires_on: c ? c.expires_on : null, note: c ? c.note : null, due: !c || overdue || !c.ok };
    });
    const contacts = db.prepare('SELECT * FROM emergency_contacts ORDER BY kind, name').all();
    res.json({ items, due: items.filter((i) => i.due).length, contacts, checked_at: checks[0] ? checks[0].created_at : null });
  });

  app.post('/api/emergency/check', auth(['admin', 'nurse', 'doctor']), (req, res) => {
    init();
    const b = req.body || {};
    if (!b.item) return res.status(400).json({ error: 'Kaun sa item check hua likhein' });
    const r = db.prepare('INSERT INTO emergency_checks(item,checked_on,ok,expires_on,note,by_user) VALUES(?,?,?,?,?,?)')
      .run(b.item, b.checked_on || today(), b.ok === false ? 0 : 1, b.expires_on || null, b.note || null, req.user.id);
    audit(req.user.id, 'emergency-check', 'clinic', r.lastInsertRowid, b.item);
    res.json({ ok: true, id: r.lastInsertRowid });
  });

  app.post('/api/emergency/contacts', auth(['admin']), (req, res) => {
    init();
    const b = req.body || {};
    if (!b.name || !b.phone) return res.status(400).json({ error: 'Naam aur phone chahiye' });
    const r = db.prepare('INSERT INTO emergency_contacts(name,kind,phone,address,note) VALUES(?,?,?,?,?)')
      .run(b.name, b.kind || 'hospital', b.phone, b.address || null, b.note || null);
    res.json({ ok: true, id: r.lastInsertRowid });
  });

  // ------------------------------------------------------------------- UPI ---
  // A QR is a text string. No gateway, no 2% cut, money lands straight in the
  // clinic account and reception writes the UTR back on the bill.
  app.get('/api/invoices/:id/upi', auth(), (req, res) => {
    init();
    const inv = db.prepare('SELECT * FROM invoices WHERE id=?').get(Number(req.params.id));
    if (!inv) return res.status(404).json({ error: 'Bill nahi mila' });
    const pay = settings('payments', {});
    const vpa = pay.vpa || process.env.UPI_VPA || '';
    const due = Math.max(0, Number(inv.total || 0) - Number(inv.paid || 0));
    if (!vpa) return res.json({ configured: false, due, note: 'UPI ID set karein: Ops centre > Payments' });
    const name = pay.payee || settings('clinic', {}).name || 'Yash Clinic';
    const link = `upi://pay?pa=${encodeURIComponent(vpa)}&pn=${encodeURIComponent(name)}&am=${due.toFixed(2)}&cu=INR&tn=${encodeURIComponent('Bill ' + inv.id)}`;
    res.json({ configured: true, vpa, payee: name, amount: due, link, invoice: inv.id });
  });

  app.post('/api/invoices/:id/upi-paid', auth(['reception', 'pharmacy', 'admin']), (req, res) => {
    init();
    const b = req.body || {};
    const inv = db.prepare('SELECT * FROM invoices WHERE id=?').get(Number(req.params.id));
    if (!inv) return res.status(404).json({ error: 'Bill nahi mila' });
    if (!b.utr) return res.status(400).json({ error: 'UPI reference (UTR) likhein' });
    const amount = Number(b.amount || (Number(inv.total || 0) - Number(inv.paid || 0)));
    if (!(amount > 0)) return res.status(400).json({ error: 'Amount sahi nahi' });
    const payments = parse(inv.payments, []) || [];
    payments.push({ amount, mode: 'upi', ref: String(b.utr), at: nowIso(), by: req.user.id });
    const paid = Number(inv.paid || 0) + amount;
    const status = paid >= Number(inv.total || 0) - 0.01 ? 'paid' : 'partial';
    db.prepare('UPDATE invoices SET paid=?, payments=?, status=?, upi_ref=? WHERE id=?')
      .run(paid, J(payments), status, String(b.utr), inv.id);
    audit(req.user.id, 'upi-paid', 'invoice', inv.id, `Rs ${amount} UTR ${b.utr}`);
    res.json({ ok: true, paid, status, due: Math.max(0, Number(inv.total || 0) - paid) });
  });

  app.post('/api/payments/settings', auth(['admin']), (req, res) => {
    const b = req.body || {};
    const cur = settings('payments', {});
    const next = { ...cur, vpa: b.vpa !== undefined ? String(b.vpa).trim() : cur.vpa, payee: b.payee !== undefined ? String(b.payee).trim() : cur.payee };
    db.prepare("INSERT OR REPLACE INTO settings(key,value) VALUES('payments',?)").run(J(next));
    audit(req.user.id, 'payments-settings', 'clinic', null, next.vpa || '');
    res.json({ ok: true, ...next });
  });
};
