// Firebase Cloud Messaging (HTTP v1) so a danger alarm reaches the phone even
// when the app is closed. Needs one credential: FIREBASE_SERVICE_ACCOUNT
// (base64 of the service account JSON). Without it every call reports
// configured:false instead of pretending it sent something.
const https = require('https');
const crypto = require('crypto');
const { ensureTable } = require('./util');

let ready = false;
function init() {
  if (ready) return;
  const d = require('../db').db;
  ensureTable(d, 'device_tokens', `(id INTEGER PRIMARY KEY AUTOINCREMENT, user_id INTEGER, token TEXT UNIQUE, platform TEXT, created_at TEXT DEFAULT CURRENT_TIMESTAMP, updated_at TEXT)`);
  ready = true;
}
function db() { init(); return require('../db').db; }

function serviceAccount() {
  let raw = process.env.FIREBASE_SERVICE_ACCOUNT || process.env.FCM_SERVICE_ACCOUNT;
  if (!raw) {
    // The Ops centre can store it, so no hosting panel is needed.
    try {
      const row = require('../db').db.prepare("SELECT value FROM settings WHERE key='messaging'").get();
      const cfg = row ? JSON.parse(row.value) : {};
      raw = (cfg.fcm && cfg.fcm.service_account) || '';
    } catch { raw = ''; }
  }
  if (!raw) return null;
  try {
    const json = raw.trim().startsWith('{') ? raw : Buffer.from(raw, 'base64').toString('utf8');
    const sa = JSON.parse(json);
    if (!sa.client_email || !sa.private_key) return null;
    return sa;
  } catch { return null; }
}

function request(opts, body) {
  return new Promise((resolve, reject) => {
    const req = https.request(opts, (res) => {
      let data = '';
      res.on('data', (c) => { data += c; });
      res.on('end', () => resolve({ status: res.statusCode, body: data }));
    });
    req.on('error', reject);
    req.setTimeout(15000, () => req.destroy(new Error('timeout')));
    if (body) req.write(body);
    req.end();
  });
}

let cached = { token: null, exp: 0 };
function resetCache() { cached = { token: null, exp: 0 }; }
async function accessToken() {
  const sa = serviceAccount();
  if (!sa) return null;
  if (cached.token && cached.exp > Date.now() + 60000) return cached.token;
  const now = Math.floor(Date.now() / 1000);
  const header = Buffer.from(JSON.stringify({ alg: 'RS256', typ: 'JWT' })).toString('base64url');
  const claims = Buffer.from(JSON.stringify({
    iss: sa.client_email,
    scope: 'https://www.googleapis.com/auth/firebase.messaging',
    aud: 'https://oauth2.googleapis.com/token',
    iat: now, exp: now + 3600,
  })).toString('base64url');
  const signer = crypto.createSign('RSA-SHA256');
  signer.update(header + '.' + claims);
  const sig = signer.sign(sa.private_key).toString('base64url');
  const assertion = header + '.' + claims + '.' + sig;
  const body = 'grant_type=' + encodeURIComponent('urn:ietf:params:oauth:grant-type:jwt-bearer') + '&assertion=' + assertion;
  const res = await request({
    hostname: 'oauth2.googleapis.com', path: '/token', method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded', 'Content-Length': Buffer.byteLength(body) },
  }, body);
  if (res.status !== 200) throw new Error('Google token ' + res.status + ': ' + res.body.slice(0, 160));
  const parsed = JSON.parse(res.body);
  cached = { token: parsed.access_token, exp: Date.now() + (parsed.expires_in || 3600) * 1000 };
  return cached.token;
}

async function sendToToken(token, payload) {
  const sa = serviceAccount();
  if (!sa) return { ok: false, reason: 'not_configured' };
  const at = await accessToken();
  const body = JSON.stringify({
    message: {
      token,
      notification: { title: payload.title, body: payload.body },
      android: {
        priority: payload.critical ? 'high' : 'normal',
        notification: { channel_id: payload.critical ? 'yash_alerts' : 'yash_default', sound: 'default', default_vibrate_timings: true },
      },
      data: Object.fromEntries(Object.entries(payload.data || {}).map(([k, v]) => [k, String(v)])),
    },
  });
  const res = await request({
    hostname: 'fcm.googleapis.com', path: `/v1/projects/${sa.project_id}/messages:send`, method: 'POST',
    headers: { Authorization: 'Bearer ' + at, 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(body) },
  }, body);
  return { ok: res.status === 200, status: res.status, body: res.body.slice(0, 200) };
}

// Everyone in a role (or a specific list of user ids).
async function notifyUsers(userIds, payload) {
  const d = db();
  if (!userIds || !userIds.length) return { sent: 0, failed: 0, configured: !!serviceAccount() };
  const marks = userIds.map(() => '?').join(',');
  const tokens = d.prepare(`SELECT * FROM device_tokens WHERE user_id IN (${marks})`).all(...userIds);
  let sent = 0, failed = 0;
  for (const t of tokens) {
    try {
      const r = await sendToToken(t.token, payload);
      if (r.ok) sent++; else {
        failed++;
        if (r.status === 404 || r.status === 400) d.prepare('DELETE FROM device_tokens WHERE id=?').run(t.id);
      }
    } catch { failed++; }
  }
  return { sent, failed, configured: !!serviceAccount(), devices: tokens.length };
}

function notifyRole(roles, payload) {
  const d = db();
  const marks = roles.map(() => '?').join(',');
  const ids = d.prepare(`SELECT id FROM users WHERE role IN (${marks}) AND active=1`).all(...roles).map((r) => r.id);
  return notifyUsers(ids, payload);
}

function mount(app, ctx) {
  const { auth } = ctx;
  init();

  app.post('/api/push/register', auth(), (req, res) => {
    const { token, platform } = req.body || {};
    if (!token) return res.status(400).json({ error: 'token chahiye' });
    const d = db();
    const ex = d.prepare('SELECT * FROM device_tokens WHERE token=?').get(token);
    if (ex) d.prepare('UPDATE device_tokens SET user_id=?, platform=?, updated_at=? WHERE id=?').run(req.user.id, platform || 'android', new Date().toISOString(), ex.id);
    else d.prepare('INSERT INTO device_tokens(user_id,token,platform,updated_at) VALUES(?,?,?,?)').run(req.user.id, token, platform || 'android', new Date().toISOString());
    res.json({ ok: true, configured: !!serviceAccount() });
  });

  app.post('/api/push/unregister', auth(), (req, res) => {
    db().prepare('DELETE FROM device_tokens WHERE token=?').run(String((req.body || {}).token || ''));
    res.json({ ok: true });
  });

  // The Firebase *client* config is public by design (it ships inside every app);
  // it lets the phone initialise Firebase without a google-services.json file.
  app.get('/api/public/firebase-config', (req, res) => {
    try {
      const row = require('../db').db.prepare("SELECT value FROM settings WHERE key='messaging'").get();
      const cfg = row ? JSON.parse(row.value) : {};
      const c = (cfg.fcm && cfg.fcm.client) || {};
      if (!c.apiKey || !c.appId || !c.projectId || !c.messagingSenderId) return res.json({ configured: false });
      res.json({ configured: true, apiKey: c.apiKey, appId: c.appId, projectId: c.projectId, messagingSenderId: c.messagingSenderId, storageBucket: c.storageBucket || `${c.projectId}.appspot.com` });
    } catch { res.json({ configured: false }); }
  });

  app.get('/api/push/status', auth(['admin']), (req, res) => {
    const d = db();
    const sa = serviceAccount();
    res.json({
      configured: !!sa, project: sa ? sa.project_id : null,
      devices: d.prepare('SELECT COUNT(*) n FROM device_tokens').get().n,
      by_user: d.prepare('SELECT u.name, u.role, COUNT(t.id) devices FROM device_tokens t JOIN users u ON u.id=t.user_id GROUP BY t.user_id').all(),
      note: sa ? 'Danger alarms will ring even when the app is closed.' : 'Paste the Firebase service account in Ops centre -> Messages to turn on background alarms.',
    });
  });


  // ---- setup check: tells the admin exactly which Firebase step is missing ----
  function clientConfig() {
    try {
      const row = require('../db').db.prepare("SELECT value FROM settings WHERE key='messaging'").get();
      const cfg = row ? JSON.parse(row.value) : {};
      return (cfg.fcm && cfg.fcm.client) || {};
    } catch { return {}; }
  }

  function selfCheck() {
    const d = db();
    const sa = serviceAccount();
    const client = clientConfig();
    const raw = (() => {
      try {
        const row = d.prepare("SELECT value FROM settings WHERE key='messaging'").get();
        const cfg = row ? JSON.parse(row.value) : {};
        return (cfg.fcm && cfg.fcm.service_account) || process.env.FIREBASE_SERVICE_ACCOUNT || '';
      } catch { return ''; }
    })();
    const steps = [];
    const add = (key, label, ok, hint, value) => steps.push({ key, label, ok, hint, value: value || null });

    add('sa_present', 'Service account JSON pasted', !!String(raw).trim(),
      'Firebase console -> Project settings -> Service accounts -> Generate new private key. Paste the whole file.');
    let saFields = {};
    if (String(raw).trim()) {
      try {
        const txt = String(raw).trim().startsWith('{') ? String(raw).trim() : Buffer.from(String(raw).trim(), 'base64').toString('utf8');
        saFields = JSON.parse(txt);
      } catch (e) { saFields = {}; }
    }
    add('sa_json', 'That JSON parses', !!Object.keys(saFields).length, 'The paste was cut short or is not the downloaded JSON file.');
    add('sa_email', 'client_email found', !!saFields.client_email, 'This is not a service account key file (it may be the client config instead).');
    add('sa_key', 'private_key found and looks like a PEM', /-----BEGIN [A-Z ]*PRIVATE KEY-----/.test(String(saFields.private_key || '')),
      'private_key is missing or the line breaks were lost. Paste the file again, do not retype it.');
    add('sa_project', 'project_id found', !!saFields.project_id, 'project_id sits in the same JSON file.');
    add('client_apikey', 'Client apiKey pasted', !!client.apiKey, 'Firebase console -> Project settings -> General -> Your apps -> Web app config.');
    add('client_appid', 'Client appId pasted', !!client.appId, 'It starts with 1: and ends with :android: or :web:.');
    add('client_sender', 'messagingSenderId pasted', !!client.messagingSenderId, 'This is the project number, it must match the service account project.');
    const sameProject = !!(saFields.project_id && client.projectId && String(saFields.project_id) === String(client.projectId));
    add('same_project', 'Server and app are on the same Firebase project', sameProject,
      saFields.project_id && client.projectId ? 'Server is on ' + saFields.project_id + ', app is on ' + client.projectId + '.' : 'Both sides need projectId before this can match.');
    const devices = d.prepare('SELECT COUNT(*) n FROM device_tokens').get().n;
    add('device', 'At least one phone is registered', devices > 0,
      devices > 0 ? null : 'Open the app on a phone and sign in once. The app registers itself.');
    add('credentials', 'Google accepts the service account', null, 'Press "Test credentials" to ask Google directly.');

    const ready = steps.every((s) => s.ok === true) && devices > 0;
    return {
      ready, steps, devices,
      project: saFields.project_id || null,
      server_ready: !!sa, client_ready: !!(client.apiKey && client.appId && client.projectId && client.messagingSenderId),
      missing: steps.filter((s) => s.ok === false).map((s) => s.key),
      next_step: (steps.find((s) => s.ok === false) || {}).hint || (ready ? 'Push is live.' : null),
    };
  }

  app.get('/api/push/selfcheck', auth(['admin']), (req, res) => res.json(selfCheck()));

  // Proves the credentials really work by asking Google. A dummy token is used on
  // purpose: INVALID_ARGUMENT / UNREGISTERED means Google accepted us and only
  // rejected the fake phone, which is exactly what a good key returns.
  app.post('/api/push/selftest', auth(['admin']), async (req, res) => {
    const sa = serviceAccount();
    if (!sa) return res.status(400).json({ ok: false, reason: 'not_configured', message: 'Service account JSON is missing or invalid.' });
    try {
      await accessToken();
    } catch (e) {
      return res.status(400).json({ ok: false, reason: 'token_failed', message: String((e && e.message) || e).slice(0, 300) });
    }
    const probe = await sendToToken('yash-clinic-selftest-token', { title: 'self test', body: 'self test', critical: false, data: {} });
    const body = String(probe.body || '');
    const credentialsGood = probe.status === 404 || /UNREGISTERED|INVALID_ARGUMENT|registration token/i.test(body);
    const result = {
      ok: credentialsGood,
      status: probe.status,
      reason: credentialsGood ? 'credentials_ok' : 'google_refused',
      detail: body.slice(0, 300),
      message: credentialsGood
        ? 'Google accepted the service account. Only the fake phone number was rejected, which is expected.'
        : 'Google refused the credentials. Regenerate the private key and paste it again.',
      project: sa.project_id,
    };
    audit(req.user.id, 'push.selftest', 'push', null, result.reason);
    res.json(result);
  });

  app.post('/api/push/test', auth(['admin']), async (req, res) => {
    const ids = req.body && req.body.user_id ? [req.body.user_id] : [req.user.id];
    const r = await notifyUsers(ids, { title: 'Yash Clinic test', body: 'Background alarm is working.', critical: true, data: { test: '1' } });
    res.json(r);
  });
}

function status() {
  const sa = serviceAccount();
  return { configured: !!sa, project: sa ? sa.project_id : null };
}

module.exports = { mount, notifyUsers, notifyRole, sendToToken, serviceAccount, status, resetCache };
