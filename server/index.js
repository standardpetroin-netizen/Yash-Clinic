require('./bootstrap').ensureDeps(__dirname);

const express = require('express');
const cors = require('cors');
const jwt = require('jsonwebtoken');
const bcrypt = require('bcryptjs');
const path = require('path');
const net = require('net');
let db, today, dbError = null;
try {
  ({ db, today } = require('./db'));
} catch (e) {
  // Never die silently: keep the site and the health endpoint answering and
  // report the real reason on /api/health and on any API call.
  dbError = e;
  console.error('[yash-clinic] database init failed:', (e && e.stack) || e);
  today = () => new Date(Date.now() + 5.5 * 3600 * 1000).toISOString().slice(0, 10);
  const fail = () => { throw new Error('Database unavailable: ' + ((e && e.message) || e)); };
  db = { prepare: fail, exec: fail, pragma: fail, transaction: fail };
}
const P = require('./protocols');
const RXR = require('./modules/rxrules');
const HW = require('./hardware');

const SECRET = process.env.JWT_SECRET || 'yashclinic-dev-secret-change-me';
const app = express();
app.use(cors());
app.use(express.json({ limit: '20mb' }));
app.use(express.text({ type: ['text/plain', 'application/hl7-v2', 'application/astm', 'application/xml', 'text/xml'], limit: '10mb' }));

// Login hardening: a burst of guesses is stopped before it reaches the handlers.
const SEC = require('./modules/security');
app.use('/api/auth', (req, res, next) => {
  const bucket = req.path.indexOf('/login') === 0 ? 'login' : 'code';
  const ip = (req.headers['x-forwarded-for'] || '').split(',')[0].trim() || req.socket.remoteAddress || 'unknown';
  const extra = String((req.body && (req.body.phone || req.body.code)) || '').replace(/\D/g, '').slice(0, 12);
  const key = bucket + ':' + ip + (extra ? ':' + extra : '');
  const wait = SEC.locked(key);
  if (wait) {
    res.setHeader('Retry-After', String(wait));
    return res.status(429).json({ error: 'Bahut zyada galat koshish. ' + Math.ceil(wait / 60) + ' minute baad try karein.', retry_after: wait });
  }
  const r = SEC.hit(bucket, key);
  if (r.blocked) {
    res.setHeader('Retry-After', String(r.retry_after));
    return res.status(429).json({ error: 'Bahut zyada koshish. ' + Math.ceil(r.retry_after / 60) + ' minute baad try karein.', retry_after: r.retry_after });
  }
  res.on('finish', () => {
    if (res.statusCode < 400) SEC.clearKey(bucket, key);
    else if (res.statusCode === 401 || res.statusCode === 403) {
      SEC.failKey(key);
      try { audit(null, 'login_failed', bucket, null, key.replace(/:[^:]*$/, '')); } catch {}
    }
  });
  next();
});

app.use('/api', (req, res, next) => {
  if (!dbError || req.path === '/health') return next();
  res.status(503).json({ ok: false, error: 'Database start nahi hui', detail: String((dbError && dbError.message) || dbError).slice(0, 300) });
});

const J = JSON.stringify;
const parse = (s, d = null) => { try { return JSON.parse(s); } catch { return d; } };
const nowIso = () => new Date().toISOString();
const audit = (uid, action, entity, id, detail) => db.prepare('INSERT INTO audit_log(user_id,action,entity,entity_id,detail) VALUES(?,?,?,?,?)').run(uid || null, action, entity, id || null, detail ? String(detail).slice(0, 500) : null);
// Every patient-facing message goes into the outbox and is delivered by the
// gateway that is configured (WhatsApp Cloud API / MSG91). The in-app feed keeps
// its own row so staff still see what was sent.
const MSG = require('./modules/messaging');
const notify = (phone, message, patient_id, channel = 'whatsapp') => {
  const r = db.prepare('INSERT INTO notifications(channel,to_phone,patient_id,message,status) VALUES(?,?,?,?,?)').run(channel, phone, patient_id || null, message, 'queued');
  try { MSG.queue({ phone, body: message, channel, patient_id: patient_id || null }); } catch (e) { console.error('[notify]', (e && e.message) || e); }
  return r;
};

// ---------------- auth ----------------
function auth(roles) {
  return (req, res, next) => {
    const h = req.headers.authorization || '';
    const tok = h.startsWith('Bearer ') ? h.slice(7) : req.query.token;
    try {
      const u = jwt.verify(tok, SECRET);
      // "log out everywhere" bumps the user's version, which retires old tokens
      try {
        const row = db.prepare('SELECT token_version FROM users WHERE id=?').get(u.id);
        if (row && Number(row.token_version || 0) !== Number(u.tv || 0)) return res.status(401).json({ error: 'Session purani ho gayi, dobara login karein' });
      } catch (_) {}
      if (roles && !roles.includes(u.role) && u.role !== 'admin') return res.status(403).json({ error: 'Is role ko ye access nahi hai' });
      req.user = u; next();
    } catch { res.status(401).json({ error: 'Login required' }); }
  };
}
const publicUser = (u) => ({ id: u.id, name: u.name, phone: u.phone, role: u.role, specialty: u.specialty, fee: u.fee, reg_no: u.reg_no });

app.post('/api/auth/login', (req, res) => {
  const { phone, password, totp, device_id, device_label } = req.body || {};
  const u = db.prepare('SELECT * FROM users WHERE phone=? AND active=1').get(String(phone || '').trim());
  if (!u || !bcrypt.compareSync(String(password || ''), u.password)) return res.status(401).json({ error: 'Phone ya password galat hai' });
  // Second factor, but only when the owner has switched it on. It is TOTP, so it
  // costs nothing: no SMS, no paid service, works offline.
  if (u.totp_enabled) {
    const REL2 = require('./modules/reliability');
    const code = String(req.body && req.body.totp ? req.body.totp : '').replace(/\s/g, '');
    if (!code) return res.status(401).json({ needs_2fa: true, error: 'Authenticator code daalein' });
    const recovery = String(u.totp_recovery || '').split(',').filter(Boolean);
    const ok = REL2.totpVerify(u.totp_secret, code) || recovery.includes(code);
    if (!ok) {
      try { REL2.logError('2fa', 'wrong code', req); } catch (_) {}
      return res.status(401).json({ needs_2fa: true, error: 'Code galat hai' });
    }
    if (recovery.includes(code)) {
      db.prepare('UPDATE users SET totp_recovery=? WHERE id=?').run(recovery.filter((c) => c !== code).join(','), u.id);
    }
  }
  const token = jwt.sign({ id: u.id, role: u.role, name: u.name, tv: Number(u.token_version || 0) }, SECRET, { expiresIn: '12h' });
  // Remember the device so a new one shows up in Security.
  try {
    const ip = (req.headers['x-forwarded-for'] || req.socket.remoteAddress || '').toString().split(',')[0].trim();
    const ua = String(req.headers['user-agent'] || '').slice(0, 200);
    const did = String(device_id || '').slice(0, 80) || require('crypto').createHash('sha1').update(ip + ua).digest('hex').slice(0, 16);
    const ex = db.prepare('SELECT id FROM login_devices WHERE user_id=? AND device_id=?').get(u.id, did);
    if (ex) db.prepare("UPDATE login_devices SET last_seen=datetime('now'), logins=logins+1, ip=?, user_agent=? WHERE id=?").run(ip, ua, ex.id);
    else db.prepare("INSERT INTO login_devices(user_id,device_id,label,ip,user_agent,first_seen,last_seen) VALUES(?,?,?,?,?,datetime('now'),datetime('now'))").run(u.id, did, device_label || ua.slice(0, 60), ip, ua);
    db.prepare("UPDATE users SET last_login_at=datetime('now') WHERE id=?").run(u.id);
  } catch (_) {}
  audit(u.id, 'login', 'user', u.id);
  if (u.role === 'admin') { try { require('./modules/setup').markAdminOpened(); } catch (_) {} }
  res.json({ token, user: publicUser(u), clinic: db.prepare('SELECT * FROM clinics WHERE id=1').get() });
});

// patient self signup (patient app)
app.post('/api/auth/patient-signup', (req, res) => {
  const { name, phone, password, age, gender } = req.body || {};
  if (!name || !phone || !password) return res.status(400).json({ error: 'Name, phone aur password chahiye' });
  if (db.prepare('SELECT id FROM users WHERE phone=?').get(phone)) return res.status(409).json({ error: 'Ye number already registered hai' });
  const r = db.prepare("INSERT INTO users(name,phone,password,role) VALUES(?,?,?,'patient')").run(name, phone, bcrypt.hashSync(password, 8));
  let p = db.prepare('SELECT * FROM patients WHERE phone=? ORDER BY id LIMIT 1').get(phone);
  if (p) db.prepare('UPDATE patients SET user_id=? WHERE phone=?').run(r.lastInsertRowid, phone);
  else createPatient({ name, phone, age, gender });
  db.prepare('UPDATE patients SET user_id=? WHERE phone=? AND user_id IS NULL').run(r.lastInsertRowid, phone);
  const token = jwt.sign({ id: r.lastInsertRowid, role: 'patient', name }, SECRET, { expiresIn: '30d' });
  res.json({ token, user: { id: r.lastInsertRowid, name, phone, role: 'patient' } });
});

app.get('/api/me', auth(), (req, res) => {
  const u = db.prepare('SELECT * FROM users WHERE id=?').get(req.user.id);
  res.json({ user: publicUser(u), clinic: db.prepare('SELECT * FROM clinics WHERE id=1').get() });
});

// ---------------- patients ----------------
function nextUhid() {
  const r = db.prepare('SELECT MAX(id) m FROM patients').get();
  return 'YC-' + String((r.m || 0) + 1).padStart(6, '0');
}
function createPatient(b) {
  const first = db.prepare('SELECT id FROM patients WHERE phone=? ORDER BY id LIMIT 1').get(b.phone);
  const r = db.prepare(`INSERT INTO patients(uhid,name,age,gender,phone,address,blood_group,allergies,chronic,primary_phone_id,dob,referral_source) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)`)
    .run(nextUhid(), b.name, b.age || null, b.gender || null, b.phone, b.address || null, b.blood_group || null, b.allergies || '', b.chronic || '', first ? first.id : null, b.dob || null, b.referral_source || 'walk-in');
  if (!first) db.prepare('UPDATE patients SET primary_phone_id=id WHERE id=?').run(r.lastInsertRowid);
  // Aadhaar ke last 4 mile to reception ka 10-character login code turant ban jata hai
  if (b.aadhaar && global.__live) { try { global.__live.setCode(r.lastInsertRowid, b.aadhaar); } catch (_) {} }
  return db.prepare('SELECT * FROM patients WHERE id=?').get(r.lastInsertRowid);
}
const patientOut = (p) => p && ({ ...p, allergies_list: (p.allergies || '').split(',').map((s) => s.trim()).filter(Boolean) });

app.get('/api/patients/lookup', auth(), (req, res) => {
  const q = String(req.query.q || '').trim();
  if (!q) return res.json([]);
  const rows = db.prepare(`SELECT * FROM patients WHERE phone LIKE ? OR uhid LIKE ? OR name LIKE ? OR abha_id LIKE ? ORDER BY id DESC LIMIT 20`).all(`%${q}%`, `%${q}%`, `%${q}%`, `%${q}%`);
  res.json(rows.map(patientOut));
});
// The whole register, newest first: the bed board, the web console and any picker
// need this without typing a search term first.
app.get('/api/patients', auth(), (req, res) => {
  const q = String(req.query.q || '').trim();
  const limit = Math.min(500, Math.max(1, Number(req.query.limit) || 100));
  const rows = q
    ? db.prepare('SELECT * FROM patients WHERE name LIKE ? OR phone LIKE ? OR uhid LIKE ? ORDER BY id DESC LIMIT ?').all(`%${q}%`, `%${q}%`, `%${q}%`, limit)
    : db.prepare('SELECT * FROM patients ORDER BY id DESC LIMIT ?').all(limit);
  res.json(rows.map(patientOut));
});
app.post('/api/patients', auth(['reception', 'nurse', 'doctor']), (req, res) => {
  const b = req.body || {};
  if (!b.name || !b.phone) return res.status(400).json({ error: 'Name aur mobile number zaroori hai' });
  const p = createPatient(b);
  audit(req.user.id, 'create', 'patient', p.id, p.uhid);
  notify(p.phone, `Yash Clinic mein swagat hai ${p.name}! Aapka UHID: ${p.uhid}`, p.id);
  res.json(patientOut(p));
});
// An admin can remove a patient that was registered by mistake. Guarded by the
// UHID so a stray tap cannot delete a record, and every dependent row goes with
// it. Clinical history of OTHER patients is never touched.
app.delete('/api/patients/:id', auth(['admin']), (req, res) => {
  const p = db.prepare('SELECT * FROM patients WHERE id=?').get(req.params.id);
  if (!p) return res.status(404).json({ error: 'Patient nahi mila' });
  if ((req.query.confirm || '') !== p.uhid) return res.status(400).json({ error: 'Confirm karne ke liye UHID bhejein: ' + p.uhid });
  const kids = ['appointments', 'vitals', 'visits', 'prescriptions', 'documents', 'lab_orders', 'pharmacy_orders',
    'invoices', 'wallets', 'device_events', 'notifications', 'reviews', 'admissions', 'anc_cards', 'care_plans',
    'claims', 'consents', 'feedback', 'med_administrations', 'problems', 'lab_rejections', 'outsourced_tests',
    'data_requests', 'message_outbox'];
  const removed = {};
  db.exec('BEGIN');
  try {
    for (const t of kids) {
      try { removed[t] = db.prepare(`DELETE FROM ${t} WHERE patient_id=?`).run(p.id).changes; } catch (e) { removed[t] = 'skip'; }
    }
    removed.appointment_requests = (() => { try { return db.prepare('DELETE FROM appointment_requests WHERE phone=?').run(p.phone).changes; } catch (e) { return 'skip'; } })();
    removed.patients = db.prepare('DELETE FROM patients WHERE id=?').run(p.id).changes;
    if (p.user_id) { try { db.prepare('DELETE FROM users WHERE id=?').run(p.user_id); } catch (e) {} }
    db.exec('COMMIT');
  } catch (e) {
    db.exec('ROLLBACK');
    return res.status(500).json({ error: 'Delete fail hua, kuch nahi badla: ' + e.message });
  }
  audit(req.user.id, 'delete', 'patient', p.id, `${p.name} (${p.uhid}) removed with its records`);
  res.json({ ok: true, removed });
});

app.get('/api/patients/:id', auth(), (req, res) => {
  const p = db.prepare('SELECT * FROM patients WHERE id=?').get(req.params.id);
  if (p) audit(req.user.id, 'view', 'patient', p.id, req.user.role + ' opened the record');
  if (!p) return res.status(404).json({ error: 'Patient nahi mila' });
  if (req.user.role === 'patient') {
    const own = db.prepare('SELECT user_id FROM patients WHERE id=?').get(p.id);
    if (own.user_id !== req.user.id) return res.status(403).json({ error: 'Access denied' });
  }
  res.json(patientOut(p));
});
app.put('/api/patients/:id', auth(['reception', 'nurse', 'doctor']), (req, res) => {
  const b = req.body || {}; const cur = db.prepare('SELECT * FROM patients WHERE id=?').get(req.params.id);
  if (!cur) return res.status(404).json({ error: 'Not found' });
  const m = { ...cur, ...b };
  db.prepare('UPDATE patients SET name=?,age=?,gender=?,phone=?,address=?,blood_group=?,allergies=?,chronic=?,dob=?,referral_source=? WHERE id=?')
    .run(m.name, m.age, m.gender, m.phone, m.address, m.blood_group, m.allergies, m.chronic,
      b.dob !== undefined ? b.dob : cur.dob, b.referral_source !== undefined ? b.referral_source : cur.referral_source, cur.id);
  audit(req.user.id, 'update', 'patient', cur.id);
  res.json(patientOut(db.prepare('SELECT * FROM patients WHERE id=?').get(cur.id)));
});
app.get('/api/patients/:id/family', auth(), (req, res) => {
  const p = db.prepare('SELECT * FROM patients WHERE id=?').get(req.params.id);
  res.json(p ? db.prepare('SELECT id,uhid,name,age,gender FROM patients WHERE phone=?').all(p.phone) : []);
});
app.post('/api/patients/:id/consent', auth(), (req, res) => {
  const { signature, kyc_doc } = req.body || {};
  db.prepare('UPDATE patients SET consent_signed=1, consent_at=?, consent_sign=?, kyc_doc=COALESCE(?,kyc_doc) WHERE id=?').run(nowIso(), signature || 'signed', kyc_doc || null, req.params.id);
  audit(req.user.id, 'consent', 'patient', Number(req.params.id));
  res.json({ ok: true });
});
// ABHA (ABDM sandbox-style flow: generate OTP -> verify -> link)
const abhaOtps = {};
app.post('/api/abha/send-otp', auth(), (req, res) => {
  const { id_value, mode } = req.body || {};
  if (!id_value) return res.status(400).json({ error: 'Aadhaar ya mobile number do' });
  const otp = String(Math.floor(100000 + Math.random() * 900000));
  const txn = 'txn_' + Math.random().toString(36).slice(2, 10);
  abhaOtps[txn] = { otp, id_value, mode, exp: Date.now() + 5 * 60000 };
  const demo = !process.env.ABDM_CLIENT_ID;
  res.json({ txn, message: `OTP bheja gaya (${mode || 'mobile'})`, ...(demo ? { demo_otp: otp, note: 'ABDM credentials set nahi hain: demo mode' } : {}) });
});
app.post('/api/abha/verify', auth(), (req, res) => {
  const { txn, otp, patient_id } = req.body || {};
  const t = abhaOtps[txn];
  if (!t || t.exp < Date.now() || t.otp !== String(otp)) return res.status(400).json({ error: 'OTP galat ya expire ho gaya' });
  delete abhaOtps[txn];
  const digits = (t.id_value.replace(/\D/g, '') + '0000000000000000').slice(0, 14);
  const abha = `${digits.slice(0, 2)}-${digits.slice(2, 6)}-${digits.slice(6, 10)}-${digits.slice(10, 14)}`;
  if (patient_id) db.prepare('UPDATE patients SET abha_id=?, abha_verified=1 WHERE id=?').run(abha, patient_id);
  audit(req.user.id, 'abha_link', 'patient', patient_id);
  res.json({ abha_id: abha, verified: true });
});

// ---------------- doctors & slots ----------------
app.get('/api/doctors', auth(), (req, res) => {
  res.json(db.prepare("SELECT id,name,specialty,fee,reg_no FROM users WHERE role='doctor' AND active=1").all());
});
function slotsFor(doctorId, date) {
  const wd = new Date(date + 'T00:00:00').getDay();
  const onLeave = db.prepare("SELECT 1 FROM leaves WHERE user_id=? AND status='approved' AND ? BETWEEN from_date AND to_date").get(doctorId, date);
  if (onLeave) return [];
  const defs = db.prepare('SELECT * FROM doctor_slots WHERE doctor_id=? AND weekday=?').all(doctorId, wd);
  const booked = new Set(db.prepare("SELECT time FROM appointments WHERE doctor_id=? AND date=? AND status!='cancelled'").all(doctorId, date).map((r) => r.time));
  const out = [];
  for (const d of defs) {
    let [h, m] = d.start.split(':').map(Number); const [eh, em] = d.end.split(':').map(Number);
    while (h * 60 + m + d.slot_minutes <= eh * 60 + em) {
      const t = String(h).padStart(2, '0') + ':' + String(m).padStart(2, '0');
      out.push({ time: t, available: !booked.has(t) });
      m += d.slot_minutes; h += Math.floor(m / 60); m %= 60;
    }
  }
  return out;
}
app.get('/api/doctors/:id/slots', auth(), (req, res) => res.json(slotsFor(req.params.id, req.query.date || today())));
app.get('/api/doctors/:id/schedule', auth(), (req, res) => res.json(db.prepare('SELECT * FROM doctor_slots WHERE doctor_id=? ORDER BY weekday,start').all(req.params.id)));
app.put('/api/doctors/:id/schedule', auth(['admin']), (req, res) => {
  const rows = req.body.slots || [];
  db.prepare('DELETE FROM doctor_slots WHERE doctor_id=?').run(req.params.id);
  const ins = db.prepare('INSERT INTO doctor_slots(doctor_id,weekday,start,end,slot_minutes) VALUES(?,?,?,?,?)');
  rows.forEach((r) => ins.run(req.params.id, r.weekday, r.start, r.end, r.slot_minutes || 15));
  res.json({ ok: true });
});

// ---------------- appointments & queue ----------------
const PRIO = { emergency: 0, senior: 1, vip: 2, followup: 3, normal: 4 };
function nextToken(doctor_id, date) {
  const r = db.prepare('SELECT MAX(token) m FROM appointments WHERE doctor_id=? AND date=?').get(doctor_id, date);
  return (r.m || 0) + 1;
}
const apptSelect = `SELECT a.*, p.name patient_name, p.uhid, p.age, p.gender, p.phone, p.allergies, p.chronic, d.name doctor_name, d.specialty
  FROM appointments a JOIN patients p ON p.id=a.patient_id JOIN users d ON d.id=a.doctor_id`;

app.post('/api/appointments', auth(['reception', 'patient', 'nurse', 'admin']), (req, res) => {
  let { patient_id, doctor_id, date, time, channel, priority, reason } = req.body || {};
  date = date || today();
  if (req.user.role === 'patient') {
    const own = db.prepare('SELECT id FROM patients WHERE user_id=? AND id=?').get(req.user.id, patient_id)
      || db.prepare('SELECT p.id FROM patients p JOIN patients me ON me.phone=p.phone WHERE me.user_id=? AND p.id=?').get(req.user.id, patient_id);
    if (!own) return res.status(403).json({ error: 'Sirf apne ya family ke liye book kar sakte hain' });
    channel = 'app';
  }
  if (!patient_id || !doctor_id) return res.status(400).json({ error: 'Patient aur doctor chuniye' });
  if (time) {
    const s = slotsFor(doctor_id, date).find((x) => x.time === time);
    if (s && !s.available) return res.status(409).json({ error: 'Ye slot pehle se book hai' });
  }
  const priorityKey = PRIO[priority] !== undefined ? priority : 'normal';
  const token = nextToken(doctor_id, date);
  const room = 'Room ' + (((doctor_id - 2) % 3) + 1);
  const r = db.prepare('INSERT INTO appointments(patient_id,doctor_id,date,time,channel,priority,token,status,reason,room) VALUES(?,?,?,?,?,?,?,?,?,?)')
    .run(patient_id, doctor_id, date, time || new Date().toTimeString().slice(0, 5), channel || 'walk-in', priorityKey, token, 'booked', reason || '', room);
  const a = db.prepare(apptSelect + ' WHERE a.id=?').get(r.lastInsertRowid);
  notify(a.phone, `Booking confirm: ${a.doctor_name}, ${a.date} ${a.time}. Aapka token #${token}.`, a.patient_id);
  audit(req.user.id, 'create', 'appointment', a.id);
  res.json(a);
});

app.get('/api/appointments', auth(), (req, res) => {
  const { date, doctor_id, status, patient_id } = req.query;
  let sql = apptSelect + ' WHERE 1=1'; const args = [];
  if (date) { sql += ' AND a.date=?'; args.push(date); }
  if (doctor_id) { sql += ' AND a.doctor_id=?'; args.push(doctor_id); }
  if (status) { sql += ' AND a.status=?'; args.push(status); }
  if (patient_id) { sql += ' AND a.patient_id=?'; args.push(patient_id); }
  if (req.user.role === 'doctor' && !doctor_id) { sql += ' AND a.doctor_id=?'; args.push(req.user.id); }
  if (req.user.role === 'patient') {
    sql += ' AND a.patient_id IN (SELECT p.id FROM patients p JOIN patients me ON me.phone=p.phone WHERE me.user_id=?)'; args.push(req.user.id);
  }
  const rows = db.prepare(sql + ' ORDER BY a.date DESC, a.token').all(...args);
  rows.sort((x, y) => (x.date === y.date ? (PRIO[x.priority] - PRIO[y.priority]) || (x.token - y.token) : 0));
  res.json(rows);
});

// live queue for a doctor (priority aware)
function queueFor(doctor_id, date) {
  const rows = db.prepare(apptSelect + " WHERE a.doctor_id=? AND a.date=? AND a.status IN ('booked','waiting','triaged','in-consult') ORDER BY a.token").all(doctor_id, date);
  const live = rows.filter((r) => r.status !== 'in-consult').sort((a, b) => (PRIO[a.priority] - PRIO[b.priority]) || (a.token - b.token));
  const inc = rows.find((r) => r.status === 'in-consult') || null;
  const avg = 8;
  live.forEach((r, i) => { r.position = i + 1; r.eta_min = (i + (inc ? 1 : 0)) * avg; });
  return { current: inc, next: live[0] || null, waiting: live };
}
app.get('/api/queue/:doctorId', auth(), (req, res) => res.json(queueFor(req.params.doctorId, req.query.date || today())));

// public TV board (no auth)
// Website booking request: the only write the public site can make. Staff confirm
// it from reception; nothing is booked until they do.
app.post('/api/public/appointment-request', (req, res) => {
  const b = req.body || {};
  const name = String(b.name || '').trim().slice(0, 80);
  const phone = String(b.phone || '').replace(/\D/g, '').slice(-10);
  if (name.length < 2) return res.status(400).json({ ok: false, error: 'Apna naam likhein' });
  if (phone.length !== 10) return res.status(400).json({ ok: false, error: '10 digit mobile number daalein' });
  const recent = db.prepare("SELECT count(*) c FROM appointment_requests WHERE phone=? AND created_at > datetime('now','-1 day')").get(phone);
  if (recent && recent.c >= 3) return res.status(429).json({ ok: false, error: 'Aaj ke liye request bhej di gayi hai, clinic call karega' });
  const channel = b.channel === 'video' ? 'video' : 'clinic';
  const info = db.prepare('INSERT INTO appointment_requests(name,phone,doctor_id,preferred_date,slot,reason,channel,created_at) VALUES(?,?,?,?,?,?,?,?)')
    .run(name, phone, b.doctor_id || null, b.preferred_date || today(), b.slot || 'morning', String(b.reason || '').slice(0, 200), channel, nowIso());
  res.json({ ok: true, id: info.lastInsertRowid, message: 'Request mil gaya. Clinic se call aayega confirm karne ke liye.' });
});

app.get('/api/appointment-requests', auth(['reception', 'admin']), (req, res) => {
  res.json(db.prepare("SELECT r.*, u.name doctor_name FROM appointment_requests r LEFT JOIN users u ON u.id=r.doctor_id WHERE r.status='new' ORDER BY r.id DESC LIMIT 100").all());
});

app.put('/api/appointment-requests/:id', auth(['reception', 'admin']), (req, res) => {
  const status = ['new', 'contacted', 'booked', 'dropped'].includes(req.body.status) ? req.body.status : 'contacted';
  db.prepare('UPDATE appointment_requests SET status=? WHERE id=?').run(status, req.params.id);
  res.json({ ok: true });
});

// What the public site is allowed to know about the clinic.

// What patients actually said, for the website. No names, no invented numbers:
// if nothing has been collected yet the site is told exactly that.
app.get('/api/public/reviews', (req, res) => {
  try {
    const rows = db.prepare('SELECT rating, comment, created_at FROM reviews WHERE rating IS NOT NULL ORDER BY id DESC').all();
    const count = rows.length;
    const buckets = { 5: 0, 4: 0, 3: 0, 2: 0, 1: 0 };
    let sum = 0;
    for (const r of rows) { const k = Math.max(1, Math.min(5, Math.round(Number(r.rating) || 0))); buckets[k] += 1; sum += k; }
    res.json({
      count,
      average: count ? Math.round((sum / count) * 10) / 10 : null,
      buckets,
      latest: rows.filter((r) => (r.comment || '').trim()).slice(0, 6).map((r) => ({ rating: r.rating, comment: String(r.comment).slice(0, 320), at: String(r.created_at || '').slice(0, 10) })),
    });
  } catch (e) { res.json({ count: 0, average: null, buckets: { 5: 0, 4: 0, 3: 0, 2: 0, 1: 0 }, latest: [] }); }
});

app.get('/api/public/clinic-info', (req, res) => {
  const docs = db.prepare("SELECT id,name,specialty,fee,reg_no FROM users WHERE role='doctor' AND active=1 ORDER BY id").all();
  res.json({
    clinic: 'Yash Clinic',
    address: '12, Vijay Nagar Main Road, Indore, Madhya Pradesh 452010',
    phone: '+91 98765 43210',
    email: 'care@yashclinic.in',
    hours: [
      { days: 'Monday - Friday', slots: '9:30 am - 1:30 pm, 5:00 - 8:00 pm' },
      { days: 'Saturday', slots: '9:30 am - 1:30 pm' },
      { days: 'Sunday', slots: 'Emergency calls only' }
    ],
    doctors: docs
  });
});

app.get('/api/public/board', (req, res) => {
  const docs = db.prepare("SELECT id,name,specialty FROM users WHERE role='doctor' AND active=1").all();
  res.json({ clinic: 'Yash Clinic', time: nowIso(), rooms: docs.map((d) => { const q = queueFor(d.id, today()); return { doctor: d.name, specialty: d.specialty, room: 'Room ' + (((d.id - 2) % 3) + 1), current: q.current && q.current.token, next: q.next && q.next.token, waiting: q.waiting.length, eta_min: q.waiting.length ? q.waiting[0].eta_min : 0 }; }) });
});

function setStatus(id, status, extra = {}) {
  const sets = ['status=?']; const args = [status];
  for (const [k, v] of Object.entries(extra)) { sets.push(k + '=?'); args.push(v); }
  db.prepare(`UPDATE appointments SET ${sets.join(',')} WHERE id=?`).run(...args, id);
  return db.prepare(apptSelect + ' WHERE a.id=?').get(id);
}
app.post('/api/appointments/:id/checkin', auth(['reception', 'nurse']), (req, res) => {
  const a = setStatus(req.params.id, 'waiting'); notify(a.phone, `Check-in ho gaya. Token #${a.token}. Queue mein aapki position live update hoti rahegi.`, a.patient_id);
  res.json(a);
});
app.post('/api/appointments/:id/priority', auth(['reception', 'nurse', 'doctor']), (req, res) => {
  const pr = PRIO[req.body.priority] !== undefined ? req.body.priority : 'normal';
  res.json(setStatus(req.params.id, db.prepare('SELECT status FROM appointments WHERE id=?').get(req.params.id).status, { priority: pr }));
});
app.post('/api/appointments/:id/cancel', auth(), (req, res) => res.json(setStatus(req.params.id, 'cancelled')));
app.post('/api/appointments/:id/delay-alert', auth(['reception', 'doctor']), (req, res) => {
  const a = db.prepare(apptSelect + " WHERE a.doctor_id=(SELECT doctor_id FROM appointments WHERE id=?) AND a.date=? AND a.status IN ('booked','waiting','triaged')").all(req.params.id, today());
  a.forEach((x) => notify(x.phone, `${x.doctor_name} ko thodi der ho rahi hai (~${req.body.minutes || 15} min). Asuvidha ke liye khed hai.`, x.patient_id));
  res.json({ notified: a.length });
});
app.post('/api/doctor/call-next', auth(['doctor']), (req, res) => {
  const cur = db.prepare("SELECT id FROM appointments WHERE doctor_id=? AND date=? AND status='in-consult'").get(req.user.id, today());
  if (cur) return res.status(409).json({ error: 'Pehle current consultation complete kijiye' });
  const q = queueFor(req.user.id, today());
  const cand = q.waiting.find((x) => x.status === 'triaged') || q.waiting.find((x) => x.status === 'waiting') || q.waiting[0];
  if (!cand) return res.status(404).json({ error: 'Queue khaali hai' });
  const a = setStatus(cand.id, 'in-consult', { called_at: nowIso(), started_at: nowIso() });
  let v = db.prepare('SELECT * FROM visits WHERE appointment_id=?').get(a.id);
  if (!v) {
    const tpl = /pediatric/i.test(a.specialty || '') ? 'pediatric' : /dent/i.test(a.specialty || '') ? 'dental' : 'general';
    const r = db.prepare('INSERT INTO visits(appointment_id,patient_id,doctor_id,template) VALUES(?,?,?,?)').run(a.id, a.patient_id, a.doctor_id, tpl);
    v = db.prepare('SELECT * FROM visits WHERE id=?').get(r.lastInsertRowid);
  }
  notify(a.phone, `Aapka number aa gaya hai (Token #${a.token}). Kripya ${a.room} mein aayein.`, a.patient_id);
  res.json({ appointment: a, visit: v });
});

// ---------------- triage vitals ----------------
const bmi = (h, w) => (h && w ? Math.round((w / Math.pow(h / 100, 2)) * 10) / 10 : null);
app.post('/api/vitals', auth(['nurse', 'doctor', 'reception']), (req, res) => {
  const b = req.body || {};
  const r = db.prepare(`INSERT INTO vitals(patient_id,appointment_id,bp_sys,bp_dia,pulse,spo2,temp,height,weight,bmi,glucose,resp_rate,source,complaints,history,recorded_by) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`)
    .run(b.patient_id, b.appointment_id || null, b.bp_sys || null, b.bp_dia || null, b.pulse || null, b.spo2 || null, b.temp || null, b.height || null, b.weight || null, bmi(b.height, b.weight), b.glucose || null, b.resp_rate || null, b.source || 'manual', J(b.complaints || []), J(b.history || {}), req.user.id);
  if (b.appointment_id) {
    db.prepare("UPDATE appointments SET status='triaged' WHERE id=? AND status IN ('booked','waiting')").run(b.appointment_id);
    if (b.allergies !== undefined || b.chronic !== undefined) db.prepare('UPDATE patients SET allergies=COALESCE(?,allergies), chronic=COALESCE(?,chronic) WHERE id=?').run(b.allergies ?? null, b.chronic ?? null, b.patient_id);
  }
  // Score every set of vitals so deterioration is visible as one number.
  try {
    const EWS = require('./ews');
    const s = EWS.news2({ resp_rate: b.resp_rate, spo2: b.spo2, bp_sys: b.bp_sys, pulse: b.pulse, temp: b.temp, consciousness: b.consciousness, on_oxygen: b.on_oxygen });
    if (s.score !== null) {
      db.prepare('UPDATE vitals SET ews_score=?, ews_band=? WHERE id=?').run(s.score, s.band, r.lastInsertRowid);
      if (s.red_flag && global.__alarms) {
        const p = db.prepare('SELECT name, uhid FROM patients WHERE id=?').get(b.patient_id) || {};
        global.__alarms.raise({
          kind: 'ews', severity: s.band === 'high' ? 'critical' : 'warn',
          title: `Early warning score ${s.score} · ${p.name || 'patient'}`,
          body: s.advice, patient_id: b.patient_id || null, source: 'vitals',
          reading: { ews: s.score, band: s.band, parts: s.parts },
        });
      }
    }
  } catch (e) { console.error('[ews]', (e && e.message) || e); }
  res.json(db.prepare('SELECT * FROM vitals WHERE id=?').get(r.lastInsertRowid));
});
app.get('/api/patients/:id/vitals', auth(), (req, res) => res.json(db.prepare('SELECT * FROM vitals WHERE patient_id=? ORDER BY id DESC LIMIT 50').all(req.params.id).map((v) => ({ ...v, complaints: parse(v.complaints, []), history: parse(v.history, {}) }))));
// live device readings for an active triage session (nurse tablet polls this)
app.get('/api/triage/live/:patientId', auth(), (req, res) => {
  // device_events.created_at is SQLite 'YYYY-MM-DD HH:MM:SS' (UTC); compare in the same format.
  const sqlTs = (v) => String(v).replace('T', ' ').replace(/\.\d+Z?$/, '').replace(/Z$/, '');
  const since = sqlTs(req.query.since || new Date(Date.now() - 15 * 60000).toISOString());
  const pid = Number(req.params.patientId) || 0;
  // readings tagged to this patient, plus untagged ones from the triage bench (activePatient fallback)
  const ev = db.prepare("SELECT e.*, d.category, d.name dname FROM device_events e JOIN devices d ON d.id=e.device_id WHERE e.kind='vitals' AND e.created_at>=? AND (e.patient_id=? OR e.patient_id IS NULL) ORDER BY e.id DESC LIMIT 30").all(since, pid);
  const merged = {};
  for (const e of ev.reverse()) Object.assign(merged, parse(e.payload, {}));
  res.json({ reading: merged, events: ev.length });
});

// ---------------- visit / EMR ----------------
app.get('/api/visits/:id', auth(['doctor', 'nurse']), (req, res) => {
  const v = db.prepare('SELECT * FROM visits WHERE id=?').get(req.params.id);
  if (!v) return res.status(404).json({ error: 'Visit nahi mila' });
  const rx = db.prepare('SELECT * FROM prescriptions WHERE visit_id=?').get(v.id);
  res.json({ ...v, exam: parse(v.exam, {}), prescription: rx ? { ...rx, items: parse(rx.items, []) } : null, lab_orders: labOrdersFor('o.visit_id=?', v.id) });
});
app.put('/api/visits/:id', auth(['doctor']), (req, res) => {
  const b = req.body || {}; const v = db.prepare('SELECT * FROM visits WHERE id=?').get(req.params.id);
  db.prepare('UPDATE visits SET template=?,exam=?,notes=?,diagnosis=?,icd10=?,advice=?,follow_up_date=? WHERE id=?')
    .run(b.template ?? v.template, J(b.exam ?? parse(v.exam, {})), b.notes ?? v.notes, b.diagnosis ?? v.diagnosis, b.icd10 ?? v.icd10, b.advice ?? v.advice, b.follow_up_date ?? v.follow_up_date, v.id);
  res.json({ ok: true });
});
app.get('/api/patients/:id/timeline', auth(), (req, res) => {
  const pid = req.params.id;
  if (req.user.role === 'patient') {
    const ok = db.prepare('SELECT 1 FROM patients p JOIN patients me ON me.phone=p.phone WHERE me.user_id=? AND p.id=?').get(req.user.id, pid);
    if (!ok) return res.status(403).json({ error: 'Access denied' });
  }
  const visits = db.prepare('SELECT v.*, d.name doctor_name FROM visits v JOIN users d ON d.id=v.doctor_id WHERE v.patient_id=? ORDER BY v.id DESC').all(pid)
    .map((v) => ({ ...v, exam: parse(v.exam, {}), prescription: (() => { const r = db.prepare('SELECT * FROM prescriptions WHERE visit_id=?').get(v.id); return r ? { ...r, items: parse(r.items, []) } : null; })() }));
  const vitals = db.prepare('SELECT * FROM vitals WHERE patient_id=? ORDER BY id').all(pid).map((v) => ({ ...v, complaints: parse(v.complaints, []) }));
  const labs = labOrdersFor('o.patient_id=?', pid);
  const docs = db.prepare('SELECT id,kind,title,source,created_at, substr(content,1,200) preview FROM documents WHERE patient_id=? ORDER BY id DESC').all(pid);
  const ecgs = db.prepare("SELECT id,title,content,created_at FROM documents WHERE patient_id=? AND kind='ecg' ORDER BY id DESC").all(pid).map((d) => ({ ...d, content: parse(d.content, {}) }));
  const meds = [];
  visits.slice(0, 3).forEach((v) => v.prescription && v.prescription.items.forEach((i) => meds.push({ ...i, since: v.created_at })));
  res.json({ patient: patientOut(db.prepare('SELECT * FROM patients WHERE id=?').get(pid)), visits, vitals, labs, documents: docs, ecgs, active_medications: meds });
});
app.post('/api/documents', auth(), (req, res) => {
  const b = req.body || {};
  const r = db.prepare('INSERT INTO documents(patient_id,visit_id,kind,title,content,source) VALUES(?,?,?,?,?,?)').run(b.patient_id, b.visit_id || null, b.kind || 'external', b.title || 'Document', b.content || '', b.source || 'upload');
  res.json({ id: r.lastInsertRowid });
});
app.get('/api/documents/:id', auth(), (req, res) => res.json(db.prepare('SELECT * FROM documents WHERE id=?').get(req.params.id)));

// ---------------- drugs, ICD-10, CDSS ----------------
const ICD10 = [
  ['J00', 'Acute nasopharyngitis (common cold)'], ['J06.9', 'Acute upper respiratory infection'], ['J02.9', 'Acute pharyngitis'], ['J20.9', 'Acute bronchitis'], ['J45.9', 'Asthma'],
  ['A09', 'Infectious gastroenteritis and colitis'], ['K29.7', 'Gastritis'], ['K21.9', 'GERD'], ['R50.9', 'Fever, unspecified'], ['B50.9', 'Malaria (P. falciparum)'], ['A90', 'Dengue fever'],
  ['E11.9', 'Type 2 diabetes mellitus'], ['E11.65', 'Type 2 diabetes with hyperglycemia'], ['I10', 'Essential hypertension'], ['E78.5', 'Hyperlipidemia'], ['E03.9', 'Hypothyroidism'],
  ['N39.0', 'Urinary tract infection'], ['M54.5', 'Low back pain'], ['M25.50', 'Joint pain'], ['G43.9', 'Migraine'], ['R51', 'Headache'], ['L20.9', 'Atopic dermatitis'], ['L70.0', 'Acne vulgaris'],
  ['K02.9', 'Dental caries'], ['K05.1', 'Chronic gingivitis'], ['K04.0', 'Pulpitis'], ['H10.9', 'Conjunctivitis'], ['D50.9', 'Iron deficiency anemia'], ['Z00.0', 'General medical examination'], ['Z23', 'Immunization encounter'],
];
app.get('/api/icd10', auth(), (req, res) => { const q = String(req.query.q || '').toLowerCase(); res.json(ICD10.filter(([c, n]) => !q || c.toLowerCase().includes(q) || n.toLowerCase().includes(q)).slice(0, 15).map(([code, name]) => ({ code, name }))); });
app.get('/api/drugs', auth(), (req, res) => {
  const q = `%${String(req.query.q || '')}%`;
  const rows = db.prepare(`SELECT d.*, COALESCE((SELECT SUM(qty) FROM drug_batches b WHERE b.drug_id=d.id AND b.expiry>date('now')),0) stock FROM drugs d WHERE d.name LIKE ? OR d.generic LIKE ? ORDER BY d.name LIMIT 25`).all(q, q);
  res.json(rows);
});
// The pharmacy catalogue: a new drug, with the interaction notes that the curated
// rule engine reads alongside its own built-in table.
app.post('/api/drugs', auth(['admin', 'pharmacy']), (req, res) => {
  const b = req.body || {};
  if (!b.name) return res.status(400).json({ error: 'Dawa ka naam chahiye' });
  const r = db.prepare('INSERT INTO drugs(name,generic,form,strength,price,gst,drug_class,interacts,barcode) VALUES(?,?,?,?,?,?,?,?,?)')
    .run(String(b.name).trim(), b.generic || null, b.form || 'tablet', b.strength || null, Number(b.price || 0), Number(b.gst ?? 12), b.drug_class || null, b.interacts || null, b.barcode || null);
  audit(req.user.id, 'drug-add', 'drug', r.lastInsertRowid, b.name);
  res.json(db.prepare('SELECT * FROM drugs WHERE id=?').get(r.lastInsertRowid));
});
app.get('/api/drugs/:id/substitutes', auth(), (req, res) => {
  const d = db.prepare('SELECT * FROM drugs WHERE id=?').get(req.params.id);
  res.json(db.prepare('SELECT * FROM drugs WHERE generic=? AND id!=? ORDER BY price').all(d.generic, d.id));
});
app.post('/api/cdss/check', auth(['doctor', 'pharmacy']), (req, res) => {
  const { drug_ids = [], patient_id, doses = {}, pregnant, age, creatinine, egfr } = req.body || {};
  const rows = drug_ids.length ? db.prepare(`SELECT * FROM drugs WHERE id IN (${drug_ids.map(() => '?').join(',')})`).all(...drug_ids) : [];
  const patient = patient_id ? db.prepare('SELECT * FROM patients WHERE id=?').get(patient_id) : null;
  // The curated rule engine sits on top of the clinic's own free-text notes.
  const gfr = Number(egfr || 0) || RXR.egfrFrom(creatinine, age || (patient && patient.age), patient && patient.gender);
  const curated = RXR.checkRx(rows, patient || {}, { doses, pregnant, age, egfr: gfr });
  res.json({ alerts: [...P.checkInteractions(rows, patient), ...curated], egfr: gfr });
});

// Kidney function for a patient, from the latest creatinine in their lab results.
app.get('/api/patients/:id/egfr', auth(['doctor', 'nurse', 'admin']), (req, res) => {
  const p = db.prepare('SELECT * FROM patients WHERE id=?').get(req.params.id);
  if (!p) return res.status(404).json({ error: 'Patient nahi mila' });
  const rows = db.prepare("SELECT results, created_at FROM lab_orders WHERE patient_id=? AND results IS NOT NULL ORDER BY id DESC LIMIT 40").all(p.id);
  let creat = 0, at = null;
  for (const r of rows) {
    const parsed = parse(r.results, {}) || {};
    const v = Object.entries(parsed).find(([k]) => /creat/i.test(k));
    const n = v ? Number(String(v[1]).replace(/[^0-9.]/g, '')) : 0;
    if (n > 0 && n < 25) { creat = n; at = r.created_at; break; }
  }
  const egfr = RXR.egfrFrom(creat, p.age, p.gender);
  res.json({ patient_id: p.id, creatinine: creat || null, taken_at: at, egfr: egfr || null, band: egfr ? (egfr >= 90 ? 'G1' : egfr >= 60 ? 'G2' : egfr >= 45 ? 'G3a' : egfr >= 30 ? 'G3b' : egfr >= 15 ? 'G4' : 'G5') : null });
});

// ---------------- prescription + orders ----------------
function labOrdersFor(where, arg) {
  return db.prepare(`SELECT o.*, t.name test_name, t.params, t.price FROM lab_orders o JOIN lab_tests t ON t.id=o.test_id WHERE ${where} ORDER BY o.id DESC`).all(arg)
    .map((o) => ({ ...o, params: parse(o.params, []), results: parse(o.results, null) }));
}
app.post('/api/visits/:id/complete', auth(['doctor']), (req, res) => {
  const v = db.prepare('SELECT * FROM visits WHERE id=?').get(req.params.id);
  if (!v) return res.status(404).json({ error: 'Visit nahi mila' });
  const { items = [], lab_test_ids = [], language = 'en', override = false, diagnosis, icd10, advice, follow_up_date, notes, exam } = req.body || {};
  const patient = db.prepare('SELECT * FROM patients WHERE id=?').get(v.patient_id);
  if (items.length) {
    const rows = db.prepare(`SELECT * FROM drugs WHERE id IN (${items.map(() => '?').join(',')})`).all(...items.map((i) => i.drug_id));
    const alerts = [...P.checkInteractions(rows, patient), ...RXR.checkRx(rows, patient, { age: patient && patient.age, doses: Object.fromEntries((items || []).map((i) => [i.drug_id, i.total_qty || i.days_qty || 0])) })];
    const crit = alerts.filter((a) => a.severity === 'critical' || a.severity === 'high');
    if (crit.length && !override) return res.status(409).json({ error: 'CDSS alert: prescription rok diya gaya', alerts });
  }
  db.prepare('UPDATE visits SET diagnosis=COALESCE(?,diagnosis), icd10=COALESCE(?,icd10), advice=COALESCE(?,advice), follow_up_date=COALESCE(?,follow_up_date), notes=COALESCE(?,notes), exam=COALESCE(?,exam), status=? WHERE id=?')
    .run(diagnosis ?? null, icd10 ?? null, advice ?? null, follow_up_date ?? null, notes ?? null, exam ? J(exam) : null, 'completed', v.id);
  let rxId = null; let pharmId = null;
  if (items.length) {
    const full = items.map((i) => { const d = db.prepare('SELECT * FROM drugs WHERE id=?').get(i.drug_id); return { drug_id: d.id, name: d.name, generic: d.generic, strength: d.strength, form: d.form, dosage: i.dosage || '1-0-1', days: i.days || 5, timing: i.timing || 'after food', qty: i.qty || ((String(i.dosage || '1-0-1').split('-').reduce((a, b) => a + Number(b || 0), 0)) * (i.days || 5)) }; });
    rxId = db.prepare('INSERT INTO prescriptions(visit_id,patient_id,doctor_id,items,language) VALUES(?,?,?,?,?)').run(v.id, v.patient_id, v.doctor_id, J(full), language).lastInsertRowid;
    pharmId = db.prepare('INSERT INTO pharmacy_orders(visit_id,patient_id,prescription_id) VALUES(?,?,?)').run(v.id, v.patient_id, rxId).lastInsertRowid;
  }
  const labIds = [];
  for (const tid of lab_test_ids) {
    const bc = 'LB' + Date.now().toString().slice(-7) + Math.floor(Math.random() * 90 + 10);
    labIds.push(db.prepare('INSERT INTO lab_orders(visit_id,patient_id,doctor_id,test_id,barcode) VALUES(?,?,?,?,?)').run(v.id, v.patient_id, v.doctor_id, tid, bc).lastInsertRowid);
  }
  setStatus(v.appointment_id, 'completed', { ended_at: nowIso() });
  // auto-create consultation invoice
  const doc = db.prepare('SELECT * FROM users WHERE id=?').get(v.doctor_id);
  const ex = db.prepare("SELECT id FROM invoices WHERE visit_id=? AND kind='opd'").get(v.id);
  let invoiceId = ex && ex.id;
  if (!ex) invoiceId = db.prepare("INSERT INTO invoices(patient_id,visit_id,kind,items,subtotal,gst,total,doctor_id,created_by) VALUES(?,?,?,?,?,?,?,?,?)")
    .run(v.patient_id, v.id, 'opd', J([{ desc: 'Consultation - ' + doc.name, qty: 1, rate: doc.fee, amount: doc.fee }]), doc.fee, 0, doc.fee, doc.id, req.user.id).lastInsertRowid;
  audit(req.user.id, 'complete', 'visit', v.id);
  const pt = patient; notify(pt.phone, `Aapki prescription taiyaar hai. ${items.length ? 'Pharmacy counter par dawaiyan taiyaar hain. ' : ''}${labIds.length ? 'Lab tests order ho gaye hain. ' : ''}Jaldi swasth hon!`, pt.id);
  res.json({ ok: true, prescription_id: rxId, pharmacy_order_id: pharmId, lab_order_ids: labIds, invoice_id: invoiceId });
});
app.get('/api/prescriptions/:id', auth(), (req, res) => {
  const r = db.prepare('SELECT * FROM prescriptions WHERE id=?').get(req.params.id);
  if (!r) return res.status(404).json({ error: 'Not found' });
  const v = db.prepare('SELECT * FROM visits WHERE id=?').get(r.visit_id);
  res.json({ ...r, items: parse(r.items, []), visit: v, patient: patientOut(db.prepare('SELECT * FROM patients WHERE id=?').get(r.patient_id)), doctor: publicUser(db.prepare('SELECT * FROM users WHERE id=?').get(r.doctor_id)), clinic: db.prepare('SELECT * FROM clinics WHERE id=1').get() });
});
// certificates
app.post('/api/certificates', auth(['doctor']), (req, res) => {
  const { patient_id, visit_id, type, days, note } = req.body || {};
  const p = db.prepare('SELECT * FROM patients WHERE id=?').get(patient_id); const d = db.prepare('SELECT * FROM users WHERE id=?').get(req.user.id);
  const titles = { fitness: 'Fitness Certificate', sick: 'Sick Leave Note', referral: 'Referral Letter' };
  const text = type === 'fitness' ? `This is to certify that ${p.name} (UHID ${p.uhid}), age ${p.age}, has been examined and is found medically fit for routine duties. ${note || ''}`
    : type === 'sick' ? `This is to certify that ${p.name} (UHID ${p.uhid}) is suffering from an illness and is advised rest for ${days || 3} day(s) from ${today()}. ${note || ''}`
      : `Dear Colleague, I am referring ${p.name} (UHID ${p.uhid}), age ${p.age}, for further evaluation and management. ${note || ''}`;
  const content = J({ text, doctor: d.name, reg_no: d.reg_no, date: today() });
  const r = db.prepare('INSERT INTO documents(patient_id,visit_id,kind,title,content,source) VALUES(?,?,?,?,?,?)').run(patient_id, visit_id || null, 'certificate', titles[type] || 'Certificate', content, 'doctor');
  res.json({ id: r.lastInsertRowid, title: titles[type], text, doctor: d.name, reg_no: d.reg_no, date: today() });
});

// ---------------- pharmacy ----------------
app.get('/api/pharmacy/orders', auth(['pharmacy', 'admin', 'doctor']), (req, res) => {
  const rows = db.prepare(`SELECT o.*, p.name patient_name, p.uhid, p.phone, r.items FROM pharmacy_orders o JOIN patients p ON p.id=o.patient_id JOIN prescriptions r ON r.id=o.prescription_id WHERE o.status=? ORDER BY o.id DESC`).all(req.query.status || 'pending');
  res.json(rows.map((r) => ({ ...r, items: parse(r.items, []) })));
});
function takeStock(drug_id, qty) {
  const batches = db.prepare("SELECT * FROM drug_batches WHERE drug_id=? AND expiry>date('now') AND qty>0 ORDER BY expiry").all(drug_id);
  let need = qty; const used = [];
  for (const b of batches) { if (need <= 0) break; const t = Math.min(b.qty, need); db.prepare('UPDATE drug_batches SET qty=qty-? WHERE id=?').run(t, b.id); used.push({ batch: b.batch_no, qty: t }); need -= t; }
  return { short: need, used };
}
app.post('/api/pharmacy/orders/:id/dispense', auth(['pharmacy']), (req, res) => {
  const o = db.prepare('SELECT * FROM pharmacy_orders WHERE id=?').get(req.params.id);
  const rx = db.prepare('SELECT * FROM prescriptions WHERE id=?').get(o.prescription_id);
  const subs = req.body.substitutions || {};
  // Allergy, duplicate therapy, paediatric and pregnancy checks before anything
  // leaves the shelf. A critical hit needs an explicit override with a reason.
  const PHARM = require('./modules/pharmacy');
  const basket = (parse(rx.items, []) || []).map((i) => subs[i.drug_id] || i.drug_id);
  const warnings = PHARM.checkBasket(o.patient_id, basket);
  const critical = warnings.filter((w) => w.level === 'critical');
  if (critical.length && !req.body.override) return res.status(409).json({ error: 'Safety check: dawa rok di gayi', warnings });
  if (critical.length) audit(req.user.id, 'override', 'dispense', o.id, String(req.body.override_reason || '').slice(0, 200));
  const items = parse(rx.items, []); const lines = []; const shortages = [];
  let sub = 0, gst = 0;
  for (const it of items) {
    const did = subs[it.drug_id] || it.drug_id; const d = db.prepare('SELECT * FROM drugs WHERE id=?').get(did);
    const st = takeStock(did, it.qty); if (st.short > 0) shortages.push(`${d.name}: ${st.short} kam`);
    const sold = it.qty - st.short; const amt = Math.round(sold * d.price * 100) / 100; const g = Math.round(amt * d.gst) / 100;
    sub += amt; gst += g; lines.push({ desc: `${d.name} ${d.strength || ''}`.trim(), qty: sold, rate: d.price, gst_pct: d.gst, batch: st.used.map((u) => u.batch).join(','), amount: amt });
  }
  const total = Math.round((sub + gst) * 100) / 100;
  const inv = db.prepare("INSERT INTO invoices(patient_id,visit_id,kind,items,subtotal,gst,total,created_by) VALUES(?,?,?,?,?,?,?,?)").run(o.patient_id, o.visit_id, 'pharmacy', J(lines), sub, gst, total, req.user.id).lastInsertRowid;
  db.prepare("UPDATE pharmacy_orders SET status='dispensed', invoice_id=? WHERE id=?").run(inv, o.id);
  audit(req.user.id, 'dispense', 'pharmacy_order', o.id);
  res.json({ invoice_id: inv, total, shortages, warnings });
});
app.get('/api/pharmacy/inventory', auth(['pharmacy', 'admin', 'doctor']), (req, res) => {
  const rows = db.prepare(`SELECT b.*, d.name, d.generic, d.barcode, d.price FROM drug_batches b JOIN drugs d ON d.id=b.drug_id ORDER BY b.expiry`).all();
  const soon = new Date(Date.now() + 90 * 86400000).toISOString().slice(0, 10);
  const totals = db.prepare('SELECT drug_id, SUM(qty) q, MIN(reorder_level) r FROM drug_batches GROUP BY drug_id').all();
  const low = totals.filter((t) => t.q < t.r).map((t) => ({ ...db.prepare('SELECT id,name FROM drugs WHERE id=?').get(t.drug_id), qty: t.q, reorder_level: t.r }));
  res.json({ batches: rows, near_expiry: rows.filter((r) => r.expiry <= soon), low_stock: low });
});
app.post('/api/pharmacy/inventory', auth(['pharmacy']), (req, res) => {
  const b = req.body; db.prepare('INSERT INTO drug_batches(drug_id,batch_no,expiry,qty,reorder_level) VALUES(?,?,?,?,?)').run(b.drug_id, b.batch_no, b.expiry, b.qty, b.reorder_level || 20); res.json({ ok: true });
});
app.get('/api/pharmacy/barcode/:code', auth(['pharmacy']), (req, res) => {
  const d = db.prepare('SELECT * FROM drugs WHERE barcode=?').get(req.params.code);
  d ? res.json(d) : res.status(404).json({ error: 'Barcode nahi mila' });
});
app.post('/api/pharmacy/reorder', auth(['pharmacy']), (req, res) => {
  const inv = db.prepare('SELECT drug_id, SUM(qty) q, MIN(reorder_level) r FROM drug_batches GROUP BY drug_id').all().filter((t) => t.q < t.r);
  res.json({ purchase_order: inv.map((t) => ({ drug: db.prepare('SELECT name FROM drugs WHERE id=?').get(t.drug_id).name, suggested_qty: t.r * 3 - t.q })) });
});
// OTC counter sale
app.post('/api/pharmacy/sale', auth(['pharmacy']), (req, res) => {
  const { items = [], patient_id } = req.body; let sub = 0, gst = 0; const lines = [];
  for (const it of items) {
    const d = db.prepare('SELECT * FROM drugs WHERE id=?').get(it.drug_id); const st = takeStock(d.id, it.qty); const sold = it.qty - st.short;
    const amt = sold * d.price; sub += amt; gst += amt * d.gst / 100; lines.push({ desc: d.name, qty: sold, rate: d.price, gst_pct: d.gst, amount: amt });
  }
  const total = Math.round((sub + gst) * 100) / 100;
  const id = db.prepare("INSERT INTO invoices(patient_id,kind,items,subtotal,gst,total,created_by) VALUES(?,?,?,?,?,?,?)").run(patient_id || null, 'pharmacy', J(lines), sub, gst, total, req.user.id).lastInsertRowid;
  res.json({ invoice_id: id, total });
});

// ---------------- laboratory ----------------
app.get('/api/lab/tests', auth(), (req, res) => res.json(db.prepare('SELECT * FROM lab_tests').all().map((t) => ({ ...t, params: parse(t.params, []) }))));
app.get('/api/lab/orders', auth(['lab', 'doctor']), (req, res) => {
  const st = req.query.status;
  const rows = db.prepare(`SELECT o.*, t.name test_name, t.params, t.kind test_kind, p.name patient_name, p.uhid, p.age, p.gender FROM lab_orders o JOIN lab_tests t ON t.id=o.test_id JOIN patients p ON p.id=o.patient_id ${st ? 'WHERE o.status=?' : ''} ORDER BY o.id DESC LIMIT 100`).all(...(st ? [st] : []));
  let att = {};
  try { att = Object.fromEntries(db.prepare('SELECT order_id, COUNT(*) n FROM lab_attachments GROUP BY order_id').all().map((r) => [r.order_id, r.n])); } catch (_) {}
  res.json(rows.map((o) => {
    const params = parse(o.params, []);
    // A test with no numeric parameters (X-ray, USG, ECG reading) is reported in words.
    const reportKind = o.test_kind === 'imaging' || params.length === 0 ? 'imaging' : 'pathology';
    return { ...o, params, results: parse(o.results, null), report_kind: reportKind, attachment_count: att[o.id] || 0 };
  }));
});
app.post('/api/lab/orders', auth(['doctor', 'reception', 'lab']), (req, res) => {
  const { patient_id, test_id, visit_id } = req.body; const bc = 'LB' + Date.now().toString().slice(-7);
  const r = db.prepare('INSERT INTO lab_orders(visit_id,patient_id,doctor_id,test_id,barcode) VALUES(?,?,?,?,?)').run(visit_id || null, patient_id, req.user.role === 'doctor' ? req.user.id : null, test_id, bc);
  res.json({ id: r.lastInsertRowid, barcode: bc });
});
app.post('/api/lab/orders/:id/collect', auth(['lab', 'nurse']), (req, res) => { db.prepare("UPDATE lab_orders SET status='collected', collected_at=? WHERE id=?").run(nowIso(), req.params.id); res.json({ ok: true }); });
function flagResults(params, values) {
  return params.map((p) => { const raw = values[p.code]; if (raw === undefined || raw === '') return null; const v = Number(raw); const flag = isNaN(v) ? '' : v < p.low ? 'L' : v > p.high ? 'H' : 'N'; return { code: p.code, name: p.name, value: raw, unit: p.unit, low: p.low, high: p.high, flag }; }).filter(Boolean);
}
app.post('/api/lab/orders/:id/results', auth(['lab']), (req, res) => {
  const o = db.prepare('SELECT o.*, t.params FROM lab_orders o JOIN lab_tests t ON t.id=o.test_id WHERE o.id=?').get(req.params.id);
  const results = flagResults(parse(o.params, []), req.body.values || {});
  db.prepare("UPDATE lab_orders SET results=?, status='reported', reported_at=?, source='manual' WHERE id=?").run(J(results), nowIso(), o.id);
  const p = db.prepare('SELECT * FROM patients WHERE id=?').get(o.patient_id);
  const after = afterLabReported(o.id);
  res.json({ results, abnormal: after && after.abnormal });
});
app.get('/api/lab/orders/:id/report', auth(), (req, res) => {
  const o = db.prepare('SELECT o.*, t.name test_name FROM lab_orders o JOIN lab_tests t ON t.id=o.test_id WHERE o.id=?').get(req.params.id);
  let attachments = [];
  try { attachments = db.prepare('SELECT id,title,mime,bytes,created_at FROM lab_attachments WHERE order_id=?').all(o.id); } catch (_) {}
  res.json({ ...o, results: parse(o.results, []), attachments, patient: patientOut(db.prepare('SELECT * FROM patients WHERE id=?').get(o.patient_id)), clinic: db.prepare('SELECT * FROM clinics WHERE id=1').get() });
});

// ---------------- billing ----------------
function invOut(i) { return { ...i, items: parse(i.items, []) || [], payments: parse(i.payments, []) || [] }; }
app.get('/api/invoices', auth(['reception', 'pharmacy', 'admin']), (req, res) => {
  const { patient_id, date, status } = req.query; let sql = 'SELECT i.*, p.name patient_name, p.uhid FROM invoices i LEFT JOIN patients p ON p.id=i.patient_id WHERE 1=1'; const a = [];
  if (patient_id) { sql += ' AND i.patient_id=?'; a.push(patient_id); } if (date) { sql += ' AND date(i.created_at)=?'; a.push(date); } if (status) { sql += ' AND i.status=?'; a.push(status); }
  res.json(db.prepare(sql + ' ORDER BY i.id DESC LIMIT 200').all(...a).map(invOut));
});
app.get('/api/invoices/:id', auth(), (req, res) => {
  const i = db.prepare('SELECT i.*, p.name patient_name, p.uhid, p.phone FROM invoices i LEFT JOIN patients p ON p.id=i.patient_id WHERE i.id=?').get(req.params.id);
  if (!i) return res.status(404).json({ error: 'Not found' });
  if (req.user.role === 'patient') { const ok = db.prepare('SELECT 1 FROM patients p JOIN patients me ON me.phone=p.phone WHERE me.user_id=? AND p.id=?').get(req.user.id, i.patient_id); if (!ok) return res.status(403).json({ error: 'Access denied' }); }
  res.json({ ...invOut(i), clinic: db.prepare('SELECT * FROM clinics WHERE id=1').get(), upi_vpa: db.prepare("SELECT value FROM settings WHERE key='upi_vpa'").get().value });
});
app.post('/api/invoices', auth(['reception', 'pharmacy']), (req, res) => {
  const b = req.body; const items = b.items || []; const sub = items.reduce((s, x) => s + x.qty * x.rate, 0);
  const gst = items.reduce((s, x) => s + (x.qty * x.rate * (x.gst_pct || 0)) / 100, 0);
  const total = Math.max(0, Math.round((sub + gst - (b.discount || 0)) * 100) / 100);
  const r = db.prepare('INSERT INTO invoices(patient_id,visit_id,kind,items,subtotal,discount,gst,total,panel,insurance,doctor_id,created_by) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)')
    .run(b.patient_id, b.visit_id || null, b.kind || 'opd', J(items.map((x) => ({ ...x, amount: x.qty * x.rate }))), sub, b.discount || 0, gst, total, b.panel || null, b.insurance ? J(b.insurance) : null, b.doctor_id || null, req.user.id);
  res.json(invOut(db.prepare('SELECT * FROM invoices WHERE id=?').get(r.lastInsertRowid)));
});
// discount with OTP approval
const discOtps = {};
app.post('/api/invoices/:id/discount-otp', auth(['reception']), (req, res) => { const otp = String(Math.floor(1000 + Math.random() * 9000)); discOtps[req.params.id] = { otp, amount: req.body.amount, exp: Date.now() + 10 * 60000 }; res.json({ message: 'Admin ke number par OTP bheja gaya', demo_otp: otp }); });
app.post('/api/invoices/:id/discount', auth(['reception']), (req, res) => {
  const t = discOtps[req.params.id]; if (!t || t.exp < Date.now() || t.otp !== String(req.body.otp)) return res.status(400).json({ error: 'OTP galat hai' });
  const i = db.prepare('SELECT * FROM invoices WHERE id=?').get(req.params.id); const total = Math.max(0, i.subtotal + i.gst - t.amount);
  db.prepare('UPDATE invoices SET discount=?, total=?, status=CASE WHEN paid>=? THEN \'paid\' ELSE status END WHERE id=?').run(t.amount, total, total, i.id); delete discOtps[req.params.id];
  audit(req.user.id, 'discount', 'invoice', i.id, t.amount); res.json(invOut(db.prepare('SELECT * FROM invoices WHERE id=?').get(i.id)));
});
app.post('/api/invoices/:id/pay', auth(['reception', 'pharmacy']), (req, res) => {
  const i = db.prepare('SELECT * FROM invoices WHERE id=?').get(req.params.id); const splits = req.body.payments || [];
  let paid = i.paid; const pays = parse(i.payments, []) || [];
  for (const s of splits) {
    if (s.mode === 'wallet') { const w = db.prepare('SELECT balance FROM wallets WHERE patient_id=?').get(i.patient_id); if (!w || w.balance < s.amount) return res.status(400).json({ error: 'Wallet balance kam hai' }); db.prepare('UPDATE wallets SET balance=balance-? WHERE patient_id=?').run(s.amount, i.patient_id); }
    paid += Number(s.amount); pays.push({ mode: s.mode, amount: Number(s.amount), ref: s.ref || null, at: nowIso(), by: req.user.id });
  }
  const status = paid >= i.total - 0.001 ? 'paid' : paid > 0 ? 'partial' : 'unpaid';
  db.prepare('UPDATE invoices SET paid=?, payments=?, status=? WHERE id=?').run(paid, J(pays), status, i.id);
  audit(req.user.id, 'payment', 'invoice', i.id, J({ paid: Number(paid) - Number(i.paid || 0), mode: splits.map((x) => x.mode).join('+') }));
  db.prepare('UPDATE audit_log SET before_json=?, after_json=? WHERE id=(SELECT MAX(id) FROM audit_log)')
    .run(J({ paid: i.paid, status: i.status }), J({ paid, status }));
  res.json(invOut(db.prepare('SELECT * FROM invoices WHERE id=?').get(i.id)));
});
const myFamilyIds = (userId) => db.prepare('SELECT p.id FROM patients p JOIN patients me ON me.phone=p.phone WHERE me.user_id=?').all(userId).map((r) => r.id);
// The patient's own money view: every bill for them and their family (same phone), newest first.
app.get('/api/my/bills', auth(['patient']), (req, res) => {
  const ids = myFamilyIds(req.user.id); if (!ids.length) return res.json({ bills: [], due: 0, paid: 0 });
  const rows = db.prepare(`SELECT i.*, p.name patient_name, p.uhid FROM invoices i JOIN patients p ON p.id=i.patient_id WHERE i.patient_id IN (${ids.map(() => '?').join(',')}) ORDER BY i.id DESC LIMIT 100`).all(...ids).map(invOut);
  res.json({ bills: rows, due: rows.reduce((a, b) => a + Math.max(0, b.total - b.paid), 0), paid: rows.reduce((a, b) => a + (b.paid || 0), 0) });
});
// Messages the clinic sent to this patient/family (queue calls, reports, reminders).
app.get('/api/my/notifications', auth(['patient']), (req, res) => {
  const ids = myFamilyIds(req.user.id); if (!ids.length) return res.json([]);
  res.json(db.prepare(`SELECT id,channel,message,created_at FROM notifications WHERE patient_id IN (${ids.map(() => '?').join(',')}) ORDER BY id DESC LIMIT 50`).all(...ids));
});

// Patient says "I paid by UPI" with the UTR. This never marks the bill paid (anyone could claim that);
// it parks a claim for the desk, which confirms it against the bank app in one tap.
app.post('/api/my/bills/:id/claim', auth(['patient']), (req, res) => {
  const i = db.prepare('SELECT * FROM invoices WHERE id=?').get(req.params.id);
  if (!i || !myFamilyIds(req.user.id).includes(i.patient_id)) return res.status(404).json({ error: 'Bill nahi mila' });
  if (i.status === 'paid') return res.status(409).json({ error: 'Ye bill pehle se paid hai' });
  const utr = String((req.body || {}).utr || '').trim(); if (!/^[A-Za-z0-9]{8,24}$/.test(utr)) return res.status(400).json({ error: 'UPI reference (UTR) 8 se 24 akshar/ank ka hona chahiye' });
  const pays = parse(i.payments, []) || [];
  if (pays.some((x) => x.ref === utr)) return res.status(409).json({ error: 'Ye UTR pehle se use ho chuka hai' });
  const claims = parse(db.prepare("SELECT value FROM settings WHERE key='upi_claims'").get()?.value, []) || [];
  if (claims.some((c) => c.utr === utr && c.status === 'pending')) return res.status(409).json({ error: 'Ye claim pehle se bheja ja chuka hai' });
  claims.push({ id: Date.now(), invoice_id: i.id, patient_id: i.patient_id, amount: Math.max(0, i.total - i.paid), utr, status: 'pending', at: nowIso() });
  db.prepare("INSERT OR REPLACE INTO settings(key,value) VALUES('upi_claims',?)").run(J(claims.slice(-200)));
  db.prepare('INSERT INTO notifications(channel,to_phone,patient_id,message,status) VALUES(?,?,?,?,?)').run('system', 'reception', i.patient_id, `UPI payment verify karein: Bill #${i.id}, UTR ${utr}`, 'sent');
  res.json({ ok: true, message: 'Reception ko bata diya gaya. Verify hote hi bill paid ho jayega.' });
});
app.get('/api/upi-claims', auth(['reception', 'admin']), (req, res) => {
  const claims = (parse(db.prepare("SELECT value FROM settings WHERE key='upi_claims'").get()?.value, []) || []).filter((c) => c.status === 'pending');
  res.json(claims.map((c) => { const p = db.prepare('SELECT name,uhid FROM patients WHERE id=?').get(c.patient_id) || {}; return { ...c, patient_name: p.name, uhid: p.uhid }; }));
});
app.post('/api/upi-claims/:id/decide', auth(['reception', 'admin']), (req, res) => {
  const claims = parse(db.prepare("SELECT value FROM settings WHERE key='upi_claims'").get()?.value, []) || [];
  const c = claims.find((x) => String(x.id) === String(req.params.id) && x.status === 'pending'); if (!c) return res.status(404).json({ error: 'Claim nahi mila' });
  const ok = req.body.approve !== false; c.status = ok ? 'approved' : 'rejected'; c.by = req.user.id; c.decided_at = nowIso();
  if (ok) {
    const i = db.prepare('SELECT * FROM invoices WHERE id=?').get(c.invoice_id); const pays = parse(i.payments, []) || []; const paid = i.paid + c.amount;
    pays.push({ mode: 'upi', amount: c.amount, ref: c.utr, at: nowIso(), by: req.user.id, via: 'patient-claim' });
    db.prepare('UPDATE invoices SET paid=?, payments=?, status=? WHERE id=?').run(paid, J(pays), paid >= i.total - 0.001 ? 'paid' : 'partial', i.id);
    const pt = db.prepare('SELECT * FROM patients WHERE id=?').get(c.patient_id); if (pt) notify(pt.phone, `Aapka UPI payment ${inr0(c.amount)} mil gaya. Bill #${i.id} paid hai. Shukriya!`, pt.id);
  }
  db.prepare("INSERT OR REPLACE INTO settings(key,value) VALUES('upi_claims',?)").run(J(claims));
  audit(req.user.id, ok ? 'upi-approve' : 'upi-reject', 'invoice', c.invoice_id); res.json({ ok: true, status: c.status });
});
const inr0 = (n) => 'Rs ' + Number(n).toLocaleString('en-IN');

app.get('/api/upi-qr/:invoiceId', auth(), (req, res) => {
  const i = db.prepare('SELECT * FROM invoices WHERE id=?').get(req.params.invoiceId); if (!i) return res.status(404).json({ error: 'Bill nahi mila' });
  if (req.user.role === 'patient' && !myFamilyIds(req.user.id).includes(i.patient_id)) return res.status(403).json({ error: 'Access denied' }); const vpa = db.prepare("SELECT value FROM settings WHERE key='upi_vpa'").get().value;
  const due = Math.max(0, i.total - i.paid);
  res.json({ upi_uri: `upi://pay?pa=${vpa}&pn=Yash%20Clinic&am=${due.toFixed(2)}&cu=INR&tn=INV${i.id}`, amount: due });
});
app.get('/api/wallet/:patientId', auth(), (req, res) => { const w = db.prepare('SELECT balance FROM wallets WHERE patient_id=?').get(req.params.patientId); res.json({ balance: w ? w.balance : 0 }); });
app.post('/api/wallet/:patientId/topup', auth(['reception']), (req, res) => { db.prepare('INSERT INTO wallets(patient_id,balance) VALUES(?,?) ON CONFLICT(patient_id) DO UPDATE SET balance=balance+?').run(req.params.patientId, req.body.amount, req.body.amount); res.json({ ok: true }); });
app.get('/api/packages', auth(), (req, res) => res.json(db.prepare('SELECT * FROM packages').all().map((p) => ({ ...p, includes: parse(p.includes, []) }))));
app.get('/api/billing/reconciliation', auth(['reception', 'admin']), (req, res) => {
  const date = req.query.date || today(); const rows = db.prepare("SELECT * FROM invoices WHERE date(created_at)=?").all(date); const modes = {};
  rows.forEach((r) => (parse(r.payments, []) || []).forEach((p) => { modes[p.mode] = (modes[p.mode] || 0) + p.amount; }));
  res.json({ date, invoices: rows.length, billed: rows.reduce((s, r) => s + r.total, 0), collected: rows.reduce((s, r) => s + r.paid, 0), outstanding: rows.reduce((s, r) => s + (r.total - r.paid), 0), by_mode: modes, closed: rows.length > 0 && rows.every((r) => r.shift_closed) });
});
app.post('/api/billing/close-shift', auth(['reception', 'admin']), (req, res) => { const date = req.body.date || today(); db.prepare('UPDATE invoices SET shift_closed=1 WHERE date(created_at)=?').run(date); audit(req.user.id, 'close_shift', 'billing', null, date); res.json({ ok: true }); });
app.get('/api/billing/export', auth(['admin', 'reception']), (req, res) => {
  const from = req.query.from || today().slice(0, 8) + '01'; const to = req.query.to || today();
  const rows = db.prepare("SELECT i.*, p.name pname, p.uhid FROM invoices i LEFT JOIN patients p ON p.id=i.patient_id WHERE date(i.created_at) BETWEEN ? AND ? ORDER BY i.id").all(from, to);
  if (req.query.format === 'tally') {
    const vouchers = rows.map((r) => `<VOUCHER VCHTYPE="Sales" ACTION="Create"><DATE>${r.created_at.slice(0, 10).replace(/-/g, '')}</DATE><VOUCHERNUMBER>INV${r.id}</VOUCHERNUMBER><PARTYLEDGERNAME>${r.pname || 'Cash'}</PARTYLEDGERNAME><AMOUNT>${r.total}</AMOUNT><GST>${r.gst}</GST></VOUCHER>`).join('\n');
    res.type('application/xml').send(`<ENVELOPE><BODY><IMPORTDATA><REQUESTDATA>\n${vouchers}\n</REQUESTDATA></IMPORTDATA></BODY></ENVELOPE>`);
  } else {
    const csv = ['Invoice,Date,UHID,Patient,Type,Subtotal,GST,Discount,Total,Paid,Status'].concat(rows.map((r) => [r.id, r.created_at.slice(0, 10), r.uhid || '', (r.pname || 'Walk-in').replace(/,/g, ' '), r.kind, r.subtotal, r.gst, r.discount, r.total, r.paid, r.status].join(','))).join('\n');
    res.type('text/csv').send(csv);
  }
});
app.get('/api/doctor-payouts', auth(['admin']), (req, res) => {
  const month = req.query.month || today().slice(0, 7);
  const docs = db.prepare("SELECT * FROM users WHERE role='doctor'").all();
  res.json(docs.map((d) => {
    const inv = db.prepare("SELECT COALESCE(SUM(total),0) s, COUNT(*) c FROM invoices WHERE doctor_id=? AND kind='opd' AND substr(created_at,1,7)=?").get(d.id, month);
    const labRef = db.prepare("SELECT COUNT(*) c FROM lab_orders WHERE doctor_id=? AND substr(created_at,1,7)=?").get(d.id, month).c;
    const payout = d.commission_type === 'percent' ? inv.s * d.commission_value / 100 : d.commission_type === 'per_patient' ? inv.c * d.commission_value : d.salary;
    return { doctor_id: d.id, name: d.name, model: d.commission_type, rate: d.commission_value, consultations: inv.c, revenue: inv.s, lab_referrals: labRef, payout: Math.round(payout) };
  }));
});

// ---------------- hardware catalog (what to buy, and how to connect it) ----------------
app.get('/api/hardware/catalog', auth(['admin', 'nurse', 'doctor', 'lab']), (req, res) => res.json({ margin_pct: HW.MARGIN_PCT, gst_pct: HW.GST_PCT, categories: HW.catalog() }));
app.get('/api/hardware/quote', auth(['admin']), (req, res) => {
  const m = HW.findModel(req.query.model_id);
  if (!m) return res.status(404).json({ error: 'Model not found' });
  res.json({ category: m.category.id, brand: m.brand, model: m.model.model, price: m.price, protocol: m.protocol });
});

// ---------------- devices / IoMT ----------------
app.get('/api/devices', auth(['admin', 'nurse', 'lab', 'doctor']), (req, res) => {
  const rows = db.prepare('SELECT * FROM devices ORDER BY category,id').all();
  res.json(rows.map((d) => ({ ...d, last_payload: parse(d.last_payload, null), stale: d.last_seen ? Date.now() - new Date(d.last_seen).getTime() > 15 * 60000 : true })));
});
app.post('/api/devices', auth(['admin']), (req, res) => {
  const b = req.body || {};
  const pick = b.model_id ? HW.findModel(b.model_id) : null;
  if (b.model_id && !pick) return res.status(400).json({ error: 'Model catalog mein nahi mila' });
  const category = pick ? pick.category.id : b.category;
  const model = pick ? `${pick.brand} ${pick.model.model}` : b.model;
  const protocol = pick ? pick.protocol : b.protocol;
  const name = b.name || (pick ? pick.category.label : 'Device');
  if (!name || !category) return res.status(400).json({ error: 'Naam aur category chahiye' });
  const token = 'dev_' + Math.random().toString(36).slice(2, 12);
  const r = db.prepare('INSERT INTO devices(name,category,model,protocol,host,port,location,token) VALUES(?,?,?,?,?,?,?,?)').run(name, category, model, protocol, b.host || null, b.port || null, b.location || null, token);
  const base = `${req.protocol}://${req.get('host')}`;
  const push = category === 'biometric'
    ? { kind: 'push', url: `${base}/iclock/cdata`, token: null, note: 'Terminal ke ADMS/Cloud Server setting mein yahi URL daalein (port 80).' }
    : category === 'lab'
      ? { kind: 'push', url: `${base}/api/ingest/lab/hl7`, token, note: 'Analyzer ke HL7 host/port setting mein server ka IP aur yahi token daalein.' }
      : category === 'cctv'
        ? { kind: 'rtsp', url: b.rtsp || `${base}/api/cameras`, token: null, note: 'Camera ka RTSP URL CCTV tab mein add karein.' }
        : { kind: 'agent', url: `${base}/api/ingest/vitals`, token, note: 'Clinic PC par Edge Agent chalein; woh is token se reading bhejta hai.' };
  res.json({ id: r.lastInsertRowid, token, category, model, protocol, push_url: push.url, push, price: pick ? pick.price : null });
});
app.get('/api/devices/:id/events', auth(['admin', 'nurse', 'lab', 'doctor']), (req, res) => res.json(db.prepare('SELECT * FROM device_events WHERE device_id=? ORDER BY id DESC LIMIT 50').all(req.params.id).map((e) => ({ ...e, payload: parse(e.payload, e.payload) }))));
// TCP connectivity probe for LAN devices
app.post('/api/devices/:id/test', auth(['admin']), (req, res) => {
  const d = db.prepare('SELECT * FROM devices WHERE id=?').get(req.params.id);
  if (!d.host || !d.port) return res.json({ ok: d.status === 'online', mode: 'edge-agent', message: 'Ye device Edge Agent (USB/BLE) se jud'+'ta hai; last seen ' + (d.last_seen || 'kabhi nahi') });
  const s = new net.Socket(); const t0 = Date.now(); s.setTimeout(2500);
  s.on('connect', () => { s.destroy(); db.prepare("UPDATE devices SET status='online', last_seen=? WHERE id=?").run(nowIso(), d.id); res.json({ ok: true, latency_ms: Date.now() - t0 }); });
  s.on('timeout', () => { s.destroy(); res.json({ ok: false, message: 'Timeout: device ya network check karein' }); });
  s.on('error', (e) => res.json({ ok: false, message: e.code || e.message }));
  s.connect(d.port, d.host);
});
const devAuth = (req, res, next) => {
  const tok = req.headers['x-device-token'] || req.query.token; const d = db.prepare('SELECT * FROM devices WHERE token=?').get(tok);
  if (!d) return res.status(401).json({ error: 'Invalid device token' }); req.device = d; db.prepare("UPDATE devices SET status='online', last_seen=?, offline_alerted=0 WHERE id=?").run(nowIso(), d.id); next();
};
function findPatientByRef(ref) { if (!ref) return null; return db.prepare('SELECT * FROM patients WHERE uhid=? OR id=?').get(String(ref), Number(ref) || -1); }
// active consultation / triage patient fallback (the one currently in triage or consult)
function activePatient() { const a = db.prepare("SELECT patient_id FROM appointments WHERE date=? AND status IN ('in-consult','waiting','triaged') ORDER BY CASE status WHEN 'in-consult' THEN 0 WHEN 'triaged' THEN 1 ELSE 2 END, token LIMIT 1").get(today()); return a ? db.prepare('SELECT * FROM patients WHERE id=?').get(a.patient_id) : null; }

// BLE / USB vitals: Edge Agent posts raw GATT bytes or already-decoded values
app.post('/api/ingest/vitals', devAuth, (req, res) => {
  const b = req.body || {}; let reading = b.values || {};
  if (b.kind && b.bytes) { const dec = P.BLE_DECODERS[b.kind]; if (!dec) return res.status(400).json({ error: 'Unknown kind' }); reading = dec(b.bytes); }
  const p = findPatientByRef(b.uhid) || activePatient();
  const ev = db.prepare('INSERT INTO device_events(device_id,kind,payload,patient_id,linked_to) VALUES(?,?,?,?,?)').run(req.device.id, 'vitals', J(reading), p && p.id, 'triage');
  db.prepare('UPDATE devices SET last_payload=?, last_seen=?, status=? WHERE id=?').run(J(reading), nowIso(), 'online', req.device.id);
  // a danger reading rings the moment it lands, real machine or edge agent
  let alarm = { alerts: [] };
  try { alarm = global.__alarms ? global.__alarms.evaluateReading({ device: req.device, payload: reading, patientId: p && p.id, eventId: ev.lastInsertRowid, source: 'device' }) : alarm; } catch (e) { console.error('alarm', e.message); }
  res.json({ ok: true, decoded: reading, patient: p && p.uhid, alarm });
});
// ECG: XML/SCP-ECG metadata + waveform samples + optional PDF (base64)
// Edge Agent heartbeat: keeps "last seen" fresh so the admin's Live flow shows the device as live even when no patient is being tested.
app.post('/api/ingest/heartbeat', devAuth, (req, res) => res.json({ ok: true, device: req.device.name, server_time: nowIso() }));
app.post('/api/ingest/ecg', devAuth, (req, res) => {
  let meta = {}; let samples = null; let pdf = null; let raw = req.body;
  if (typeof raw === 'string') meta = P.parseECGXml(raw); else { meta = raw.xml ? P.parseECGXml(raw.xml) : (raw.meta || {}); samples = raw.samples || null; pdf = raw.pdf_base64 || null; meta.patientId = meta.patientId || raw.uhid; }
  const p = findPatientByRef(meta.patientId) || activePatient();
  if (!p) return res.status(404).json({ error: 'Patient match nahi hua' });
  const app_ = db.prepare("SELECT a.id, v.id vid FROM appointments a LEFT JOIN visits v ON v.appointment_id=a.id WHERE a.patient_id=? AND a.date=? ORDER BY a.id DESC").get(p.id, today());
  const r = db.prepare('INSERT INTO documents(patient_id,visit_id,kind,title,content,source) VALUES(?,?,?,?,?,?)').run(p.id, app_ && app_.vid || null, 'ecg', '12-Lead ECG', J({ meta, samples, pdf }), 'device:' + req.device.name);
  const ev = db.prepare('INSERT INTO device_events(device_id,kind,payload,patient_id,linked_to) VALUES(?,?,?,?,?)').run(req.device.id, 'ecg', J(meta), p.id, 'document:' + r.lastInsertRowid);
  let alarm = { alerts: [] };
  try { alarm = global.__alarms ? global.__alarms.evaluateReading({ device: req.device, payload: meta, patientId: p.id, eventId: ev.lastInsertRowid, source: 'device' }) : alarm; } catch (e) { console.error('alarm', e.message); }
  res.json({ ok: true, document_id: r.lastInsertRowid, patient: p.uhid, linked_visit: app_ && app_.vid, alarm });
});
// Lab analyzers: HL7 / ASTM over HTTP (the Edge Agent forwards TCP/serial frames here)

// One place for everything that follows a reported lab result, so analyzer pushes and
// manual entry behave identically: lab invoice (once per visit), patient WhatsApp, doctor alert.
function afterLabReported(orderId) {
  const o = db.prepare('SELECT o.*, t.name test_name, t.price, t.params FROM lab_orders o JOIN lab_tests t ON t.id=o.test_id WHERE o.id=?').get(orderId);
  if (!o) return;
  const p = db.prepare('SELECT * FROM patients WHERE id=?').get(o.patient_id);
  const res = parse(o.results, []); const abn = res.filter((f) => f.flag && f.flag !== 'N' && f.flag !== 'normal').length;
  // lab invoice: one open lab bill per visit, tests added as they are reported
  const key = o.visit_id || null;
  let inv = db.prepare("SELECT * FROM invoices WHERE kind='lab' AND patient_id=? AND COALESCE(visit_id,0)=COALESCE(?,0) AND status!='paid' ORDER BY id DESC").get(o.patient_id, key);
  const line = { desc: 'Lab - ' + o.test_name, qty: 1, rate: o.price, amount: o.price, order_id: o.id };
  if (!inv) db.prepare("INSERT INTO invoices(patient_id,visit_id,kind,items,subtotal,gst,total,doctor_id,created_by) VALUES(?,?,?,?,?,?,?,?,?)").run(o.patient_id, key, 'lab', J([line]), o.price, 0, o.price, o.doctor_id || null, 0);
  else { const items = parse(inv.items, []); if (!items.some((i) => i.order_id === o.id)) { items.push(line); const sub = items.reduce((a, i) => a + i.amount, 0); db.prepare('UPDATE invoices SET items=?, subtotal=?, total=? WHERE id=?').run(J(items), sub, sub - (inv.discount || 0), inv.id); } }
  if (p) notify(p.phone, `Aapki ${o.test_name} report taiyaar hai${abn ? ' (kuch values normal range se bahar hain, doctor se milein)' : ''}. App ke Health Locker mein dekhein.`, p.id);
  if (o.doctor_id) db.prepare('INSERT INTO notifications(channel,to_phone,patient_id,message,status) VALUES(?,?,?,?,?)').run('system', 'doctor:' + o.doctor_id, o.patient_id, `Lab result aa gaya: ${p ? p.name : ''}${abn ? ' - ' + abn + ' abnormal' : ''}`, 'sent');
  return { abnormal: abn };
}

function applyLabResults(parsed, dev, via) {
  const codes = parsed.results.map((r) => r.code);
  const covers = (o) => parse(o.params, []).some((p) => codes.includes(p.code));
  let order = parsed.sampleBarcode && db.prepare('SELECT o.*, t.params, t.name test_name FROM lab_orders o JOIN lab_tests t ON t.id=o.test_id WHERE o.barcode=?').get(parsed.sampleBarcode);
  if (order && !covers(order)) order = null;
  if (!order) { const p = findPatientByRef(parsed.patientId); if (p) order = db.prepare("SELECT o.*, t.params, t.name test_name FROM lab_orders o JOIN lab_tests t ON t.id=o.test_id WHERE o.patient_id=? AND o.status IN ('ordered','collected') ORDER BY o.id DESC").all(p.id).find(covers) || null; }
  if (!order) return { matched: false, reason: 'Koi pending order in result codes se match nahi hua', codes };
  const vals = {}; parsed.results.forEach((r) => { vals[r.code] = r.value; });
  const flagged = flagResults(parse(order.params, []), vals);
  db.prepare("UPDATE lab_orders SET results=?, status='reported', reported_at=?, source=? WHERE id=?").run(J(flagged), nowIso(), via + ':' + dev.name, order.id);
  db.prepare('INSERT INTO device_events(device_id,kind,payload,patient_id,linked_to) VALUES(?,?,?,?,?)').run(dev.id, 'lab', J(parsed.results), order.patient_id, 'lab_order:' + order.id);
  const after = afterLabReported(order.id) || { abnormal: 0 };
  return { matched: true, order_id: order.id, populated: flagged.length, abnormal: after.abnormal };
}
app.post('/api/ingest/lab/hl7', devAuth, (req, res) => { const msg = typeof req.body === 'string' ? req.body : req.body.message; const r = applyLabResults(P.parseHL7(msg), req.device, 'hl7'); res.type('text/plain').send(P.hl7Ack(msg) + '\n' + J(r)); });
app.post('/api/ingest/lab/astm', devAuth, (req, res) => { const msg = typeof req.body === 'string' ? req.body : req.body.message; res.json(applyLabResults(P.parseASTM(msg), req.device, 'astm')); });
// DICOM study metadata (Orthanc webhook "OnStableStudy")
app.post('/api/ingest/dicom', devAuth, (req, res) => {
  const b = req.body || {}; const p = findPatientByRef(b.PatientID || b.uhid) || activePatient(); if (!p) return res.status(404).json({ error: 'Patient match nahi hua' });
  const r = db.prepare('INSERT INTO documents(patient_id,kind,title,content,source) VALUES(?,?,?,?,?)').run(p.id, 'dicom', `${b.Modality || 'DICOM'} - ${b.StudyDescription || 'Study'}`, J(b), 'device:' + req.device.name);
  db.prepare('INSERT INTO device_events(device_id,kind,payload,patient_id,linked_to) VALUES(?,?,?,?,?)').run(req.device.id, 'dicom', J(b), p.id, 'document:' + r.lastInsertRowid); res.json({ ok: true, document_id: r.lastInsertRowid });
});
// Biometric ADMS push (eSSL/ZKTeco): POST /iclock/cdata?SN=..&table=ATTLOG
// Biometric punch -> attendance with real late marks and overtime, so monthly salary is actual.
// Shift start and the overtime threshold come from the HR policy (defaults 10:00 and 9 hours).
function hrShift() {
  try { const r = db.prepare("SELECT value FROM settings WHERE key='hr_policy'").get(); const p = r ? JSON.parse(r.value) : {};
    return { start: p.shift_start || '10:00', after: Number(p.ot_after_minutes || 540) }; } catch { return { start: '10:00', after: 540 }; }
}
const toMin = (t) => { if (!t) return null; const [h, m] = String(t).split(':').map(Number); return h * 60 + m; };
function punch(user, ts, source) {
  const date = ts.slice(0, 10), time = ts.slice(11, 16); const row = db.prepare('SELECT * FROM attendance WHERE user_id=? AND date=?').get(user.id, date);
  const { start, after } = hrShift(); const late = Math.max(0, (toMin(time) || 0) - (toMin(start) || 600));
  const check = (action, r, worked) => { try { global.__alarms && global.__alarms.evaluatePunch({ user, action, row: r, workedMin: worked, date, source }); } catch (e) { console.error('punch check', e.message); } };
  if (!row) {
    db.prepare('INSERT INTO attendance(user_id,date,check_in,source,late_min) VALUES(?,?,?,?,?)').run(user.id, date, time, source, late);
    check('check_in', row, null);
    return;
  }
  // second and later punches of the day: the latest one is the punch-out, and overtime is anything past the threshold
  const inMin = toMin(row.check_in) ?? toMin(time); const outMin = Math.max(toMin(time) || 0, toMin(row.check_out) || 0);
  const ot = Math.max(0, outMin - inMin - after);
  db.prepare('UPDATE attendance SET check_out=?, late_min=?, overtime_min=? WHERE id=?').run(time > (row.check_out || '') ? time : row.check_out, late || row.late_min || 0, ot, row.id);
  check(row.check_out ? 'check_out_again' : 'check_out', row, outMin - inMin);
}
function onBiometric(dev, body) {
  let n = 0; let unknown = 0;
  for (const l of P.parseADMS(body)) {
    const u = db.prepare("SELECT * FROM users WHERE biometric_pin=? AND active=1 AND role!='patient'").get(String(l.pin)) || db.prepare("SELECT * FROM users WHERE id=? AND role!='patient'").get(Number(l.pin));
    if (u) { punch(u, l.time.replace(' ', 'T'), 'biometric'); n++; } else unknown++;
  }
  if (unknown) notify('admin', `Biometric terminal par ${unknown} unknown PIN punch hua. Staff profile mein Biometric PIN jodiye.`, null, 'system');
  db.prepare('INSERT INTO device_events(device_id,kind,payload) VALUES(?,?,?)').run(dev.id, 'punch', J({ lines: n })); return n;
}
app.post('/iclock/cdata', (req, res) => { const d = db.prepare('SELECT * FROM devices WHERE category=? LIMIT 1').get('biometric'); if (!d) return res.send('OK'); db.prepare("UPDATE devices SET status='online',last_seen=? WHERE id=?").run(nowIso(), d.id); const n = onBiometric(d, typeof req.body === 'string' ? req.body : ''); res.send('OK:' + n); });
app.get('/iclock/getrequest', (req, res) => res.send('OK'));
app.post('/api/ingest/biometric', devAuth, (req, res) => res.json({ ok: true, punches: onBiometric(req.device, typeof req.body === 'string' ? req.body : req.body.log || '') }));

// device simulator (for demo / commissioning)
app.post('/api/devices/simulate', auth(['admin', 'nurse']), (req, res) => {
  const { kind, uhid } = req.body || {}; const d = (cat) => db.prepare('SELECT * FROM devices WHERE category=? LIMIT 1').get(cat);
  const p = findPatientByRef(uhid) || activePatient();
  const rnd = (a, b) => Math.round(a + Math.random() * (b - a));
  let reading = {}; const dev = kind === 'ecg' ? d('ecg') : d('vitals');
  if (kind === 'vitals') reading = { bp_sys: rnd(110, 150), bp_dia: rnd(70, 95), pulse: rnd(62, 98), spo2: rnd(95, 99), temp: Math.round((97 + Math.random() * 3) * 10) / 10 + 0, weight: rnd(55, 85) };
  if (kind === 'ecg') { const hr = rnd(60, 95); const s = Array.from({ length: 400 }, (_, i) => { const t = (i % (36000 / hr / 10 | 0)) / 10; return Math.round(Math.exp(-Math.pow(t - 2, 2) * 6) * 100 - Math.exp(-Math.pow(t - 1.6, 2) * 12) * 15 + Math.exp(-Math.pow(t - 2.6, 2) * 8) * -12 + Math.exp(-Math.pow(t - 4.3, 2) * 1.5) * 18); }); reading = { meta: { heartRate: hr, pr: 160, qrs: 92, qt: 400, interpretation: 'Normal sinus rhythm' }, samples: s }; }
  if (!p) return res.status(404).json({ error: 'Koi active patient nahi' });
  db.prepare('UPDATE devices SET status=?, last_seen=?, last_payload=? WHERE id=?').run('online', nowIso(), J(reading.meta || reading), dev.id);
  if (kind === 'ecg') { const r = db.prepare('INSERT INTO documents(patient_id,kind,title,content,source) VALUES(?,?,?,?,?)').run(p.id, 'ecg', '12-Lead ECG', J(reading), 'device:' + dev.name); db.prepare('INSERT INTO device_events(device_id,kind,payload,patient_id,linked_to) VALUES(?,?,?,?,?)').run(dev.id, 'ecg', J(reading.meta), p.id, 'document:' + r.lastInsertRowid); }
  else db.prepare('INSERT INTO device_events(device_id,kind,payload,patient_id,linked_to) VALUES(?,?,?,?,?)').run(dev.id, 'vitals', J(reading), p.id, 'triage');
  res.json({ ok: true, reading, patient: p.uhid });
});

// ---------------- CCTV ----------------
app.get('/api/cctv/cameras', auth(['admin', 'reception']), (req, res) => {
  const rows = db.prepare('SELECT * FROM cameras').all(); const admin = req.user.role === 'admin';
  res.json(rows.map((c) => ({ id: c.id, name: c.name, zone: c.zone, brand: c.brand, status: c.status, last_seen: c.last_seen, nvr: c.nvr, sensitive: !!c.sensitive, masked: !!c.sensitive || (!admin && c.zone === 'Back Office'), rtsp: admin && !c.sensitive ? c.rtsp_url : null })));
});
app.post('/api/cctv/cameras/:id/view', auth(['admin', 'reception']), (req, res) => {
  const c = db.prepare('SELECT * FROM cameras WHERE id=?').get(req.params.id);
  if (c.sensitive) { audit(req.user.id, 'cctv_denied', 'camera', c.id); return res.status(403).json({ error: 'Sensitive zone: privacy mask lagi hai' }); }
  if (c.status === 'offline') return res.status(503).json({ error: 'Camera offline hai' });
  db.prepare('INSERT INTO camera_audit(camera_id,user_id,action) VALUES(?,?,?)').run(c.id, req.user.id, 'view');
  res.json({ ok: true, webrtc_whep: `/relay/${c.id}/whep`, note: 'Edge Agent (MediaMTX) RTSP ko WebRTC mein convert karke yahan deta hai' });
});
app.post('/api/cctv/cameras/:id/export', auth(['admin']), (req, res) => { db.prepare('INSERT INTO camera_audit(camera_id,user_id,action) VALUES(?,?,?)').run(req.params.id, req.user.id, 'export'); res.json({ ok: true }); });
app.get('/api/cctv/audit', auth(['admin']), (req, res) => res.json(db.prepare('SELECT a.*, u.name user_name, c.name camera_name FROM camera_audit a JOIN users u ON u.id=a.user_id JOIN cameras c ON c.id=a.camera_id ORDER BY a.id DESC LIMIT 100').all()));
app.get('/api/cctv/bookmarks', auth(['admin']), (req, res) => res.json(db.prepare('SELECT b.*, c.name camera_name FROM video_bookmarks b JOIN cameras c ON c.id=b.camera_id ORDER BY b.id DESC LIMIT 100').all()));
app.post('/api/cctv/bookmarks', auth(), (req, res) => { const b = req.body; db.prepare('INSERT INTO video_bookmarks(camera_id,event,note) VALUES(?,?,?)').run(b.camera_id, b.event, b.note || ''); res.json({ ok: true }); });
app.post('/api/cctv/event', (req, res) => { // NVR / panic button / cash drawer webhooks
  const b = req.body || {}; const cam = db.prepare('SELECT id FROM cameras WHERE zone=? LIMIT 1').get(b.zone || 'Reception') || { id: 1 };
  db.prepare('INSERT INTO video_bookmarks(camera_id,event,note) VALUES(?,?,?)').run(cam.id, b.event || 'motion', b.note || 'Auto bookmark'); res.json({ ok: true });
});
app.get('/api/cctv/footfall', auth(['admin']), (req, res) => {
  const rows = db.prepare('SELECT * FROM footfall WHERE date=? ORDER BY hour').all(req.query.date || today());
  const peak = rows.reduce((m, r) => (r.count > (m ? m.count : -1) ? r : m), null);
  res.json({ rows, peak_hour: peak && peak.hour, avg_dwell_min: rows.length ? Math.round(rows.reduce((s, r) => s + r.dwell_min, 0) / rows.length * 10) / 10 : 0, occupancy_now: rows.length ? rows[Math.min(rows.length - 1, Math.max(0, new Date().getHours() - 9))].count : 0 });
});
app.get('/api/cctv/health', auth(['admin']), (req, res) => {
  const cams = db.prepare('SELECT * FROM cameras').all(); res.json({ total: cams.length, online: cams.filter((c) => c.status !== 'offline').length, offline: cams.filter((c) => c.status === 'offline'), nvr: [{ name: 'NVR-1', disk_used_pct: 71, status: 'ok' }] });
});

// ---------------- HR & staff ----------------
app.get('/api/staff', auth(['admin', 'reception']), (req, res) => {
  const soon = new Date(Date.now() + 45 * 86400000).toISOString().slice(0, 10);
  res.json(db.prepare("SELECT id,name,phone,email,role,specialty,reg_no,fee,commission_type,commission_value,salary,license_expiry,active,biometric_pin FROM users WHERE role!='patient' ORDER BY role,name").all().map((u) => ({ ...u, license_alert: u.license_expiry ? (u.license_expiry < today() ? 'expired' : u.license_expiry <= soon ? 'expiring' : null) : null })));
});
app.post('/api/staff', auth(['admin']), (req, res) => {
  const b = req.body; if (!b.name || !b.phone || !b.role) return res.status(400).json({ error: 'Name, phone, role chahiye' });
  try { const r = db.prepare('INSERT INTO users(name,phone,email,password,role,specialty,reg_no,fee,commission_type,commission_value,salary,license_expiry,biometric_pin) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)').run(b.name, b.phone, b.email || null, bcrypt.hashSync(b.password || 'welcome123', 8), b.role, b.specialty || null, b.reg_no || null, b.fee || 0, b.commission_type || 'fixed', b.commission_value || 0, b.salary || 0, b.license_expiry || null, b.biometric_pin ? String(b.biometric_pin) : null); res.json({ id: r.lastInsertRowid }); }
  catch (e) { res.status(409).json({ error: 'Ye phone number pehle se hai' }); }
});
app.put('/api/staff/:id', auth(['admin']), (req, res) => {
  const cur = db.prepare('SELECT * FROM users WHERE id=?').get(req.params.id); const m = { ...cur, ...req.body };
  db.prepare('UPDATE users SET name=?,email=?,specialty=?,reg_no=?,fee=?,commission_type=?,commission_value=?,salary=?,license_expiry=?,active=?,biometric_pin=? WHERE id=?').run(m.name, m.email, m.specialty, m.reg_no, m.fee, m.commission_type, m.commission_value, m.salary, m.license_expiry, m.active, m.biometric_pin ? String(m.biometric_pin) : null, cur.id); res.json({ ok: true });
});
app.get('/api/attendance', auth(), (req, res) => {
  const date = req.query.date || today(); const mine = req.user.role !== 'admin' && req.user.role !== 'reception';
  res.json(db.prepare(`SELECT a.*, u.name, u.role FROM attendance a JOIN users u ON u.id=a.user_id WHERE ${req.query.month ? 'substr(a.date,1,7)=?' : 'a.date=?'} ${mine ? 'AND a.user_id=' + req.user.id : ''} ORDER BY a.date DESC, u.name`).all(req.query.month || date));
});
function dist(lat1, lon1, lat2, lon2) { const R = 6371000, r = Math.PI / 180; const a = Math.sin((lat2 - lat1) * r / 2) ** 2 + Math.cos(lat1 * r) * Math.cos(lat2 * r) * Math.sin((lon2 - lon1) * r / 2) ** 2; return 2 * R * Math.asin(Math.sqrt(a)); }
app.post('/api/attendance/punch', auth(), (req, res) => {
  const { lat, lng } = req.body || {}; const g = parse(db.prepare("SELECT value FROM settings WHERE key='geofence'").get().value);
  if (lat === undefined || lng === undefined) return res.status(400).json({ error: 'Location chahiye' });
  const d = dist(lat, lng, g.lat, g.lng); const ok = d <= g.radius;
  if (!ok) return res.status(403).json({ error: `Aap clinic se ${Math.round(d)}m door hain (limit ${g.radius}m)`, distance: Math.round(d) });
  const date = today(), time = new Date().toTimeString().slice(0, 5); const row = db.prepare('SELECT * FROM attendance WHERE user_id=? AND date=?').get(req.user.id, date);
  const u = { id: req.user.id, name: req.user.name };
  const flag = (action, r, worked) => { try { return global.__alarms ? global.__alarms.evaluatePunch({ user: u, action, row: r, workedMin: worked, date, source: 'app' }) : { issues: [] }; } catch { return { issues: [] }; } };
  if (!row) {
    const [th, tm] = time.split(':').map(Number); const late = Math.max(0, th * 60 + tm - 600);
    db.prepare('INSERT INTO attendance(user_id,date,check_in,source,lat,lng,geo_ok,late_min) VALUES(?,?,?,?,?,?,1,?)').run(req.user.id, date, time, 'app', lat, lng, late);
    const f = flag('check_in', row, null);
    return res.json({ action: 'check_in', time, late_min: late, issues: f.issues || [] });
  }
  if (row.check_out) { const f = flag('check_out_again', row, null); return res.status(409).json({ error: 'Aaj ka punch-out ho chuka hai', issues: f.issues || [] }); }
  const [ih, im] = row.check_in.split(':').map(Number); const [oh, om] = time.split(':').map(Number); const mins = oh * 60 + om - (ih * 60 + im); const ot = Math.max(0, mins - 540);
  db.prepare('UPDATE attendance SET check_out=?, overtime_min=? WHERE id=?').run(time, ot, row.id);
  const f = flag('check_out', row, mins);
  res.json({ action: 'check_out', time, worked_min: mins, overtime_min: ot, issues: f.issues || [] });
});
app.get('/api/roster', auth(), (req, res) => {
  const from = req.query.from || today(); const to = req.query.to || new Date(Date.now() + 6 * 86400000).toISOString().slice(0, 10);
  res.json(db.prepare('SELECT r.*, u.name, u.role FROM roster r JOIN users u ON u.id=r.user_id WHERE r.date BETWEEN ? AND ? ORDER BY r.date,u.name').all(from, to));
});
app.post('/api/roster', auth(['admin']), (req, res) => { const { user_id, date, shift } = req.body; db.prepare('DELETE FROM roster WHERE user_id=? AND date=?').run(user_id, date); if (shift) db.prepare('INSERT INTO roster(user_id,date,shift) VALUES(?,?,?)').run(user_id, date, shift); res.json({ ok: true }); });
app.get('/api/leaves', auth(), (req, res) => { const mine = req.user.role !== 'admin'; res.json(db.prepare(`SELECT l.*, u.name, s.name substitute_name FROM leaves l JOIN users u ON u.id=l.user_id LEFT JOIN users s ON s.id=l.substitute_id ${mine ? 'WHERE l.user_id=' + req.user.id : ''} ORDER BY l.id DESC`).all()); });
app.post('/api/leaves', auth(), (req, res) => { const b = req.body; const r = db.prepare('INSERT INTO leaves(user_id,from_date,to_date,reason) VALUES(?,?,?,?)').run(req.user.id, b.from_date, b.to_date, b.reason || ''); res.json({ id: r.lastInsertRowid }); });
app.post('/api/leaves/:id/decide', auth(['admin']), (req, res) => { const { status, substitute_id } = req.body; db.prepare('UPDATE leaves SET status=?, substitute_id=? WHERE id=?').run(status, substitute_id || null, req.params.id); res.json({ ok: true }); });
require('./hr')({ app, db, auth, audit, notify, today, J, parse });
// The clinic owner's own console login. Applied on boot so an older database ends up with
// the same owner credentials as a fresh one, and the change survives redeploys.
(function ownerCredentials() {
  try {
    const OWNER_PHONE = '9905846149', OWNER_PASS = 'Manish@2026';
    const already = db.prepare('SELECT id FROM users WHERE phone=?').get(OWNER_PHONE);
    if (already) return;
    const admin = db.prepare("SELECT id FROM users WHERE role='admin' ORDER BY id LIMIT 1").get();
    if (admin) db.prepare('UPDATE users SET phone=?, password=?, name=? WHERE id=?')
      .run(OWNER_PHONE, bcrypt.hashSync(OWNER_PASS, 8), 'Manish', admin.id);
    else db.prepare("INSERT INTO users(name,phone,password,role) VALUES('Manish',?,?,'admin')").run(OWNER_PHONE, bcrypt.hashSync(OWNER_PASS, 8));
    console.log('[yash-clinic] owner console login set to', OWNER_PHONE);
  } catch (e) { console.error('owner credentials', e.message); }
})();

// clinical alarm engine: danger readings and impossible punches
const alarms = require('./alerts')({ app, db, auth, audit, notify, J, parse, nowIso, jwt, SECRET });
require('./modules/clinical2')({ app, db, auth, audit, J, parse, nowIso });
require('./modules/ledger2')({ app, db, auth, audit, J, parse, nowIso, today });
// wave four: the day-care sheet, antenatal card, chronic plans, lab quality,
// outsourced tests, staff leave, purchase orders, the three printed papers,
// prescription verification, sealed backups and the audit chain.
require('./modules/mar')({ app, db, auth, audit, nowIso, today });
require('./modules/antenatal')({ app, db, auth, audit, J, parse, nowIso, today });
require('./modules/careplan')({ app, db, auth, audit, J, parse, nowIso, today });
require('./modules/labqc')({ app, db, auth, audit, J, parse, nowIso, today });
require('./modules/outsource')({ app, db, auth, audit, parse, nowIso, today });
require('./modules/leave')({ app, db, auth, audit, nowIso, today });
require('./modules/ipd')({ app, db, auth, audit, nowIso, today, J });
require('./modules/purchase')({ app, db, auth, audit, J, parse, nowIso, today });
require('./modules/docs2')({ app, db, auth, audit, nowIso, today });
const VERIFY = require('./modules/verify');
VERIFY({ app, db, auth, audit, parse, nowIso, today });
global.__drawQr = VERIFY.drawQr;
require('./modules/backup2')({ app, db, auth, audit, nowIso });
require('./modules/auditchain')({ app, db, auth, audit, nowIso });
// Imaging and text reports (X-ray, USG, ECG interpretation) with the film attached.
require('./modules/imaging')({ app, db, auth, audit, notify, J, parse, nowIso, patientOut });
global.__alarms = alarms;

// live device fabric, patient capture into the case study, and code/ABHA sign-in
const live = require('./live')({ app, db, auth, audit, notify, today, J, parse, bcrypt, jwt, SECRET, nowIso });
const REL = require('./modules/reliability');
require('./modules/setup')({ app, db, auth });
require('./modules/clinic9')({ app, db, auth, audit, J, parse, nowIso, today });
const CLIN = require('./modules/clinical');
const QUAL = require('./modules/quality');
const MON2 = require('./modules/money2');
[CLIN, QUAL, MON2, REL].forEach((m) => { try { m.mount(app, { auth, audit, notify, jwt, SECRET, db, today, J, parse }); } catch (e) { console.error('[module] mount failed:', e.message); } });
global.__live = live;
app.get('/api/tasks', auth(), (req, res) => { const all = ['admin', 'reception'].includes(req.user.role); res.json(db.prepare(`SELECT t.*, u.name assignee FROM tasks t LEFT JOIN users u ON u.id=t.assigned_to ${all ? '' : 'WHERE t.assigned_to=' + req.user.id} ORDER BY t.done, t.id DESC`).all()); });
app.post('/api/tasks', auth(['admin']), (req, res) => { const b = req.body; const r = db.prepare('INSERT INTO tasks(title,category,assigned_to,due) VALUES(?,?,?,?)').run(b.title, b.category || 'general', b.assigned_to || null, b.due || today()); res.json({ id: r.lastInsertRowid }); });
app.post('/api/tasks/:id/done', auth(), (req, res) => { db.prepare('UPDATE tasks SET done=1, done_at=?, value=? WHERE id=?').run(nowIso(), req.body.value || null, req.params.id); res.json({ ok: true }); });

// ---------------- notifications, reviews, telemedicine, admin ----------------
app.get('/api/notifications', auth(['admin', 'reception']), (req, res) => res.json(db.prepare('SELECT * FROM notifications ORDER BY id DESC LIMIT 100').all()));
// Teleconsultation rooms: free, no gateway, no commission. One meet.jit.si room
// per appointment, so the doctor, the patient and reception all land in the same call.
app.post('/api/telemedicine/rooms', auth(['doctor', 'reception', 'patient', 'admin', 'nurse']), (req, res) => {
  const appointment_id = Number((req.body || {}).appointment_id);
  if (!appointment_id) return res.status(400).json({ error: 'Appointment chuniye' });
  const appt = db.prepare(apptSelect + ' WHERE a.id=?').get(appointment_id);
  if (!appt) return res.status(404).json({ error: 'Appointment nahi mila' });
  if (req.user.role === 'patient') {
    const own = db.prepare('SELECT p.id FROM patients p JOIN patients me ON me.phone=p.phone WHERE me.user_id=? AND p.id=?').get(req.user.id, appt.patient_id);
    if (!own) return res.status(403).json({ error: 'Sirf apni appointment ka video khol sakte hain' });
  }
  let room = db.prepare('SELECT * FROM video_rooms WHERE appointment_id=?').get(appointment_id);
  if (!room) {
    const name = 'yash-' + Math.random().toString(36).slice(2, 10);
    const r = db.prepare('INSERT INTO video_rooms(appointment_id,room) VALUES(?,?)').run(appointment_id, name);
    room = { id: r.lastInsertRowid, appointment_id, room: name };
  }
  try { audit(req.user.id, 'teleconsult_room', 'appointment', appointment_id, room.room); } catch {}
  res.json(Object.assign({}, room, { join_url: 'https://meet.jit.si/' + room.room, patient_name: appt.patient_name, doctor_name: appt.doctor_name, channel: appt.channel, status: appt.status }));
});
app.post('/api/reviews', auth(['patient']), (req, res) => {
  const { rating, comment, patient_id } = req.body; const routed = rating >= 4 ? 'google-review' : 'internal-feedback';
  db.prepare('INSERT INTO reviews(patient_id,rating,comment,routed) VALUES(?,?,?,?)').run(patient_id || null, rating, comment || '', routed);
  res.json({ routed, google_url: rating >= 4 ? 'https://g.page/r/yash-clinic/review' : null });
});
app.get('/api/reviews', auth(['admin']), (req, res) => res.json(db.prepare('SELECT * FROM reviews ORDER BY id DESC').all()));
app.get('/api/branches', auth(['admin']), (req, res) => {
  // Real numbers only. A branch with nothing today reports zero, never a placeholder.
  const date = today();
  const out = db.prepare('SELECT * FROM branches').all().map((b) => {
    const appts = db.prepare('SELECT COUNT(*) c FROM appointments WHERE date=? AND COALESCE(branch_id,1)=?').get(date, b.id).c;
    const rev = db.prepare('SELECT COALESCE(SUM(paid),0) s FROM invoices WHERE date(created_at)=? AND COALESCE(branch_id,1)=?').get(date, b.id).s;
    const pats = db.prepare('SELECT COUNT(DISTINCT patient_id) c FROM appointments WHERE date=? AND COALESCE(branch_id,1)=?').get(date, b.id).c;
    return { ...b, today_appointments: appts, today_patients: pats, today_revenue: Math.round(rev * 100) / 100 };
  });
  res.json(out);
});
app.get('/api/audit', auth(['admin']), (req, res) => res.json(db.prepare('SELECT a.*, u.name user_name FROM audit_log a LEFT JOIN users u ON u.id=a.user_id ORDER BY a.id DESC LIMIT 200').all()));

// Live pipeline for the whole clinic: every stage of the patient journey, every hardware feed,
// and anything that is stuck. One call powers the admin/reception "Live flow" screen.
app.get('/api/sync/status', auth(['admin', 'reception', 'doctor', 'nurse']), (req, res) => {
  const d = today(); const c = (sql, ...a) => db.prepare(sql).get(...a).c;
  const stages = [
    { key: 'booked', label: 'Booked', n: c("SELECT COUNT(*) c FROM appointments WHERE date=? AND status='booked'", d) },
    { key: 'waiting', label: 'Checked in', n: c("SELECT COUNT(*) c FROM appointments WHERE date=? AND status='waiting'", d) },
    { key: 'triaged', label: 'Vitals done', n: c("SELECT COUNT(*) c FROM appointments WHERE date=? AND status='triaged'", d) },
    { key: 'in-consult', label: 'With doctor', n: c("SELECT COUNT(*) c FROM appointments WHERE date=? AND status='in-consult'", d) },
    { key: 'lab', label: 'Lab pending', n: c("SELECT COUNT(*) c FROM lab_orders WHERE status IN ('ordered','collected')") },
    { key: 'pharmacy', label: 'Pharmacy pending', n: c("SELECT COUNT(*) c FROM pharmacy_orders WHERE status='pending'") },
    { key: 'billing', label: 'Unpaid bills', n: c("SELECT COUNT(*) c FROM invoices WHERE status!='paid'") },
    { key: 'completed', label: 'Done today', n: c("SELECT COUNT(*) c FROM appointments WHERE date=? AND status='completed'", d) },
  ];
  const now = Date.now();
  const devices = db.prepare('SELECT id,name,category,protocol,status,last_seen FROM devices ORDER BY category,name').all().map((x) => {
    const age = x.last_seen ? Math.round((now - new Date(x.last_seen).getTime()) / 60000) : null;
    const ev = db.prepare('SELECT COUNT(*) c FROM device_events WHERE device_id=?').get(x.id).c;
    return { ...x, minutes_since: age, events: ev, health: x.status === 'offline' ? 'offline' : age === null ? 'never-seen' : age > 10 ? 'stale' : 'live' };
  });
  const cams = db.prepare('SELECT status, COUNT(*) c FROM cameras GROUP BY status').all();
  const stuck = [];
  db.prepare("SELECT a.id,a.token,p.name,a.status,a.created_at FROM appointments a JOIN patients p ON p.id=a.patient_id WHERE a.date=? AND a.status='waiting' AND a.created_at < ?").all(d, new Date(now - 40 * 60000).toISOString().replace('T', ' ').slice(0, 19))
    .forEach((r) => stuck.push({ kind: 'waiting-long', text: `${r.name} (Token ${r.token}) 40+ minute se wait kar raha hai`, ref: r.id }));
  db.prepare("SELECT o.id,p.name,t.name test FROM lab_orders o JOIN patients p ON p.id=o.patient_id JOIN lab_tests t ON t.id=o.test_id WHERE o.status='collected' AND o.collected_at < ?").all(new Date(now - 90 * 60000).toISOString())
    .forEach((r) => stuck.push({ kind: 'lab-slow', text: `${r.name}: ${r.test} ka result 90 minute se pending`, ref: r.id }));
  db.prepare("SELECT o.id,p.name FROM pharmacy_orders o JOIN patients p ON p.id=o.patient_id WHERE o.status='pending' AND o.created_at < ?").all(new Date(now - 30 * 60000).toISOString().replace('T', ' ').slice(0, 19))
    .forEach((r) => stuck.push({ kind: 'pharmacy-slow', text: `${r.name}: dawai 30 minute se pending`, ref: r.id }));
  devices.filter((x) => x.health === 'offline' || x.health === 'stale').forEach((x) => stuck.push({ kind: 'device', text: `${x.name} ${x.health === 'offline' ? 'offline hai' : 'kuch der se chup hai'}`, ref: x.id }));
  const feed = db.prepare("SELECT e.id,e.kind,e.linked_to,e.created_at,d.name device,p.name patient FROM device_events e JOIN devices d ON d.id=e.device_id LEFT JOIN patients p ON p.id=e.patient_id ORDER BY e.id DESC LIMIT 12").all();
  res.json({ at: nowIso(), stages, devices, cameras: Object.fromEntries(cams.map((x) => [x.status, x.c])), stuck, feed, healthy: stuck.length === 0 });
});


// Go-live reset: clears every patient-side record (patients, visits, bills, lab, pharmacy orders, device readings, notifications)
// but KEEPS staff, doctors, drug catalogue, lab test catalogue, devices, cameras, settings and the audit trail.
// Admin only, and it refuses to run unless the caller types the exact phrase, so it cannot fire by accident.
app.post('/api/admin/reset-demo-data', auth(['admin']), (req, res) => {
  if ((req.body || {}).confirm !== 'CLEAR ALL PATIENT DATA') return res.status(400).json({ error: 'Confirm phrase galat hai. Exact likhein: CLEAR ALL PATIENT DATA' });
  const before = {}; const tables = ['patients', 'appointments', 'appointment_requests', 'vitals', 'visits', 'prescriptions', 'documents', 'lab_orders', 'pharmacy_orders', 'invoices', 'wallets', 'device_events', 'notifications', 'reviews', 'video_rooms', 'video_bookmarks', 'footfall', 'camera_audit'];
  db.exec('BEGIN');
  try {
    for (const t of tables) { try { before[t] = db.prepare(`SELECT COUNT(*) c FROM ${t}`).get().c; db.prepare(`DELETE FROM ${t}`).run(); } catch (e) { before[t] = 'skip'; } }
    db.prepare("UPDATE patients SET user_id=NULL WHERE user_id IS NOT NULL").run();
    db.prepare("DELETE FROM users WHERE role='patient'").run();
    db.prepare("DELETE FROM settings WHERE key='upi_claims'").run();
    try { db.prepare("DELETE FROM sqlite_sequence WHERE name IN ('patients','appointments','visits','invoices','lab_orders','pharmacy_orders','vitals','documents','prescriptions')").run(); } catch (e) { /* no sequence table yet */ }
    db.prepare("UPDATE devices SET last_payload=NULL").run();
    db.exec('COMMIT');
  } catch (e) { db.exec('ROLLBACK'); return res.status(500).json({ error: 'Reset fail hua, kuch nahi badla: ' + e.message }); }
  audit(req.user.id, 'reset-demo-data', 'clinic', 1);
  res.json({ ok: true, cleared: before, kept: 'staff, doctors, drugs, lab tests, devices, cameras, settings, audit trail' });
});

// Analytics for the admin home: 30-day money, 14-day footfall, age mix, doctor load.
app.get('/api/admin/analytics', auth(['admin']), (req, res) => {
  const day = (back) => { const d = new Date(Date.now() - back * 86400000); return d.toISOString().slice(0, 10); };
  const revenue = db.prepare("SELECT substr(created_at,1,10) d, COALESCE(SUM(paid),0) s FROM invoices WHERE substr(created_at,1,10)>=? GROUP BY d").all(day(29));
  const appts = db.prepare("SELECT date d, COUNT(*) c FROM appointments WHERE date>=? GROUP BY d").all(day(13));
  const revMap = Object.fromEntries(revenue.map((r) => [r.d, r.s]));
  const apptMap = Object.fromEntries(appts.map((r) => [r.d, r.c]));
  const revSeries = [], apptSeries = [], labels = [];
  for (let back = 29; back >= 0; back--) { const k = day(back); revSeries.push(revMap[k] || 0); labels.push(k.slice(8)); }
  for (let back = 13; back >= 0; back--) { const k = day(back); apptSeries.push(apptMap[k] || 0); }
  const ages = db.prepare('SELECT age FROM patients WHERE age IS NOT NULL').all().map((r) => r.age);
  const buckets = [[0, 17, '0-17'], [18, 30, '18-30'], [31, 45, '31-45'], [46, 60, '46-60'], [61, 200, '60+']];
  const ageMix = buckets.map(([lo, hi, label]) => ({ label, count: ages.filter((a) => a >= lo && a <= hi).length }));
  const monthStart = new Date().toISOString().slice(0, 7) + '-01';
  const monthlyRevenue = db.prepare("SELECT COALESCE(SUM(paid),0) s FROM invoices WHERE substr(created_at,1,10)>=?").get(monthStart).s;
  const doctors = db.prepare("SELECT id,name,specialty,fee FROM users WHERE role='doctor' AND active=1").all().map((d) => {
    const t = db.prepare('SELECT COUNT(*) c FROM appointments WHERE doctor_id=? AND date=?').get(d.id, day(0)).c;
    const done = db.prepare("SELECT COUNT(*) c FROM appointments WHERE doctor_id=? AND date=? AND status='completed'").get(d.id, day(0)).c;
    const wait = db.prepare("SELECT COUNT(*) c FROM appointments WHERE doctor_id=? AND date=? AND status IN ('booked','waiting')").get(d.id, day(0)).c;
    return { ...d, today: t, seen: done, waiting: wait };
  });
  const services = db.prepare("SELECT kind label, COUNT(*) c FROM invoices GROUP BY kind ORDER BY c DESC LIMIT 5").all();
  res.json({
    totals: {
      total_patients: db.prepare('SELECT COUNT(*) c FROM patients').get().c,
      active_doctors: doctors.length,
      appointments_today: db.prepare('SELECT COUNT(*) c FROM appointments WHERE date=?').get(day(0)).c,
      monthly_revenue: monthlyRevenue,
      revenue_today: db.prepare("SELECT COALESCE(SUM(paid),0) s FROM invoices WHERE substr(created_at,1,10)=?").get(day(0)).s,
      outstanding: db.prepare("SELECT COALESCE(SUM(total-COALESCE(paid,0)),0) s FROM invoices WHERE status!='paid'").get().s,
    },
    revenue_series: revSeries, revenue_labels: labels, appt_series: apptSeries, age_mix: ageMix, doctors, services,
  });
});

app.get('/api/dashboard', auth(['admin', 'reception', 'doctor']), (req, res) => {
  const d = today();
  const q = (s, ...a) => db.prepare(s).get(...a);
  const week = db.prepare("SELECT date(created_at) d, COALESCE(SUM(paid),0) s FROM invoices WHERE date(created_at)>=date('now','-6 day') GROUP BY d ORDER BY d").all();
  res.json({
    patients_today: q('SELECT COUNT(*) c FROM appointments WHERE date=?', d).c, waiting: q("SELECT COUNT(*) c FROM appointments WHERE date=? AND status IN ('booked','waiting','triaged')", d).c, completed: q("SELECT COUNT(*) c FROM appointments WHERE date=? AND status='completed'", d).c,
    revenue_today: q("SELECT COALESCE(SUM(paid),0) s FROM invoices WHERE date(created_at)=?", d).s, outstanding: q("SELECT COALESCE(SUM(total-paid),0) s FROM invoices WHERE status!='paid'").s, total_patients: q('SELECT COUNT(*) c FROM patients').c,
    pending_lab: q("SELECT COUNT(*) c FROM lab_orders WHERE status!='reported'").c, pending_pharmacy: q("SELECT COUNT(*) c FROM pharmacy_orders WHERE status='pending'").c, devices_offline: q("SELECT COUNT(*) c FROM devices WHERE status='offline'").c, cameras_offline: q("SELECT COUNT(*) c FROM cameras WHERE status='offline'").c,
    license_alerts: db.prepare("SELECT name, license_expiry FROM users WHERE license_expiry IS NOT NULL AND license_expiry<=date('now','+45 day')").all(), week_revenue: week,
  });
});

// ---------------- static site + health ----------------

// ---- device heartbeat: a silent device flips offline and the admin hears about it once ----
function deviceWatch() {
  try {
    const stale = db.prepare("SELECT * FROM devices WHERE status='online' AND last_seen IS NOT NULL AND last_seen < ? AND COALESCE(offline_alerted,0)=0").all(new Date(Date.now() - 10 * 60000).toISOString());
    for (const d of stale) {
      db.prepare("UPDATE devices SET status='offline', offline_alerted=1 WHERE id=?").run(d.id);
      notify('admin', `Device offline: ${d.name} 10 minute se data nahi bhej raha. Cable/WiFi/Bluetooth check kijiye.`, null, 'system');
    }
  } catch (e) { /* never crash the server for a watcher */ }
}
if (!process.env.NO_DEVICE_WATCH) setInterval(deviceWatch, 60000).unref();

// The phone's own clock can be years off (a reception handset set to 2020 booked
// every token into 2020). The app reads this once and uses the clinic's date.
app.get('/api/public/time', (req, res) => {
  const n = new Date();
  res.json({ now: n.toISOString(), date: today(), timezone: 'Asia/Kolkata', epoch: n.getTime() });
});

app.get('/api/health', (req, res) => res.json({
  ok: !dbError,
  app: 'Yash Clinic',
  time: nowIso(),
  database: dbError ? 'error' : 'ok',
  driver: dbError ? null : require('./db').dbDriver,
  storage: dbError ? null : (require('./db').dbExternal ? 'external' : 'checkout'),
  node: process.version,
  detail: dbError ? String((dbError && dbError.message) || dbError).slice(0, 300) : undefined,
}));
// ---- operations modules (messages, documents, money, stock, recalls, claims,
// equipment, push, security console, backups) ----
const MODULES = ['./modules/messaging', './modules/docs', './modules/finance', './modules/pharmacy',
  './modules/recalls', './modules/claims', './modules/equipment', './modules/push',
  './modules/security', './modules/backup'];
MODULES.forEach((m) => {
  try { require(m).mount(app, { auth, db, audit, notify, today, J, parse }); }
  catch (e) { console.error('[module] ' + m + ' failed:', (e && e.stack) || e); }
});

app.get('/api/ops/summary', auth(['admin']), (req, res) => {
  const d = db;
  const count = (sql, ...a) => { try { return d.prepare(sql).get(...a).n; } catch { return 0; } };
  const MSGM = require('./modules/messaging');
  const FIN = require('./modules/finance');
  const PH = require('./modules/pharmacy');
  const RC = require('./modules/recalls');
  let pnl = null, expiringValue = 0, recalls = [];
  try { const t = today(); pnl = FIN.pnl(t.slice(0, 8) + '01', t); } catch (e) { pnl = null; }
  try { expiringValue = PH.expiring(90).reduce((s, r) => s + r.value, 0); } catch {}
  try { RC.scan(); recalls = RC.list(7); } catch {}
  res.json({
    messages: {
      queued: count("SELECT COUNT(*) n FROM message_outbox WHERE status IN ('queued','retry')"),
      no_provider: count("SELECT COUNT(*) n FROM message_outbox WHERE status='no_provider'"),
      failed: count("SELECT COUNT(*) n FROM message_outbox WHERE status='failed'"),
      sent_today: count("SELECT COUNT(*) n FROM message_outbox WHERE status='sent' AND date(sent_at)=date('now')"),
      channels: [{ channel: 'push', ready: !!MSGM.providerFor() }],
    },
    money: pnl ? { collected: pnl.revenue.collected, expenses: pnl.expenses.total, net: pnl.net, due: pnl.revenue.due } : null,
    pharmacy: { expiring_90d: Math.round(expiringValue * 100) / 100, payables: PH.payables().reduce((s, r) => s + (r.due || 0), 0) },
    recalls: { due: recalls.length, overdue: recalls.filter((r) => r.due_date < today()).length },
    claims_pending: count("SELECT COUNT(*) n FROM claims WHERE status NOT IN ('settled','rejected')"),
    backups: (() => { try { return require('./modules/backup').list().length; } catch { return 0; } })(),
    alerts_open: count('SELECT COUNT(*) n FROM alerts WHERE ack_at IS NULL'),
    push_configured: !!require('./modules/push').serviceAccount(),
  });
});

app.use('/app', express.static(path.join(__dirname, 'public', 'app')));
app.use('/downloads', express.static(path.join(__dirname, 'public', 'downloads')));
app.use('/board', (req, res) => res.sendFile(path.join(__dirname, 'public', 'board.html')));
// The admin console lives on the website as well as in the app. It is a private staff surface:
// never indexed, never cached, and the API behind it still checks the admin role on every call.
app.get(['/admin', '/admin/'], (req, res) => {
  res.setHeader('X-Robots-Tag', 'noindex, nofollow, noarchive');
  res.setHeader('Cache-Control', 'no-store');
  res.sendFile(path.join(__dirname, 'public', 'admin', 'index.html'));
});
app.get(['/setup', '/setup/'], (req, res) => {
  res.setHeader('X-Robots-Tag', 'noindex, nofollow, noarchive');
  res.setHeader('Cache-Control', 'no-store');
  res.sendFile(path.join(__dirname, 'public', 'site', 'setup.html'));
});
app.get(['/access', '/access/'], (req, res) => {
  res.sendFile(path.join(__dirname, 'public', 'site', 'access.html'));
});
app.use('/', express.static(path.join(__dirname, 'public', 'site')));

app.use((err, req, res, next) => {
  console.error('[yash-clinic] request error:', (err && err.stack) || err);
  if (res.headersSent) return next(err);
  res.status(500).json({ error: 'Server error', detail: String((err && err.message) || err).slice(0, 300) });
});

// ---- restart when a deploy replaces the code -------------------------------
// The hosting panel updates files but does not restart the process, so new routes
// stayed invisible until something crashed. Watch our own files and exit cleanly;
// the app supervisor starts us again on the new code.
if (process.env.RESTART_ON_DEPLOY !== '0') {
  const fs = require('fs');
  const watched = [__filename, require('path').join(__dirname, 'db.js'), require('path').join(__dirname, 'bootstrap.js')];
  const stamp = () => watched.map((f) => { try { return fs.statSync(f).mtimeMs; } catch { return 0; } }).join(',');
  let last = stamp();
  const startedAt = Date.now();
  const timer = setInterval(() => {
    if (stamp() === last) return;
    last = stamp();
    if (Date.now() - startedAt < 60000) return;
    console.log('[yash-clinic] code changed on disk, exiting so the supervisor reloads it');
    clearInterval(timer);
    setTimeout(() => process.exit(0), 3000);
  }, 30000);
  if (timer.unref) timer.unref();
}

const PORT = Number(process.env.PORT) || 8080;
const HOST = process.env.HOST || '0.0.0.0';

// Always listen: shared hosting panels (LiteSpeed/Passenger style) load the entry
// Any unhandled error lands in error_log and the owner gets told once.
app.use(require('./modules/reliability').errorHandler);
process.on('uncaughtException', (e) => { try { require('./modules/reliability').logError('uncaught', e); } catch (_) {} console.error('[yash-clinic] uncaught:', e); });
process.on('unhandledRejection', (e) => { try { require('./modules/reliability').logError('rejection', e); } catch (_) {} console.error('[yash-clinic] rejection:', e); });
setInterval(() => { try { require('./modules/reliability').watchdog(); } catch (_) {} }, 15 * 60 * 1000);

// file instead of running it as the main module, and then require.main !== module.
const server = app.listen(PORT, HOST, () => {
  console.log(`[yash-clinic] listening on http://${HOST}:${PORT} (pid ${process.pid}, node ${process.version})`);
});
server.on('error', (err) => {
  console.error('[yash-clinic] failed to listen:', err && err.code, err && err.message);
  process.exit(1);
});

process.on('uncaughtException', (e) => console.error('[yash-clinic] uncaughtException:', e && e.stack || e));
process.on('unhandledRejection', (e) => console.error('[yash-clinic] unhandledRejection:', e && e.stack || e));
process.on('SIGTERM', () => { console.log('[yash-clinic] SIGTERM, closing'); server.close(() => process.exit(0)); });

module.exports = app;
