// Staff leave: apply, approve, and a balance that cannot drift, because attendance,
// roster and payroll already live here.
const { ensureTable, ensureColumn } = require('./util');

const TYPES = {
  casual: { label: 'Casual leave', days: 12 },
  sick: { label: 'Sick leave', days: 8 },
  earned: { label: 'Earned leave', days: 15 },
  comp_off: { label: 'Comp off', days: 0 },
  unpaid: { label: 'Unpaid leave', days: 0 },
};

function daysBetween(from, to) {
  const a = Date.parse(String(from) + 'T00:00:00Z'), b = Date.parse(String(to || from) + 'T00:00:00Z');
  if (isNaN(a) || isNaN(b)) return 0;
  return Math.floor((b - a) / 86400000) + 1;
}

module.exports = ({ app, db, auth, audit, nowIso, today }) => {
  let ready = false;
  function init() {
    if (ready) return;
    ensureTable(db, 'leave_requests', `(id INTEGER PRIMARY KEY AUTOINCREMENT, user_id INTEGER, kind TEXT DEFAULT 'casual',
      from_date TEXT, to_date TEXT, days REAL, reason TEXT, status TEXT DEFAULT 'pending',
      decided_by INTEGER, decided_at TEXT, decision_note TEXT, created_at TEXT DEFAULT CURRENT_TIMESTAMP)`);
    ensureTable(db, 'leave_balances', `(user_id INTEGER, kind TEXT, year INTEGER, entitled REAL, used REAL DEFAULT 0,
      PRIMARY KEY(user_id, kind, year))`);
    ensureColumn(db, 'leave_requests', 'handover_to', 'INTEGER');
    ready = true;
  }
  const year = () => Number(today().slice(0, 4));

  function balance(userId) {
    init();
    const y = year();
    return Object.entries(TYPES).map(([kind, meta]) => {
      const row = db.prepare('SELECT * FROM leave_balances WHERE user_id=? AND kind=? AND year=?').get(userId, kind, y);
      const entitled = row ? Number(row.entitled) : Number(meta.days);
      const used = Number((db.prepare("SELECT COALESCE(SUM(days),0) s FROM leave_requests WHERE user_id=? AND kind=? AND status='approved' AND from_date LIKE ?").get(userId, kind, y + '%') || {}).s || 0);
      const pending = Number((db.prepare("SELECT COALESCE(SUM(days),0) s FROM leave_requests WHERE user_id=? AND kind=? AND status='pending' AND from_date LIKE ?").get(userId, kind, y + '%') || {}).s || 0);
      return { kind, label: meta.label, entitled, used, pending, available: Math.round((entitled - used) * 10) / 10 };
    });
  }

  app.get('/api/leave/types', auth(), (req, res) => res.json(Object.entries(TYPES).map(([k, v]) => ({ kind: k, ...v }))));

  app.get('/api/leave/balance', auth(), (req, res) => {
    const uid = req.query.user_id && ['admin'].includes(req.user.role) ? Number(req.query.user_id) : req.user.id;
    const u = db.prepare('SELECT id, name, role FROM users WHERE id=?').get(uid) || {};
    res.json({ user: u, year: year(), balances: balance(uid) });
  });

  app.post('/api/leave', auth(), (req, res) => {
    init();
    const b = req.body || {};
    if (!b.from_date) return res.status(400).json({ error: 'Kis din se chhutti chahiye' });
    const kind = TYPES[b.kind] ? b.kind : 'casual';
    const days = Number(b.days || daysBetween(b.from_date, b.to_date));
    const uid = b.user_id && req.user.role === 'admin' ? Number(b.user_id) : req.user.id;
    const r = db.prepare('INSERT INTO leave_requests(user_id,kind,from_date,to_date,days,reason,handover_to) VALUES(?,?,?,?,?,?,?)')
      .run(uid, kind, b.from_date, b.to_date || b.from_date, days, b.reason || null, b.handover_to || null);
    audit(req.user.id, 'leave-apply', 'user', uid, `${kind} ${days}d`);
    res.json(db.prepare('SELECT * FROM leave_requests WHERE id=?').get(r.lastInsertRowid));
  });

  app.get('/api/leave', auth(), (req, res) => {
    init();
    const mine = req.query.mine === '1' || !['admin', 'reception'].includes(req.user.role);
    const rows = db.prepare(`SELECT l.*, u.name user_name, u.role user_role, d.name decided_by_name
      FROM leave_requests l LEFT JOIN users u ON u.id=l.user_id LEFT JOIN users d ON d.id=l.decided_by
      ${mine ? 'WHERE l.user_id=?' : ''} ORDER BY l.id DESC LIMIT 300`).all(...(mine ? [req.user.id] : []));
    res.json({ rows, pending: rows.filter((r) => r.status === 'pending').length });
  });

  app.post('/api/leave/:id/decide', auth(['admin', 'reception']), (req, res) => {
    init();
    const b = req.body || {};
    const l = db.prepare('SELECT * FROM leave_requests WHERE id=?').get(req.params.id);
    if (!l) return res.status(404).json({ error: 'Request nahi mili' });
    const decision = b.decision === 'approved' ? 'approved' : b.decision === 'rejected' ? 'rejected' : null;
    if (!decision) return res.status(400).json({ error: 'approved ya rejected bhejein' });
    if (decision === 'approved') {
      const avail = balance(l.user_id).find((x) => x.kind === l.kind);
      if (avail && avail.available < Number(l.days) && l.kind !== 'unpaid' && l.kind !== 'comp_off') {
        if (!b.allow_negative) return res.status(400).json({ error: `Balance kam hai: ${avail.available} din bache hain`, available: avail.available });
      }
    }
    db.prepare('UPDATE leave_requests SET status=?, decided_by=?, decided_at=?, decision_note=? WHERE id=?').run(decision, req.user.id, nowIso(), b.note || null, l.id);
    audit(req.user.id, 'leave-' + decision, 'user', l.user_id, `${l.kind} ${l.days}d`);
    res.json({ request: db.prepare('SELECT * FROM leave_requests WHERE id=?').get(l.id), balances: balance(l.user_id) });
  });

  app.post('/api/leave/entitlement', auth(['admin']), (req, res) => {
    init();
    const b = req.body || {};
    if (!b.user_id || !b.kind) return res.status(400).json({ error: 'user_id aur kind chahiye' });
    db.prepare('INSERT INTO leave_balances(user_id,kind,year,entitled,used) VALUES(?,?,?,?,0) ON CONFLICT(user_id,kind,year) DO UPDATE SET entitled=excluded.entitled')
      .run(Number(b.user_id), b.kind, year(), Number(b.entitled || 0));
    res.json({ balances: balance(Number(b.user_id)) });
  });
};
