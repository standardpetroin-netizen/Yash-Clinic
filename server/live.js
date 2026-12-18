/**
 * Live device fabric + patient capture + code/ABHA patient sign-in.
 *
 * Everything here is about one promise: the machines on the floor are not
 * decoration. A reading that a machine produced is visible on the doctor's and
 * nurse's phone within seconds, can be frozen into the patient's case study as
 * an image, and the patient can sign in with a code the reception actually
 * issued (first 6 digits of the mobile + last 4 of Aadhaar) or with ABHA.
 */
module.exports = function mountLive({ app, db, auth, audit, notify, today, J, parse, bcrypt, jwt, SECRET, nowIso }) {
  // ---------------------------------------------------------------- schema
  const cols = (t) => db.prepare(`PRAGMA table_info(${t})`).all().map((c) => c.name);
  const addCol = (t, name, type) => { if (!cols(t).includes(name)) db.exec(`ALTER TABLE ${t} ADD COLUMN ${name} ${type}`); };
  addCol('patients', 'aadhaar_last4', 'TEXT');
  addCol('patients', 'login_code', 'TEXT');
  addCol('users', 'login_code', 'TEXT');
  addCol('users', 'code_issued_at', 'TEXT');
  db.exec(`CREATE TABLE IF NOT EXISTS patient_captures (
    id INTEGER PRIMARY KEY AUTOINCREMENT, patient_id INTEGER, visit_id INTEGER, device_id INTEGER,
    title TEXT, note TEXT, reading TEXT, image TEXT, captured_by INTEGER, created_at TEXT DEFAULT CURRENT_TIMESTAMP
  )`);
  db.exec('CREATE INDEX IF NOT EXISTS idx_cap_patient ON patient_captures(patient_id)');
  db.exec('CREATE INDEX IF NOT EXISTS idx_events_device ON device_events(device_id, id)');

  const CAT_LABEL = { vitals: 'Vitals monitor', ecg: 'ECG', lab: 'Lab analyzer', dicom: 'Imaging', biometric: 'Biometric', other: 'Device' };

  /** A short, human line for a device event: "BP 128/84 · SpO2 98%". */
  function summarise(kind, p) {
    if (!p || typeof p !== 'object') return null;
    const bits = [];
    if (p.bp_sys && p.bp_dia) bits.push(`BP ${p.bp_sys}/${p.bp_dia}`);
    else if (p.systolic && p.diastolic) bits.push(`BP ${p.systolic}/${p.diastolic}`);
    if (p.pulse) bits.push(`Pulse ${p.pulse}`);
    if (p.spo2) bits.push(`SpO2 ${p.spo2}%`);
    if (p.temp) bits.push(`Temp ${p.temp}°`);
    if (p.glucose) bits.push(`Glucose ${p.glucose}`);
    if (p.resp_rate) bits.push(`RR ${p.resp_rate}`);
    if (p.heart_rate) bits.push(`HR ${p.heart_rate}`);
    if (p.bpm) bits.push(`${p.bpm} bpm`);
    if (p.weight) bits.push(`${p.weight} kg`);
    if (p.height) bits.push(`${p.height} cm`);
    if (!bits.length && kind === 'lab') {
      const keys = Object.keys(p).filter((k) => typeof p[k] === 'number').slice(0, 3);
      keys.forEach((k) => bits.push(`${k} ${p[k]}`));
    }
    if (!bits.length) {
      const first = Object.entries(p).find(([, v]) => ['string', 'number'].includes(typeof v));
      if (first) bits.push(`${first[0]} ${first[1]}`);
    }
    return bits.length ? bits.join(' · ') : null;
  }

  function ageMinutes(ts) {
    if (!ts) return null;
    const t = Date.parse(String(ts).includes('T') ? ts : String(ts).replace(' ', 'T') + 'Z');
    if (Number.isNaN(t)) return null;
    return Math.max(0, Math.round((Date.now() - t) / 60000));
  }

  /** Latest reading for one device, plus a small trend of the last readings. */
  function deviceSnapshot(d) {
    const evs = db.prepare("SELECT * FROM device_events WHERE device_id=? ORDER BY id DESC LIMIT 12").all(d.id)
      .map((e) => ({ ...e, payload: parse(e.payload, {}) }));
    const latest = evs[0] || null;
    const patient = latest && latest.patient_id ? db.prepare('SELECT id,name,uhid FROM patients WHERE id=?').get(latest.patient_id) : null;
    const trend = evs.slice(0, 10).reverse().map((e) => {
      const p = e.payload || {};
      const v = Number(p.pulse ?? p.heart_rate ?? p.bpm ?? p.spo2 ?? p.temp ?? p.glucose ?? 0);
      return Number.isFinite(v) ? v : 0;
    }).filter((v) => v > 0);
    const mins = ageMinutes(latest?.created_at);
    const live = mins != null && mins <= 5;
    return {
      id: d.id, name: d.name, category: d.category, model: d.model, protocol: d.protocol,
      location: d.location, status: d.status, last_seen: d.last_seen, token: d.token,
      kind: CAT_LABEL[d.category] || d.category,
      latest: latest ? { id: latest.id, kind: latest.kind, at: latest.created_at, age_minutes: ageMinutes(latest.created_at), summary: summarise(latest.kind, latest.payload), payload: latest.payload, patient } : null,
      age_minutes: mins, live, trend,
      readings_today: db.prepare("SELECT COUNT(*) c FROM device_events WHERE device_id=? AND date(created_at)=date('now')").get(d.id).c,
    };
  }

  // ---------------------------------------------------------------- live feed
  // Polled by the devices console and by the doctor/nurse live panel every 2s.
  app.get('/api/live/feed', auth(), (req, res) => {
    const all = db.prepare('SELECT * FROM devices ORDER BY category, name').all();
    const snap = all.map(deviceSnapshot);
    const online = snap.filter((s) => s.live).length;
    const withPatient = snap.filter((s) => s.latest?.patient).length;
    res.json({
      at: nowIso(),
      counts: {
        devices: snap.length, live: online, idle: snap.length - online,
        reading_now: withPatient,
        events_today: db.prepare("SELECT COUNT(*) c FROM device_events WHERE date(created_at)=date('now')").get().c,
      },
      devices: snap,
    });
  });

  /** One patient's live reading stream: what the nurse/doctor actually needs at the bedside. */
  app.get('/api/live/patient/:id', auth(), (req, res) => {
    // a patient may only open their own streams; staff can open anyone's
    let pid = Number(req.params.id) || 0;
    if (req.user.role === 'patient') {
      const own = db.prepare('SELECT id FROM patients WHERE user_id=? ORDER BY id LIMIT 1').get(req.user.id);
      if (!own) return res.status(403).json({ error: 'Is account se koi patient record juda nahi hai' });
      pid = own.id;
    }
    const since = new Date(Date.now() - 30 * 60000).toISOString().replace('T', ' ').replace(/\..*/, '');
    const rows = db.prepare(`SELECT e.*, d.name dname, d.category, d.location FROM device_events e
      JOIN devices d ON d.id=e.device_id
      WHERE e.created_at>=? AND (e.patient_id=? OR e.patient_id IS NULL) ORDER BY e.id DESC LIMIT 40`).all(since, pid);
    const latest = {};
    rows.forEach((e) => { const s = e.category || 'other'; if (!latest[s]) latest[s] = { ...e, payload: parse(e.payload, {}), summary: summarise(e.kind, parse(e.payload, {})) }; });
    res.json({
      patient_id: pid, at: nowIso(),
      streams: Object.entries(latest).map(([category, e]) => ({
        category, device: e.dname, location: e.location, kind: e.kind,
        summary: e.summary, payload: e.payload, at: e.created_at, age_minutes: ageMinutes(e.created_at),
      })),
      captures: db.prepare('SELECT id,title,note,created_at,device_id FROM patient_captures WHERE patient_id=? ORDER BY id DESC LIMIT 10').all(pid),
    });
  });

  // ---------------------------------------------------------------- capture to case study
  // The app freezes the on-screen reading (RepaintBoundary) and posts the PNG here.
  app.post('/api/patients/:id/capture', auth(['doctor', 'nurse', 'reception', 'lab']), (req, res) => {
    const b = req.body || {};
    const pid = Number(req.params.id);
    if (!db.prepare('SELECT id FROM patients WHERE id=?').get(pid)) return res.status(404).json({ error: 'Patient nahi mila' });
    if (!b.image || String(b.image).length < 60) return res.status(400).json({ error: 'Screenshot khaali hai' });
    const r = db.prepare('INSERT INTO patient_captures(patient_id,visit_id,device_id,title,note,reading,image,captured_by) VALUES(?,?,?,?,?,?,?,?)')
      .run(pid, b.visit_id || null, b.device_id || null, b.title || 'Device reading', b.note || null, J(b.reading || {}), b.image, req.user.id);
    // keep it in the document trail too, so every existing case-study view shows it
    db.prepare('INSERT INTO documents(patient_id,visit_id,kind,title,content,source) VALUES(?,?,?,?,?,?)')
      .run(pid, b.visit_id || null, 'capture', b.title || 'Device reading', J({ capture_id: r.lastInsertRowid, note: b.note || null, reading: b.reading || {} }), 'device');
    audit(req.user.id, 'capture', 'patient_capture', r.lastInsertRowid, J({ patient: pid, device: b.device_id || null }));
    res.json({ id: r.lastInsertRowid, ok: true });
  });

  app.get('/api/patients/:id/captures', auth(), (req, res) => {
    res.json(db.prepare(`SELECT c.id,c.title,c.note,c.reading,c.created_at,c.device_id,d.name device
      FROM patient_captures c LEFT JOIN devices d ON d.id=c.device_id WHERE c.patient_id=? ORDER BY c.id DESC LIMIT 60`).all(req.params.id)
      .map((c) => ({ ...c, reading: parse(c.reading, {}) })));
  });
  app.get('/api/captures/:id/image', auth(), (req, res) => {
    const c = db.prepare('SELECT image FROM patient_captures WHERE id=?').get(req.params.id);
    if (!c) return res.status(404).end();
    const b64 = String(c.image).replace(/^data:image\/\w+;base64,/, '');
    res.type('image/png').send(Buffer.from(b64, 'base64'));
  });

  // ---------------------------------------------------------------- install-day self test
  // Admin taps "Send a test reading": the payload goes through the SAME path a real
  // machine uses, so the console proves the pipe instead of just showing a green dot.
  // A demo reading is shaped exactly like a real one, so the screen that shows it
  // is the same screen that will show the hardware. Numbers breathe a little and
  // the ECG carries a real sample array, so the trace and the trend are drawn from
  // data, never from a picture.
  const around = (v, spread, dp = 0) => {
    const x = v + (Math.random() * 2 - 1) * spread;
    return dp ? Math.round(x * 10 ** dp) / 10 ** dp : Math.round(x);
  };
  const ecgWave = (bpm) => {
    const n = 480;
    const beat = (60 / Math.max(45, bpm)) * 5.2; // samples per beat at 250 Hz
    const out = [];
    for (let i = 0; i < n; i++) {
      const t = (i % beat) / beat;
      let v = Math.sin(t * Math.PI * 2 * 3) * 0.02;
      if (t > 0.12 && t < 0.2) v += 0.12 * Math.sin(((t - 0.12) / 0.08) * Math.PI);
      if (t > 0.24 && t < 0.28) v -= 0.16 * Math.sin(((t - 0.24) / 0.04) * Math.PI);
      if (t > 0.28 && t < 0.33) v += 1.0 * Math.sin(((t - 0.28) / 0.05) * Math.PI);
      if (t > 0.33 && t < 0.38) v -= 0.28 * Math.sin(((t - 0.33) / 0.05) * Math.PI);
      if (t > 0.52 && t < 0.68) v += 0.2 * Math.sin(((t - 0.52) / 0.16) * Math.PI);
      out.push(Math.round(v * 1000) / 1000 + (Math.random() - 0.5) * 0.012);
    }
    return out;
  };
  const SAMPLE = {
    vitals: () => ({ bp_sys: around(124, 6), bp_dia: around(82, 4), pulse: around(78, 7), spo2: around(97, 1), temp: around(36.8, 0.4, 1), resp_rate: around(16, 2) }),
    ecg: () => {
      const bpm = around(76, 7);
      return { bpm, rhythm: 'sinus', leads: 12, waveform: ecgWave(bpm) };
    },
    lab: () => ({ haemoglobin: around(13.4, 0.6, 1), wbc: around(7200, 500), platelets: around(240000, 20000) }),
    imaging: () => ({ study: 'Chest PA', modality: 'CR' }),
    biometric: () => ({ punches: 1 }),
  };
  app.post('/api/devices/:id/test-reading', auth(['admin', 'nurse', 'doctor', 'lab']), (req, res) => {
    const d = db.prepare('SELECT * FROM devices WHERE id=?').get(req.params.id);
    if (!d) return res.status(404).json({ error: 'Device nahi mila' });
    const sample = SAMPLE[d.category];
    const payload = sample ? sample() : { value: Math.round(60 + Math.random() * 30) };
    const p = req.body && req.body.patient_id ? db.prepare('SELECT id FROM patients WHERE id=?').get(req.body.patient_id) : null;
    const r = db.prepare('INSERT INTO device_events(device_id,kind,payload,patient_id,linked_to) VALUES(?,?,?,?,?)')
      .run(d.id, d.category === 'lab' ? 'lab' : d.category === 'ecg' ? 'ecg' : 'vitals', J(payload), p ? p.id : null, 'test');
    db.prepare("UPDATE devices SET status='online', last_seen=?, last_payload=? WHERE id=?").run(nowIso(), J(payload), d.id);
    audit(req.user.id, 'test_reading', 'device', d.id, J(payload));
    let alarm = { alerts: [] };
    try { alarm = global.__alarms ? global.__alarms.evaluateReading({ device: d, payload, patientId: p ? p.id : null, eventId: r.lastInsertRowid, source: 'test' }) : alarm; } catch (e) { console.error('alarm', e.message); }
    res.json({ ok: true, event_id: r.lastInsertRowid, payload, summary: summarise('vitals', payload), alarm, device: deviceSnapshot(db.prepare('SELECT * FROM devices WHERE id=?').get(d.id)) });
  });

  // ------------------------------------------------- staff access codes (admin issues)
  // One login format for the whole clinic: admin issues a code to every doctor, nurse,
  // receptionist, pharmacist, lab tech; reception issues a code to every patient.
  const CODE_CHARS = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  const newCode = (role) => {
    const prefix = { admin: 'ADM', doctor: 'DOC', nurse: 'NUR', reception: 'REC', pharmacy: 'PHR', lab: 'LAB' }[role] || 'STF';
    let body = '';
    for (let i = 0; i < 5; i++) body += CODE_CHARS[Math.floor(Math.random() * CODE_CHARS.length)];
    return `${prefix}-${body}`;
  };
  const ensureStaffCodes = () => {
    const staff = db.prepare("SELECT id, role FROM users WHERE role<>'patient' AND active=1 AND (login_code IS NULL OR login_code='')").all();
    for (const u of staff) {
      let code = newCode(u.role);
      let guard = 0;
      while (db.prepare('SELECT id FROM users WHERE login_code=?').get(code) && guard++ < 20) code = newCode(u.role);
      db.prepare('UPDATE users SET login_code=? WHERE id=?').run(code, u.id);
    }
    return staff.length;
  };
  try { ensureStaffCodes(); } catch (e) { console.warn('[codes]', e.message); }

  // admin view: who holds which code
  app.get('/api/staff/codes', auth(['admin']), (req, res) => {
    ensureStaffCodes();
    res.json(db.prepare("SELECT id,name,role,specialty,phone,active,login_code,code_issued_at FROM users WHERE role<>'patient' ORDER BY role, name").all());
  });
  app.post('/api/staff/:id/code', auth(['admin']), (req, res) => {
    const u = db.prepare("SELECT * FROM users WHERE id=? AND role<>'patient'").get(req.params.id);
    if (!u) return res.status(404).json({ error: 'Staff member nahi mila' });
    let code = newCode(u.role);
    let guard = 0;
    while (db.prepare('SELECT id FROM users WHERE login_code=?').get(code) && guard++ < 20) code = newCode(u.role);
    db.prepare("UPDATE users SET login_code=?, code_issued_at=datetime('now','localtime') WHERE id=?").run(code, u.id);
    audit(req.user.id, 'issue_code', 'user', u.id, `${u.name} (${u.role})`);
    res.json({ id: u.id, name: u.name, role: u.role, code });
  });
  app.delete('/api/staff/:id/code', auth(['admin']), (req, res) => {
    const u = db.prepare('SELECT * FROM users WHERE id=?').get(req.params.id);
    if (!u) return res.status(404).json({ error: 'Staff member nahi mila' });
    db.prepare('UPDATE users SET login_code=NULL WHERE id=?').run(u.id);
    audit(req.user.id, 'revoke_code', 'user', u.id, u.name);
    res.json({ ok: true });
  });

  // the single sign-in: staff code first, then the patient's reception code
  app.post('/api/auth/code', (req, res) => {
    const raw = String((req.body || {}).code || '').replace(/[^0-9A-Za-z]/g, '').toUpperCase();
    if (raw.length < 6) return res.status(400).json({ error: 'Code daalein (staff code ya patient ka 10-digit code)' });
    const staff = db.prepare("SELECT * FROM users WHERE upper(replace(login_code,'-',''))=? AND role<>'patient' AND active=1").get(raw)
      || db.prepare("SELECT * FROM users WHERE upper(login_code)=? AND role<>'patient' AND active=1").get(String((req.body || {}).code || '').toUpperCase().trim());
    if (staff) {
      // tv must ride in the token, otherwise "log out everywhere" locks every
      // staff code out until the next restart.
      const token = jwt.sign({ id: staff.id, role: staff.role, name: staff.name, tv: Number(staff.token_version || 0) }, SECRET, { expiresIn: '12h' });
      audit(staff.id, 'login', 'user', staff.id, 'code');
      if (staff.role === 'admin') { try { require('./modules/setup').markAdminOpened(); } catch (_) {} }
      return res.json({ kind: 'staff', token, user: { id: staff.id, name: staff.name, role: staff.role, phone: staff.phone, specialty: staff.specialty, fee: staff.fee, reg_no: staff.reg_no } });
    }
    if (raw.length === 10) {
      const p = db.prepare("SELECT * FROM patients WHERE upper(replace(login_code,'-',''))=? ORDER BY id DESC LIMIT 1").get(raw)
        || db.prepare("SELECT * FROM patients WHERE substr(replace(phone,' ',''),1,6)=? AND aadhaar_last4=? ORDER BY id DESC LIMIT 1").get(raw.slice(0, 6), raw.slice(6));
      if (p) {
        const out = issuePatientToken(p, p.phone);
        audit(out.user.id, 'login', 'patient_code', p.id, null);
        return res.json({ kind: 'patient', ...out, patient: { id: p.id, name: p.name, uhid: p.uhid } });
      }
    }
    return res.status(401).json({ error: 'Ye code kaam nahi kar raha. Admin ya reception se naya code lein.' });
  });

  // patient's own transparency view: the machines watching them, and their captures
  app.get('/api/my/live', auth(['patient']), (req, res) => {
    const p = (req.user.patient_id && db.prepare('SELECT id FROM patients WHERE id=?').get(req.user.patient_id))
      || db.prepare('SELECT id FROM patients WHERE user_id=? ORDER BY id LIMIT 1').get(req.user.id);
    if (!p) return res.json({ streams: [], captures: [] });
    const since = new Date(Date.now() - 30 * 60000).toISOString().replace('T', ' ').replace(/\..*/, '');
    const rows = db.prepare(`SELECT e.id, e.kind, e.payload, e.created_at, d.name dname, d.category, d.location FROM device_events e
      JOIN devices d ON d.id=e.device_id WHERE e.patient_id=? AND e.created_at>=? ORDER BY e.id DESC LIMIT 40`).all(p.id, since);
    const seen = {};
    const streams = [];
    for (const r of rows) {
      if (seen[r.dname]) continue;
      seen[r.dname] = 1;
      const payload = parse(r.payload, {}) || {};
      const mins = Math.max(0, Math.round((Date.now() - new Date(String(r.created_at).replace(' ', 'T') + 'Z').getTime()) / 60000));
      streams.push({ device: r.dname, category: r.category, location: r.location, summary: summarise(r.kind, payload), age_minutes: mins, readings: 1 });
    }
    res.json({ streams, captures: db.prepare('SELECT id,title,note,created_at FROM patient_captures WHERE patient_id=? ORDER BY id DESC LIMIT 20').all(p.id) });
  });

  // ---------------------------------------------------------------- patient sign-in
  /** The reception code: first 6 digits of the mobile + last 4 of Aadhaar. */
  const codeFor = (phone, aadhaar) => {
    const p = String(phone || '').replace(/\D/g, '');
    const a = String(aadhaar || '').replace(/\D/g, '');
    if (p.length < 6 || a.length < 4) return null;
    return (p.slice(0, 6) + a.slice(-4)).toUpperCase();
  };

  function setCode(patientId, aadhaar) {
    const p = db.prepare('SELECT id,phone FROM patients WHERE id=?').get(patientId);
    if (!p) return null;
    const aad = String(aadhaar || '').replace(/\D/g, '');
    const code = codeFor(p.phone, aad);
    db.prepare('UPDATE patients SET aadhaar_last4=?, login_code=? WHERE id=?').run(aad ? aad.slice(-4) : null, code, patientId);
    return code;
  }

  /** Reception sets or reprints the code after taking Aadhaar at the desk. */
  app.post('/api/patients/:id/login-code', auth(['reception', 'admin', 'nurse']), (req, res) => {
    const aadhaar = (req.body || {}).aadhaar;
    if (!String(aadhaar || '').replace(/\D/g, '') || String(aadhaar).replace(/\D/g, '').length < 4) {
      return res.status(400).json({ error: 'Aadhaar ke last 4 digits chahiye' });
    }
    const code = setCode(Number(req.params.id), aadhaar);
    if (!code) return res.status(400).json({ error: 'Mobile number record mein 10 digit ka nahi hai' });
    audit(req.user.id, 'issue', 'patient_code', Number(req.params.id), J({ code }));
    res.json({ code, note: 'Pehle 6 mobile digits + Aadhaar ke last 4' });
  });

  app.get('/api/patients/:id/login-code', auth(['reception', 'admin', 'nurse', 'doctor']), (req, res) => {
    const p = db.prepare('SELECT id,name,phone,aadhaar_last4,login_code FROM patients WHERE id=?').get(req.params.id);
    if (!p) return res.status(404).json({ error: 'Patient nahi mila' });
    res.json({ code: p.login_code || codeFor(p.phone, p.aadhaar_last4), aadhaar_last4: p.aadhaar_last4, phone: p.phone });
  });

  function issuePatientToken(p, phone) {
    let u = p.user_id ? db.prepare('SELECT * FROM users WHERE id=?').get(p.user_id) : null;
    if (!u) {
      // users.phone is UNIQUE, and a family shares one mobile while a patient can be
      // the doctor or the owner too. So a patient identity is never keyed on the
      // phone alone: reuse a patient user that no other patient claims, and if the
      // mobile is already taken, park the patient row on an internal suffix. The
      // patient signs in with the code, never with this phone.
      u = db.prepare(`SELECT u.* FROM users u WHERE u.phone=? AND u.role='patient'
        AND NOT EXISTS (SELECT 1 FROM patients x WHERE x.user_id=u.id) ORDER BY u.id LIMIT 1`).get(phone || p.phone);
    }
    if (!u) {
      const pw = bcrypt.hashSync('patient-' + p.id + '-code', 8);
      let id;
      try {
        id = db.prepare("INSERT INTO users(name,phone,password,role) VALUES(?,?,?,'patient')").run(p.name, p.phone, pw).lastInsertRowid;
      } catch (_) {
        id = db.prepare("INSERT INTO users(name,phone,password,role) VALUES(?,?,?,'patient')").run(p.name, `${p.phone}-p${p.id}`, pw).lastInsertRowid;
      }
      u = { id, name: p.name, phone: p.phone, role: 'patient' };
      db.prepare('UPDATE patients SET user_id=? WHERE id=?').run(u.id, p.id);
    } else if (!p.user_id) {
      db.prepare('UPDATE patients SET user_id=? WHERE id=?').run(u.id, p.id);
    }
    const token = jwt.sign({ id: u.id, role: 'patient', name: u.name, patient_id: p.id }, SECRET, { expiresIn: '30d' });
    // always report the patient's real mobile, never the internal suffix
    return { token, user: { id: u.id, name: u.name, phone: p.phone, role: 'patient', patient_id: p.id } };
  }

  // 10-character reception code sign-in
  app.post('/api/auth/patient-code', (req, res) => {
    const raw = String((req.body || {}).code || '').replace(/[^0-9A-Za-z]/g, '').toUpperCase();
    if (raw.length !== 10) return res.status(400).json({ error: 'Code 10 characters ka hota hai (6 mobile + 4 Aadhaar)' });
    const p = db.prepare('SELECT * FROM patients WHERE login_code=? ORDER BY id DESC LIMIT 1').get(raw)
      || db.prepare("SELECT * FROM patients WHERE substr(replace(phone,' ',''),1,6)=? AND aadhaar_last4=? ORDER BY id DESC LIMIT 1").get(raw.slice(0, 6), raw.slice(6));
    if (!p) return res.status(404).json({ error: 'Ye code kisi patient se match nahi hua. Reception se naya code lein.' });
    const out = issuePatientToken(p, p.phone);
    audit(out.user.id, 'login', 'patient_code', p.id, null);
    res.json({ ...out, patient: { id: p.id, name: p.name, uhid: p.uhid } });
  });

  // ABHA number (14 digit, optional 2-digit suffix) or ABHA address + last 4 of registered mobile
  app.post('/api/auth/abha', (req, res) => {
    const b = req.body || {};
    const abha = String(b.abha || '').replace(/[^0-9A-Za-z@.\-]/g, '');
    const last4 = String(b.phone_last4 || '').replace(/\D/g, '');
    if (abha.length < 4) return res.status(400).json({ error: 'ABHA number ya ABHA address daalein' });
    if (last4.length !== 4) return res.status(400).json({ error: 'Registered mobile ke last 4 digits daalein' });
    const p = db.prepare("SELECT * FROM patients WHERE (abha_id=? OR replace(abha_id,'-','')=?) AND substr(replace(phone,' ',''),-4)=? ORDER BY id DESC LIMIT 1")
      .get(abha, abha.replace(/-/g, ''), last4);
    if (!p) return res.status(404).json({ error: 'ABHA record se match nahi hua. Reception par ABHA verify karwa lein.' });
    if (!p.abha_verified) db.prepare('UPDATE patients SET abha_verified=1 WHERE id=?').run(p.id);
    const out = issuePatientToken(p, p.phone);
    audit(out.user.id, 'login', 'abha', p.id, null);
    res.json({ ...out, patient: { id: p.id, name: p.name, uhid: p.uhid } });
  });

  return { deviceSnapshot, summarise, codeFor, setCode };
};
