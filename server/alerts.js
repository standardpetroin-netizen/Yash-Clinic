// ---------------------------------------------------------------- clinical alarm engine
// Two things wake people up in this clinic:
//   1. a machine reading that has crossed a danger line (BP 168/104, SpO2 89, pulse 41)
//   2. a biometric punch that does not make sense (check-out without check-in, a second
//      punch minutes later, a shift that ended in ten minutes, yesterday never closed)
//
// Both land in the same `alerts` table, both raise in-app notifications, and both carry
// sound=1 so the app can ring instead of hoping somebody is looking at the screen.

module.exports = ({ app, db, auth, audit, notify, J, parse, nowIso, jwt, SECRET }) => {
  // A file has to open in the phone's browser or downloader, which cannot send our
  // Authorization header, so these two file routes also accept ?token=<jwt>.
  const tokenOk = (req) => {
    if (req.user) return req.user;
    const t = req.query && req.query.token;
    if (!t || !jwt) return null;
    try { req.user = jwt.verify(String(t), SECRET); return req.user; } catch { return null; }
  };
  db.exec(`CREATE TABLE IF NOT EXISTS alerts (
    id INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT, severity TEXT DEFAULT 'critical',
    title TEXT, body TEXT, patient_id INTEGER, device_id INTEGER, user_id INTEGER,
    source TEXT, reading TEXT, sound INTEGER DEFAULT 1, ack_by INTEGER, ack_at TEXT,
    created_at TEXT DEFAULT CURRENT_TIMESTAMP
  )`);
  db.exec('CREATE INDEX IF NOT EXISTS idx_alerts_open ON alerts(ack_at, id)');
  db.exec(`CREATE TABLE IF NOT EXISTS prescription_files (
    id INTEGER PRIMARY KEY AUTOINCREMENT, patient_id INTEGER, visit_id INTEGER, doctor_id INTEGER,
    title TEXT, note TEXT, mime TEXT, bytes INTEGER, file TEXT, uploaded_by INTEGER,
    created_at TEXT DEFAULT CURRENT_TIMESTAMP
  )`);
  db.exec('CREATE INDEX IF NOT EXISTS idx_rxfiles ON prescription_files(patient_id, id)');

  const R = (label, value, unit, rule, severity) => ({ label, value, unit, rule, severity });

  /** Clinical danger lines. Anything returned here is worth a human being's attention. */
  function evaluate(payload) {
    const p = payload && typeof payload === 'object' ? payload : {};
    const out = [];
    const num = (v) => (typeof v === 'number' && isFinite(v) ? v : null);
    const sys = num(p.bp_sys) ?? num(p.systolic);
    const dia = num(p.bp_dia) ?? num(p.diastolic);
    const pulse = num(p.pulse) ?? num(p.heart_rate);
    const spo2 = num(p.spo2);
    const temp = num(p.temp);
    const rr = num(p.resp_rate);
    const glucose = num(p.glucose);
    const hb = num(p.haemoglobin) ?? num(p.hb);
    const wbc = num(p.wbc);
    const plt = num(p.platelets);

    if (sys !== null) {
      if (sys >= 180) out.push(R('Systolic BP', sys, 'mmHg', 'hypertensive crisis', 'critical'));
      else if (sys >= 140) out.push(R('Systolic BP', sys, 'mmHg', 'high', 'warn'));
      else if (sys <= 80) out.push(R('Systolic BP', sys, 'mmHg', 'shock range', 'critical'));
      else if (sys <= 90) out.push(R('Systolic BP', sys, 'mmHg', 'low', 'warn'));
    }
    if (dia !== null) {
      if (dia >= 110) out.push(R('Diastolic BP', dia, 'mmHg', 'hypertensive crisis', 'critical'));
      else if (dia >= 90) out.push(R('Diastolic BP', dia, 'mmHg', 'high', 'warn'));
      else if (dia <= 50) out.push(R('Diastolic BP', dia, 'mmHg', 'low', 'warn'));
    }
    if (pulse !== null) {
      if (pulse >= 130 || pulse <= 45) out.push(R('Pulse', pulse, 'bpm', pulse >= 130 ? 'tachycardia' : 'bradycardia', 'critical'));
      else if (pulse >= 110 || pulse <= 55) out.push(R('Pulse', pulse, 'bpm', pulse >= 110 ? 'fast' : 'slow', 'warn'));
    }
    if (spo2 !== null) {
      if (spo2 <= 89) out.push(R('SpO2', spo2, '%', 'hypoxia', 'critical'));
      else if (spo2 <= 93) out.push(R('SpO2', spo2, '%', 'low oxygen', 'warn'));
    }
    if (temp !== null) {
      if (temp >= 39.5) out.push(R('Temperature', temp, '°C', 'high fever', 'critical'));
      else if (temp >= 38) out.push(R('Temperature', temp, '°C', 'fever', 'warn'));
      else if (temp <= 35) out.push(R('Temperature', temp, '°C', 'hypothermia', 'warn'));
    }
    if (rr !== null && (rr >= 30 || rr <= 9)) out.push(R('Respiratory rate', rr, '/min', rr >= 30 ? 'tachypnoea' : 'bradypnoea', 'critical'));
    if (glucose !== null && (glucose >= 300 || glucose <= 70)) out.push(R('Glucose', glucose, 'mg/dL', glucose >= 300 ? 'very high' : 'hypoglycaemia', 'critical'));
    if (hb !== null && hb <= 7.5) out.push(R('Haemoglobin', hb, 'g/dL', 'severe anaemia', 'critical'));
    if (wbc !== null && (wbc >= 18000 || wbc <= 3000)) out.push(R('WBC', wbc, '/µL', wbc >= 18000 ? 'infection' : 'low count', 'critical'));
    if (plt !== null && plt <= 90000) out.push(R('Platelets', plt, '/µL', 'low platelets', 'critical'));
    return out;
  }

  function adminsAndClinicians() {
    return db.prepare("SELECT id, role FROM users WHERE active=1 AND role IN ('admin','doctor','nurse')").all();
  }

  function raise(o) {
    const r = db.prepare(`INSERT INTO alerts(kind,severity,title,body,patient_id,device_id,user_id,source,reading,sound)
      VALUES(?,?,?,?,?,?,?,?,?,?)`).run(o.kind || 'reading', o.severity || 'critical', o.title, o.body || null,
      o.patient_id || null, o.device_id || null, o.user_id || null, o.source || null, J(o.reading || {}), o.sound === 0 ? 0 : 1);
    const who = o.notify_user_ids && o.notify_user_ids.length
      ? o.notify_user_ids.map((id) => ({ id }))
      : adminsAndClinicians();
    const seen = new Set();
    who.forEach((u) => {
      if (seen.has(u.id)) return;
      seen.add(u.id);
      db.prepare("INSERT INTO notifications(channel,to_phone,patient_id,message,status) VALUES('inapp',NULL,?,?,'sent')")
        .run(o.patient_id || null, `${o.title}${o.body ? ' · ' + o.body : ''}`);
    });
    audit && audit(null, 'alert', o.kind || 'reading', r.lastInsertRowid, J({ title: o.title, severity: o.severity }));
    // Beyond the in-app strip: a real message and a push, so a danger reading is
    // never only visible to whoever happens to be looking at the screen.
    try {
      const MSGM = require('./modules/messaging');
      const PUSH = require('./modules/push');
      const ids = who.map((u) => u.id);
      const staff = db.prepare(`SELECT id, name, phone FROM users WHERE id IN (${ids.map(() => '?').join(',')}) AND phone IS NOT NULL`).all(...ids);
      staff.forEach((u) => MSGM.queue({
        phone: u.phone, channel: 'push', template: 'danger_alert',
        body: `Yash Clinic ALERT: ${o.title}${o.body ? ' - ' + o.body : ''}`,
        user_id: u.id,
      }));
      PUSH.notifyUsers(ids, {
        title: 'Yash Clinic · ' + (o.title || 'Alert'),
        body: o.body || o.title,
        critical: (o.severity || 'critical') === 'critical',
        data: { alert_id: r.lastInsertRowid, kind: o.kind || 'reading', severity: o.severity || 'critical', sound: '1' },
      }).catch(() => {});
    } catch (e) { console.error('[alert fanout]', (e && e.message) || e); }
    return { id: r.lastInsertRowid, ...o, notified: seen.size };
  }

  /** Called for every machine reading, real or test, straight after the row is stored. */
  function evaluateReading({ device, payload, patientId, eventId, source }) {
    const hits = evaluate(payload);
    if (!hits.length) return { alerts: [] };
    const worst = hits.some((h) => h.severity === 'critical') ? 'critical' : 'warn';
    const who = patientId ? (db.prepare('SELECT name, uhid FROM patients WHERE id=?').get(patientId) || {}) : {};
    const line = hits.map((h) => `${h.label} ${h.value}${h.unit || ''} (${h.rule})`).join(' · ');
    const title = `${device && device.name ? device.name : 'Machine'} · ${worst === 'critical' ? 'DANGER' : 'outside range'}`;
    const body = `${line}${who.name ? ' · ' + who.name + (who.uhid ? ' ' + who.uhid : '') : ''}`;
    const a = raise({
      kind: 'reading', severity: worst, title, body, patient_id: patientId || null,
      device_id: device ? device.id : null, source: source || 'device',
      reading: { event_id: eventId, values: payload, hits },
    });
    return { alerts: hits, alert_id: a.id, severity: worst, line };
  }

  /** Biometric / app punch sanity. Every anomaly rings, for the person and for the admin. */
  function evaluatePunch({ user, action, row, workedMin, date, source }) {
    const issues = [];
    if (action === 'check_out' && workedMin !== null && workedMin !== undefined && workedMin < 30) {
      issues.push({ code: 'short_shift', text: `check-out after only ${workedMin} min` });
    }
    if (action === 'check_in') {
      const prev = db.prepare('SELECT * FROM attendance WHERE user_id=? AND date<? ORDER BY date DESC LIMIT 1').get(user.id, date);
      if (prev && !prev.check_out) issues.push({ code: 'missing_checkout', text: `no check-out on ${prev.date}` });
      if (row && row.check_in) {
        const [h1, m1] = String(row.check_in).split(':').map(Number);
        const now = new Date(); const mins = now.getHours() * 60 + now.getMinutes() - (h1 * 60 + m1);
        if (mins >= 0 && mins < 5) issues.push({ code: 'double_punch', text: `second punch ${mins} min after check-in` });
      }
    }
    if (action === 'check_out_again') issues.push({ code: 'double_checkout', text: 'check-out twice in one day' });
    if (!issues.length) return { issues: [] };
    const admins = db.prepare("SELECT id FROM users WHERE active=1 AND role='admin'").all().map((x) => x.id);
    const a = raise({
      kind: 'attendance', severity: 'warn',
      title: `Punch needs a look · ${user.name}`,
      body: issues.map((i) => i.text).join(' · '),
      user_id: user.id, source: source || 'biometric',
      reading: { action, date, worked_min: workedMin ?? null, issues },
      notify_user_ids: [user.id, ...admins],
    });
    return { issues, alert_id: a.id };
  }

  // ---------------------------------------------------------------- routes
  app.get('/api/alerts', auth(), (req, res) => {
    const limit = Math.min(Number(req.query.limit) || 50, 200);
    const open = req.query.open === '1';
    const rows = db.prepare(`SELECT a.*, p.name patient_name, p.uhid, d.name device_name, u.name staff_name
      FROM alerts a LEFT JOIN patients p ON p.id=a.patient_id LEFT JOIN devices d ON d.id=a.device_id
      LEFT JOIN users u ON u.id=a.user_id ${open ? 'WHERE a.ack_at IS NULL' : ''} ORDER BY a.id DESC LIMIT ${limit}`).all();
    res.json(rows.map((r) => ({ ...r, reading: parse(r.reading, {}) })));
  });

  /** What the app's alarm watcher polls: unacknowledged, newest first. */
  app.get('/api/alerts/live', auth(), (req, res) => {
    const rows = db.prepare(`SELECT a.id,a.kind,a.severity,a.title,a.body,a.sound,a.created_at,a.patient_id,a.device_id,a.user_id,
      p.name patient_name, d.name device_name FROM alerts a LEFT JOIN patients p ON p.id=a.patient_id
      LEFT JOIN devices d ON d.id=a.device_id WHERE a.ack_at IS NULL ORDER BY a.id DESC LIMIT 20`).all();
    // A patient only ever sees an alarm about their own reading: another patient's
    // danger value is not theirs to read, and a punch is never their business.
    let mine;
    if (req.user.role === 'patient') {
      const own = (req.user.patient_id && db.prepare('SELECT id FROM patients WHERE id=?').get(req.user.patient_id))
        || db.prepare('SELECT id FROM patients WHERE user_id=? ORDER BY id LIMIT 1').get(req.user.id);
      mine = own ? rows.filter((r) => r.kind === 'reading' && Number(r.patient_id) === Number(own.id)) : [];
    } else if (req.user.role === 'admin' || req.user.role === 'reception') {
      mine = rows;
    } else {
      mine = rows.filter((r) => r.kind !== 'attendance' || r.user_id === req.user.id);
    }
    res.json({ count: mine.length, critical: mine.filter((r) => r.severity === 'critical').length, alerts: mine });
  });

  app.post('/api/alerts/:id/ack', auth(), (req, res) => {
    db.prepare('UPDATE alerts SET ack_by=?, ack_at=? WHERE id=? AND ack_at IS NULL').run(req.user.id, nowIso(), req.params.id);
    audit(req.user.id, 'ack_alert', 'alert', Number(req.params.id), null);
    res.json({ ok: true });
  });
  app.post('/api/alerts/ack-all', auth(), (req, res) => {
    const r = db.prepare('UPDATE alerts SET ack_by=?, ack_at=? WHERE ack_at IS NULL').run(req.user.id, nowIso());
    res.json({ ok: true, acked: r.changes });
  });

  // ---------------------------------------------------------------- prescription upload
  // A photographed prescription from another hospital, a specialist's letter, a scanned
  // OPD card: it belongs in the case study, for the doctor reading it and the patient
  // carrying it home.
  const MAX = 6 * 1024 * 1024;
  app.post('/api/patients/:id/prescriptions/upload', auth(['doctor', 'nurse', 'reception', 'admin']), (req, res) => {
    const pid = Number(req.params.id);
    if (!db.prepare('SELECT id FROM patients WHERE id=?').get(pid)) return res.status(404).json({ error: 'Patient nahi mila' });
    const b = req.body || {};
    const file = String(b.file || '');
    if (file.length < 60) return res.status(400).json({ error: 'File khaali hai' });
    if (file.length > MAX * 1.4) return res.status(413).json({ error: 'File 6 MB se badi hai' });
    const mime = String(b.mime || (file.startsWith('data:application/pdf') ? 'application/pdf' : 'image/jpeg'));
    const bytes = Math.round(String(file).replace(/^data:[^,]+,/, '').length * 0.75);
    const r = db.prepare(`INSERT INTO prescription_files(patient_id,visit_id,doctor_id,title,note,mime,bytes,file,uploaded_by)
      VALUES(?,?,?,?,?,?,?,?,?)`).run(pid, b.visit_id || null, req.user.role === 'doctor' ? req.user.id : null,
      b.title || 'Prescription', b.note || null, mime, bytes,
      (() => { const enc = require('./modules/security').encryptDataUri(file); try { return require('./modules/reliability').putEncryptedString(enc).uri; } catch (_) { return enc; } })(), req.user.id);
    db.prepare('INSERT INTO documents(patient_id,visit_id,kind,title,content,source) VALUES(?,?,?,?,?,?)')
      .run(pid, b.visit_id || null, 'prescription-file', b.title || 'Prescription',
        J({ prescription_file_id: r.lastInsertRowid, note: b.note || null, mime }), 'upload');
    audit(req.user.id, 'upload_prescription', 'prescription_file', r.lastInsertRowid, J({ patient: pid, mime }));
    res.json({ id: r.lastInsertRowid, ok: true, bytes, mime });
  });

  // The patient's own file, resolved from their token: the portal does not know row ids.
  app.get('/api/my/prescriptions', auth(['patient']), (req, res) => {
    const p = (req.user.patient_id && db.prepare('SELECT id FROM patients WHERE id=?').get(req.user.patient_id))
      || db.prepare('SELECT id FROM patients WHERE user_id=? ORDER BY id LIMIT 1').get(req.user.id);
    if (!p) return res.json([]);
    res.json(db.prepare(`SELECT f.id,f.title,f.note,f.mime,f.bytes,f.created_at,u.name uploaded_by_name,d.name doctor_name
      FROM prescription_files f LEFT JOIN users u ON u.id=f.uploaded_by LEFT JOIN users d ON d.id=f.doctor_id
      WHERE f.patient_id=? ORDER BY f.id DESC`).all(p.id));
  });

  app.get('/api/patients/:id/prescriptions', (req, res, next) => (req.headers.authorization ? auth()(req, res, next) : (tokenOk(req) ? next() : res.status(401).json({ error: 'Login chahiye' }))), (req, res) => {
    const pid = Number(req.params.id);
    if (req.user.role === 'patient' && Number(req.user.patient_id || req.user.id) !== pid) return res.status(403).json({ error: 'Sirf apni prescription' });
    res.json(db.prepare(`SELECT f.id,f.title,f.note,f.mime,f.bytes,f.created_at,u.name uploaded_by_name,d.name doctor_name
      FROM prescription_files f LEFT JOIN users u ON u.id=f.uploaded_by LEFT JOIN users d ON d.id=f.doctor_id
      WHERE f.patient_id=? ORDER BY f.id DESC`).all(pid));
  });

  app.get('/api/prescriptions/:id/file', (req, res, next) => (req.headers.authorization ? auth()(req, res, next) : (tokenOk(req) ? next() : res.status(401).json({ error: 'Login chahiye' }))), (req, res) => {
    const f = db.prepare('SELECT * FROM prescription_files WHERE id=?').get(req.params.id);
    if (!f) return res.status(404).end();
    if (req.user.role === 'patient' && Number(req.user.patient_id || req.user.id) !== Number(f.patient_id)) return res.status(403).end();
    let buf;
    let payload = f.file;
    if (String(payload).startsWith('file:')) {
      const stored = require('./modules/reliability').getEncryptedString(payload);
      payload = stored || '';
    }
    try { buf = require('./modules/security').decryptToBuffer(payload); }
    catch { buf = Buffer.from(String(payload).replace(/^data:[^,]+,/, ''), 'base64'); }
    res.set('Cache-Control', 'private, max-age=600');
    res.type(f.mime || 'application/octet-stream').send(buf);
  });

  app.delete('/api/prescriptions/:id', auth(['doctor', 'admin']), (req, res) => {
    db.prepare('DELETE FROM prescription_files WHERE id=?').run(req.params.id);
    res.json({ ok: true });
  });

  return { evaluate, evaluateReading, evaluatePunch, raise };
};
