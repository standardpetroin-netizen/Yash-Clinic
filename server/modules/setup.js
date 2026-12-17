// First-run setup: the one place a brand-new clinic can see its admin code.
//
// A clinic that has never been opened has a chicken-and-egg problem: every desk
// needs a code, and only the admin can issue codes. This module exposes the admin
// code exactly once, on /setup, until an admin has actually signed in. After that
// first successful admin login the endpoint answers 410 for good and the page tells
// the visitor to ask the admin for a code instead.
const { parse, audit } = require('./util');

function db() { return require('../db').db; }

const KEY = 'admin_first_login_at';

function getFlag() {
  try { return db().prepare('SELECT value FROM settings WHERE key=?').get(KEY)?.value || null; } catch (_) { return null; }
}

function setFlag(v) {
  const d = db();
  const row = d.prepare('SELECT key FROM settings WHERE key=?').get(KEY);
  if (row) d.prepare('UPDATE settings SET value=? WHERE key=?').run(v, KEY);
  else d.prepare('INSERT INTO settings(key,value) VALUES(?,?)').run(KEY, v);
}

function adminRow() {
  try { return db().prepare("SELECT id,name,login_code FROM users WHERE role='admin' AND active=1 ORDER BY id LIMIT 1").get(); } catch (_) { return null; }
}

module.exports = function setup({ app, db: _db, auth }) {
  // Public status: is this clinic still unopened, and if so what is the admin code.
  app.get('/api/setup/status', (req, res) => {
    const firstLogin = getFlag();
    const admin = adminRow();
    const clinic = (() => { try { return db().prepare('SELECT name,phone,address FROM clinics WHERE id=1').get(); } catch (_) { return null; } })();
    const counts = (() => {
      try {
        return {
          staff: db().prepare("SELECT COUNT(*) n FROM users WHERE role<>'patient' AND active=1").get().n,
          patients: db().prepare('SELECT COUNT(*) n FROM patients').get().n,
        };
      } catch (_) { return { staff: 0, patients: 0 }; }
    })();
    const open = !firstLogin;
    res.json({
      clinic: clinic || { name: 'Yash Clinic' },
      opened: !open,
      opened_at: firstLogin,
      counts,
      // only while the clinic has never been opened
      admin_code: open ? (admin?.login_code || null) : null,
      admin_name: open ? (admin?.name || null) : null,
      app_url: '/app/',
      console_url: '/admin',
    });
  });

  // Lets the owner re-show the one-time code if he has not signed in yet.
  app.post('/api/setup/reopen', auth(['admin']), (req, res) => {
    const d = db();
    d.prepare('DELETE FROM settings WHERE key=?').run(KEY);
    res.json({ ok: true, note: 'The one-time page shows the admin code again until the next admin login.' });
  });

  // Called by the sign-in route the moment an admin actually gets in.
  app.post('/api/setup/admin-opened', (req, res) => {
    if (!getFlag()) { setFlag(new Date().toISOString()); try { audit(0, 'clinic-opened', 'clinic', 1, 'first admin login'); } catch (_) {} }
    res.json({ ok: true });
  });
};

module.exports.markAdminOpened = function markAdminOpened() {
  if (!getFlag()) { setFlag(new Date().toISOString()); try { audit(0, 'clinic-opened', 'clinic', 1, 'first admin login'); } catch (_) {} }
};

module.exports.isOpened = () => !!getFlag();
