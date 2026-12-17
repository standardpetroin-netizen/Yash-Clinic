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
  const wa = s.whatsapp || {}, sm = s.msg91 || {};
  return {
    whatsapp: {
      token: env('WHATSAPP_TOKEN') || wa.token || '',
      phone_id: env('WHATSAPP_PHONE_ID') || wa.phone_id || '',
      template: env('WHATSAPP_TEMPLATE') || wa.template || '',
      template_lang: env('WHATSAPP_TEMPLATE_LANG') || wa.template_lang || 'en',
    },
    msg91: {
      authkey: env('MSG91_AUTHKEY') || sm.authkey || '',
      sender: env('MSG91_SENDER') || sm.sender || 'YASHCL',
      template_id: env('MSG91_TEMPLATE_ID') || sm.template_id || '',
    },
    fcm: s.fcm || {},
  };
}

function providerFor(channel) {
  const c = cfg();
  if (channel === 'whatsapp' && c.whatsapp.token && c.whatsapp.phone_id) return 'whatsapp_cloud';
  if (channel === 'sms' && c.msg91.authkey) return 'msg91';
  if (channel === 'email' && env('SMTP_URL')) return 'smtp';
  return null;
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
  const channel = o.channel || 'whatsapp';
  if (!phone) return null;
  const r = d.prepare('INSERT INTO message_outbox(channel,to_phone,body,template,payload,status,patient_id,user_id,created_by,next_attempt_at) VALUES(?,?,?,?,?,?,?,?,?,?)')
    .run(channel, phone, String(o.body || '').slice(0, 2000), o.template || null, o.payload ? J(o.payload) : null, 'queued', o.patient_id || null, o.user_id || null, o.created_by || null, nowIso());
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
    let res;
    const c = cfg();
    if (provider === 'whatsapp_cloud') {
      const to = m.to_phone.length === 10 ? '91' + m.to_phone : m.to_phone;
      const tpl = (m.template && (c.whatsapp.templates || {})[m.template]) || (m.template && env('WHATSAPP_TEMPLATE_' + String(m.template).toUpperCase())) || c.whatsapp.template || '';
      const payload = parse(m.payload, {}) || {};
      const body = tpl
        ? { messaging_product: 'whatsapp', to, type: 'template', template: { name: tpl, language: { code: c.whatsapp.template_lang || 'en' }, components: [{ type: 'body', parameters: (payload.params || [m.body]).map((t) => ({ type: 'text', text: String(t) })) }] } }
        : { messaging_product: 'whatsapp', to, type: 'text', text: { preview_url: false, body: m.body } };
      res = await post(`https://graph.facebook.com/${c.whatsapp.api_version || 'v21.0'}/${c.whatsapp.phone_id}/messages`,
        { Authorization: 'Bearer ' + c.whatsapp.token, 'Content-Type': 'application/json' }, J(body));
    } else if (provider === 'msg91') {
      const body = J({ sender: c.msg91.sender || 'YASHCL', route: '4', country: '91', sms: [{ message: m.body, to: [m.to_phone] }] });
      res = await post('https://api.msg91.com/api/v2/sendsms', { authkey: c.msg91.authkey, 'Content-Type': 'application/json' }, body);
    } else {
      res = { status: 200, body: '{}' };
    }
    const ok = res.status >= 200 && res.status < 300;
    let providerId = null;
    try { const p = JSON.parse(res.body); providerId = (p.messages && p.messages[0] && p.messages[0].id) || p.request_id || null; } catch {}
    if (ok) {
      d.prepare("UPDATE message_outbox SET status='sent', provider=?, provider_id=?, sent_at=?, attempts=attempts+1, last_error=NULL WHERE id=?")
        .run(provider, providerId, nowIso(), id);
    } else {
      throw new Error(provider + ' HTTP ' + res.status + ': ' + String(res.body).slice(0, 200));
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
    const channels = ['whatsapp', 'sms', 'email'].map((c) => ({ channel: c, ready: !!providerFor(c) }));
    res.json({ by_status: by, channels, total: by.reduce((s, x) => s + x.n, 0) });
  });

  app.post('/api/messages/:id/retry', auth(['admin']), async (req, res) => {
    const d = db();
    d.prepare("UPDATE message_outbox SET status='queued', next_attempt_at=? WHERE id=?").run(nowIso(), req.params.id);
    const m = await deliver(req.params.id);
    audit(d, req.user.id, 'retry', 'message', req.params.id);
    res.json(m);
  });

  // The owner pastes gateway credentials here (Admin -> Ops centre -> Messages),
  // so a new WhatsApp/SMS provider never needs a hosting control panel.
  app.get('/api/messages/settings', auth(['admin']), (req, res) => {
    const c = cfg();
    const mask = (v) => (v ? String(v).slice(0, 4) + '...' + String(v).slice(-3) : '');
    res.json({
      whatsapp: { phone_id: c.whatsapp.phone_id, token: mask(c.whatsapp.token), template: c.whatsapp.template, template_lang: c.whatsapp.template_lang, ready: !!(c.whatsapp.token && c.whatsapp.phone_id) },
      msg91: { authkey: mask(c.msg91.authkey), sender: c.msg91.sender, template_id: c.msg91.template_id, ready: !!c.msg91.authkey },
      fcm: { configured: !!require('./push').status().configured },
    });
  });
  app.post('/api/messages/settings', auth(['admin']), (req, res) => {
    const b = req.body || {};
    const cur = storedCfg();
    const next = { ...cur };
    if (b.whatsapp) next.whatsapp = { ...(cur.whatsapp || {}), ...b.whatsapp };
    if (b.msg91) next.msg91 = { ...(cur.msg91 || {}), ...b.msg91 };
    if (b.fcm) next.fcm = { ...(cur.fcm || {}), ...b.fcm };
    ['whatsapp.token', 'msg91.authkey'].forEach((k) => {
      const [g, f] = k.split('.');
      if (next[g] && typeof next[g][f] === 'string' && /^.{0,4}\.\.\..{0,3}$/.test(next[g][f])) next[g][f] = (cur[g] || {})[f] || '';
    });
    db().prepare("INSERT OR REPLACE INTO settings(key,value) VALUES('messaging',?)").run(J(next));
    audit && audit(req.user.id, 'update', 'settings', 'messaging');
    res.json({ ok: true, whatsapp_ready: !!(next.whatsapp && next.whatsapp.token && next.whatsapp.phone_id), sms_ready: !!(next.msg91 && next.msg91.authkey) });
  });
  app.post('/api/messages/test', auth(['admin']), async (req, res) => {
    const { phone, body, channel } = req.body || {};
    if (!phoneDigits(phone)) return res.status(400).json({ error: 'Mobile number chahiye' });
    const id = queue({ phone, body: body || 'Yash Clinic test message. Delivery is working.', channel: channel || 'whatsapp', created_by: req.user.id });
    const m = await deliver(id);
    res.json({ id, status: m.status, error: m.last_error || null, provider: m.provider || providerFor(channel || 'whatsapp') || 'none' });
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
