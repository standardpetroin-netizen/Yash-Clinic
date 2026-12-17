// Real message delivery (WhatsApp Cloud API / MSG91 SMS) with a durable outbox.
// Until credentials exist every message is still queued and visible in the admin
// console as "no_provider" - never silently marked as sent.
const https = require('https');
const { J, parse, nowIso, audit, ensureTable, ensureColumn, phoneDigits } = require('./util');

function db() { return require('../db').db; }
let ready = false;
function init() {
  if (ready) return;
  const d = db();
  ensureTable(d, 'message_outbox', `(
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  channel TEXT, to_phone TEXT, body TEXT, template TEXT, payload TEXT,
  status TEXT DEFAULT 'queued', attempts INTEGER DEFAULT 0, last_error TEXT,
  provider_id TEXT, provider TEXT, patient_id INTEGER, user_id INTEGER,
  created_by INTEGER, next_attempt_at TEXT, created_at TEXT DEFAULT CURRENT_TIMESTAMP, sent_at TEXT
)`);
  ensureColumn(d, 'message_outbox', 'provider', 'TEXT');
  try { ensureColumn(d, 'message_outbox', 'title', 'TEXT'); } catch (_) {}
  ready = true;
}

const env = (k) => process.env[k] || '';
// Credentials come from the environment, or from the settings row that the Ops
// centre writes, so the owner never has to open a hosting control panel.
function storedCfg() {
  try {
    const row = db().prepare("SELECT value FROM settings WHERE key='messaging'").get();
    return parse(row && row.value, {}) || {};
  } catch { return {}; }
}
function cfg() {
  const s = storedCfg();
  return { fcm: s.fcm || {} };
}

// One channel only: Firebase Cloud Messaging. It is free, it reaches the phone
// with the app closed, and it needs no per-message billing.
function providerFor() {
  try { return require('./push').serviceAccount() ? 'push' : null; } catch { return null; }
}

function post(urlStr, headers, body) {
  return new Promise((resolve, reject) => {
    const u = new URL(urlStr);
    const req = https.request({ hostname: u.hostname, path: u.pathname + u.search, method: 'POST', headers: { ...headers, 'Content-Length': Buffer.byteLength(body) } }, (res) => {
      let data = '';
      res.on('data', (c) => { data += c; });
      res.on('end', () => resolve({ status: res.statusCode, body: data }));
    });
    req.on('error', reject);
    req.setTimeout(15000, () => req.destroy(new Error('timeout')));
    req.write(body); req.end();
  });
}

// ---- queue ---------------------------------------------------------------
function queue(o) {
  init();
  const d = db();
  const phone = phoneDigits(o.phone);
  const channel = o.channel || 'push';
  if (!phone) return null;
  const r = d.prepare('INSERT INTO message_outbox(channel,to_phone,body,template,payload,status,patient_id,user_id,created_by,next_attempt_at,title) VALUES(?,?,?,?,?,?,?,?,?,?,?)')
    .run(channel, phone, String(o.body || '').slice(0, 2000), o.template || null, o.payload ? J(o.payload) : null, 'queued', o.patient_id || null, o.user_id || null, o.created_by || null, nowIso(), o.title || null);
  const id = r.lastInsertRowid;
  // Fire and forget: a slow gateway must never slow down a clinical action.
  deliver(id).catch((e) => console.error('[messaging] deliver', (e && e.message) || e));
  return id;
}

async function deliver(id) {
  init();
  const d = db();
  const m = d.prepare('SELECT * FROM message_outbox WHERE id=?').get(id);
  if (!m || m.status === 'sent') return m;
  const provider = providerFor(m.channel);
  if (!provider) {
    d.prepare("UPDATE message_outbox SET status='no_provider', last_error=?, attempts=attempts+1 WHERE id=?")
      .run('Gateway credentials missing for ' + m.channel, id);
    return d.prepare('SELECT * FROM message_outbox WHERE id=?').get(id);
  }
  try {
    const PUSH = require('./push');
    const d2 = db();
    // Who should this land on? A staff member by user id, otherwise the patient's
    // own app login(s), so a reminder reaches the person it is about.
    let userIds = [];
    if (m.user_id) userIds = [Number(m.user_id)];
    else if (m.patient_id) userIds = d2.prepare('SELECT id FROM users WHERE patient_id=? AND active=1').all(Number(m.patient_id)).map((r) => r.id);
    const marks = userIds.length ? userIds.map(() => '?').join(',') : null;
    const tokens = marks ? d2.prepare(`SELECT token FROM device_tokens WHERE user_id IN (${marks})`).all(...userIds) : [];
    if (!tokens.length) {
      d2.prepare("UPDATE message_outbox SET status='no_device', provider='push', attempts=attempts+1, last_error=? WHERE id=?")
        .run('No phone has registered for this person yet', id);
      return d2.prepare('SELECT * FROM message_outbox WHERE id=?').get(id);
    }
    let sent = 0, failed = 0, lastErr = null;
    for (const t of tokens) {
      const r = await PUSH.sendToToken(t.token, {
        title: m.title || 'Yash Clinic',
        body: m.body,
        critical: m.channel === 'alert',
        data: { outbox_id: m.id, template: m.template || '', patient_id: m.patient_id || '' },
      });
      if (r.ok) sent += 1; else { failed += 1; lastErr = r.body || r.reason; }
    }
    if (sent > 0) {
      d2.prepare("UPDATE message_outbox SET status='sent', provider='push', sent_at=?, attempts=attempts+1, last_error=? WHERE id=?")
        .run(nowIso(), failed ? String(lastErr).slice(0, 200) : null, id);
    } else {
      throw new Error('push failed: ' + String(lastErr).slice(0, 200));
    }
  } catch (e) {
    const attempts = (m.attempts || 0) + 1;
    const backoff = Math.min(60 * attempts, 30 * 60); // 1 min, 2 min ... 30 min
    const next = new Date(Date.now() + backoff * 1000).toISOString();
    d.prepare("UPDATE message_outbox SET status=?, attempts=?, last_error=?, next_attempt_at=? WHERE id=?")
      .run(attempts >= 5 ? 'failed' : 'retry', attempts, String((e && e.message) || e).slice(0, 300), next, id);
  }
  return d.prepare('SELECT * FROM message_outbox WHERE id=?').get(id);
}

let timer = null;
function startWorker() {
  if (timer) return;
  init();
  timer = setInterval(() => {
    try {
      const d = db();
      const due = d.prepare("SELECT id FROM message_outbox WHERE status IN ('queued','retry') AND (next_attempt_at IS NULL OR next_attempt_at<=?) LIMIT 25").all(nowIso());
      due.forEach((r) => deliver(r.id).catch(() => {}));
    } catch (e) { console.error('[messaging] worker', (e && e.message) || e); }
  }, 45000);
  if (timer.unref) timer.unref();
}

// ---- ready-made clinic messages -----------------------------------------
const templates = {
  appointment_confirmed: (p) => `Namaste ${p.name}, aapka appointment ${p.date} ${p.time} ko ${p.doctor || 'doctor'} ke saath confirm hai. Yash Clinic, Indore.`,
  appointment_reminder: (p) => `Reminder: ${p.name}, kal ${p.date} ko ${p.time} baje aapka appointment hai ${p.doctor || ''} ke saath. Time se aayein. Yash Clinic`,
  report_ready: (p) => `${p.name}, aapki ${p.test || 'lab'} report taiyaar hai. App ke Reports section mein dekhein ya reception se le lein. Yash Clinic`,
  prescription_ready: (p) => `${p.name}, aapki prescription taiyaar hai. App mein Prescriptions khol kar dekh sakte hain. Yash Clinic`,
  bill_due: (p) => `${p.name}, Rs ${p.amount} ka bill pending hai (invoice #${p.invoice}). App se UPI se pay kar sakte hain. Yash Clinic`,
  payment_received: (p) => `${p.name}, Rs ${p.amount} ka payment mil gaya. Invoice #${p.invoice}. Dhanyavaad. Yash Clinic`,
  followup_due: (p) => `${p.name}, aapka follow-up ${p.date} ko due hai. App se slot book kar lein ya ${p.phone || 'clinic'} par call karein. Yash Clinic`,
  salary_paid: (p) => `${p.name}, ${p.month} ka salary Rs ${p.amount} pay ho gaya. Payslip app ke Me section mein hai. Yash Clinic`,
  danger_alert: (p) => `ALERT: ${p.name} (${p.uhid}) ki reading danger range mein hai - ${p.summary}. Turant check karein. Yash Clinic`,
};

function send(template, phone, params, opts = {}) {
  const body = (templates[template] ? templates[template](params) : params.body) || '';
  return queue({ phone, body, template, payload: { params: Object.values(params || {}) }, ...opts });
}

function mount(app, ctx) {
  const { auth } = ctx;
  init();
  startWorker();

  app.get('/api/messages', auth(['admin']), (req, res) => {
    const d = db();
    const status = req.query.status; const channel = req.query.channel;
    let sql = 'SELECT * FROM message_outbox WHERE 1=1'; const a = [];
    if (status) { sql += ' AND status=?'; a.push(status); }
    if (channel) { sql += ' AND channel=?'; a.push(channel); }
    if (req.query.q) { sql += ' AND (to_phone LIKE ? OR body LIKE ?)'; a.push('%' + req.query.q + '%', '%' + req.query.q + '%'); }
    res.json(d.prepare(sql + ' ORDER BY id DESC LIMIT 300').all(...a));
  });

  app.get('/api/messages/stats', auth(['admin']), (req, res) => {
    const d = db();
    const by = d.prepare("SELECT status, COUNT(*) n FROM message_outbox GROUP BY status").all();
    const devices = d.prepare('SELECT COUNT(*) n FROM device_tokens').get().n;
    const channels = [{ channel: 'push', ready: !!providerFor(), devices }];
    res.json({ by_status: by, channels, total: by.reduce((s, x) => s + x.n, 0) });
  });

  app.post('/api/messages/:id/retry', auth(['admin']), async (req, res) => {
    const d = db();
    d.prepare("UPDATE message_outbox SET status='queued', next_attempt_at=? WHERE id=?").run(nowIso(), req.params.id);
    const m = await deliver(req.params.id);
    audit(d, req.user.id, 'retry', 'message', req.params.id);
    res.json(m);
  });

  // Firebase is the only channel. The owner pastes the service account (server
  // side) and the client config (so the app can register its device) here.
  app.get('/api/messages/settings', auth(['admin']), (req, res) => {
    const c = cfg();
    const sa = require('./push').serviceAccount();
    const client = (c.fcm && c.fcm.client) || {};
    res.json({
      push: {
        server_ready: !!sa,
        project: sa ? sa.project_id : null,
        client_ready: !!(client.apiKey && client.appId && client.projectId && client.messagingSenderId),
        client: { apiKey: client.apiKey ? String(client.apiKey).slice(0, 6) + '...' : '', appId: client.appId || '', projectId: client.projectId || '', messagingSenderId: client.messagingSenderId || '' },
        devices: db().prepare('SELECT COUNT(*) n FROM device_tokens').get().n,
      },
    });
  });
  // One box for the whole setup: paste the service-account file and the web
  // client config in any order and this sorts out which is which.
  function splitPaste(text) {
    const out = { service_account: null, client: null, unknown: [] };
    const chunks = [];
    let depth = 0, start = -1;
    for (let i = 0; i < text.length; i++) {
      const ch = text[i];
      if (ch === '{') { if (depth === 0) start = i; depth += 1; }
      else if (ch === '}') { depth -= 1; if (depth === 0 && start >= 0) { chunks.push(text.slice(start, i + 1)); start = -1; } }
    }
    if (!chunks.length) { try { chunks.push(text); } catch (_) {} }
    for (const chunk of chunks) {
      let obj;
      try { obj = JSON.parse(chunk); } catch (_) { out.unknown.push(chunk.slice(0, 40)); continue; }
      const scan = (o) => {
        if (!o || typeof o !== 'object') return;
        if (o.type === 'service_account' || (o.private_key && o.client_email)) out.service_account = o;
        if (o.apiKey && (o.projectId || o.messagingSenderId)) out.client = o;
        if (o.project_info && (o.project_info.project_id || o.project_info.messaging_sender_id)) {
          const p = o.project_info;
          out.client = { apiKey: p.api_key || o.api_key, appId: p.app_id || o.appId, projectId: p.project_id, messagingSenderId: p.messaging_sender_id };
        }
        if (o.project_info && o.config) scan(o.config);
        Object.values(o).forEach((v) => { if (v && typeof v === 'object') scan(v); });
      };
      scan(obj);
    }
    return out;
  }

  app.post('/api/messages/settings', auth(['admin']), (req, res) => {
    const b = req.body || {};
    const cur = storedCfg();
    // a single paste wins over the individual fields
    if (typeof b.paste === 'string' && b.paste.trim()) {
      const parts = splitPaste(b.paste);
      if (parts.service_account) b.service_account = JSON.stringify(parts.service_account);
      if (parts.client) b.client = parts.client;
      if (!parts.service_account && !parts.client) {
        return res.status(400).json({ error: 'Is paste mein na service account JSON mili, na web config. Firebase console se poora JSON copy karein.' });
      }
    }
    const next = { ...cur, fcm: { ...(cur.fcm || {}) } };
    if (b.service_account !== undefined) next.fcm.service_account = String(b.service_account || '');
    if (b.client && typeof b.client === 'object') next.fcm.client = { ...(next.fcm.client || {}), ...b.client };
    db().prepare("INSERT OR REPLACE INTO settings(key,value) VALUES('messaging',?)").run(J(next));
    try { require('./push').resetCache(); } catch (_) {}
    const sa = require('./push').serviceAccount();
    let check = null;
    try { check = require('./push').selfCheck(); } catch (_) {}
    // A very common mistake: the web client config pasted into the service account box.
    let warning = null;
    const rawSa = String(next.fcm.service_account || '');
    if (rawSa && /"apiKey"\s*:/.test(rawSa) && !/private_key/.test(rawSa)) {
      warning = 'Ye Firebase ka web client config hai, service account key nahi. Server ko Project settings -> Service accounts -> Generate new private key wali JSON file chahiye.';
    }
    res.json({
      ok: true, server_ready: !!sa, project: sa ? sa.project_id : null,
      warning,
      ready: check ? check.ready : false,
      missing: check ? check.missing : [],
      next_step: warning || (check ? check.next_step : null),
    });
  });
  app.post('/api/messages/test', auth(['admin']), async (req, res) => {
    const { phone, body, user_id } = req.body || {};
    const id = queue({ phone: phoneDigits(phone) || '0000000000', body: body || 'Yash Clinic test: push is working.', channel: 'push', user_id: user_id || req.user.id, created_by: req.user.id, title: 'Yash Clinic' });
    const m = await deliver(id);
    res.json({ id, status: m.status, error: m.last_error || null, provider: 'push' });
  });

  // Bulk reminder run, also used by the daily job.
  app.post('/api/messages/run-reminders', auth(['admin']), (req, res) => res.json(runReminders(req.user.id)));
}

// Tomorrow's appointments and due follow-ups, once each.
function runReminders(uid) {
  init();
  const d = db();
  const tomorrow = new Date(Date.now() + 86400000).toISOString().slice(0, 10);
  let sent = 0;
  const appts = d.prepare(`SELECT a.*, p.name, p.phone, u.name doctor FROM appointments a JOIN patients p ON p.id=a.patient_id LEFT JOIN users u ON u.id=a.doctor_id
    WHERE a.date=? AND a.status='booked'`).all(tomorrow);
  for (const a of appts) {
    const done = d.prepare("SELECT 1 FROM message_outbox WHERE template='appointment_reminder' AND patient_id=? AND payload LIKE ?").get(a.patient_id, '%' + a.date + '%');
    if (done) continue;
    send('appointment_reminder', a.phone, { name: a.name, date: a.date, time: a.time, doctor: a.doctor }, { patient_id: a.patient_id, created_by: uid });
    sent++;
  }
  return { date: tomorrow, appointments: appts.length, queued: sent };
}

module.exports = { mount, queue, deliver, send, templates, providerFor, runReminders, startWorker };
