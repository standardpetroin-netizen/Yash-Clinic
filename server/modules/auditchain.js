// Tamper evidence: every audit row carries the hash of the row before it, so editing
// or deleting history breaks the chain and the console says exactly where.
const crypto = require('crypto');
const { ensureColumn, ensureTable } = require('./util');

function rowHash(prev, row) {
  return crypto.createHash('sha256').update(`${prev || 'GENESIS'}|${row.id}|${row.user_id || ''}|${row.action || ''}|${row.entity || ''}|${row.entity_id || ''}|${row.detail || ''}|${row.created_at || ''}`).digest('hex');
}

module.exports = ({ app, db, auth, audit, nowIso }) => {
  let ready = false;
  function init() {
    if (ready) return;
    ensureColumn(db, 'audit_log', 'prev_hash', 'TEXT');
    ensureColumn(db, 'audit_log', 'row_hash', 'TEXT');
    ensureTable(db, 'audit_chain_state', '(id INTEGER PRIMARY KEY CHECK (id=1), last_hash TEXT, last_id INTEGER, sealed_at TEXT)');
    ready = true;
  }

  // Seal every row that does not have a hash yet, in id order.
  function seal() {
    init();
    let state = db.prepare('SELECT * FROM audit_chain_state WHERE id=1').get();
    if (!state) { db.prepare('INSERT INTO audit_chain_state(id,last_hash,last_id) VALUES(1,?,0)').run(''); state = { last_hash: '', last_id: 0 }; }
    const rows = db.prepare('SELECT * FROM audit_log WHERE row_hash IS NULL AND id > ? ORDER BY id').all(Number(state.last_id || 0));
    let prev = state.last_hash || '';
    let lastId = Number(state.last_id || 0);
    const tx = db.transaction((list) => {
      list.forEach((r) => {
        const h = rowHash(prev, r);
        db.prepare('UPDATE audit_log SET prev_hash=?, row_hash=? WHERE id=?').run(prev, h, r.id);
        prev = h; lastId = r.id;
      });
      db.prepare('UPDATE audit_chain_state SET last_hash=?, last_id=?, sealed_at=? WHERE id=1').run(prev, lastId, nowIso());
    });
    tx(rows);
    return { sealed: rows.length, last_id: lastId };
  }

  function verify() {
    init();
    const rows = db.prepare('SELECT * FROM audit_log ORDER BY id').all();
    let prev = '';
    for (let i = 0; i < rows.length; i++) {
      const r = rows[i];
      if (r.row_hash == null) continue; // written before the chain existed
      const expect = rowHash(prev, r);
      if (r.row_hash !== expect || (r.prev_hash || '') !== (prev || '')) {
        return { ok: false, broken_at: r.id, at: r.created_at, action: r.action, checked: rows.length, index: i + 1 };
      }
      prev = r.row_hash;
    }
    return { ok: true, checked: rows.length, last_id: rows.length ? rows[rows.length - 1].id : 0 };
  }

  app.post('/api/audit/seal', auth(['admin']), (req, res) => { const r = seal(); audit(req.user.id, 'audit-seal', 'audit', null, `${r.sealed} rows`); res.json(r); });
  app.get('/api/audit/verify', auth(['admin', 'doctor']), (req, res) => { const r = verify(); res.json(r); });
  app.get('/api/audit/chain', auth(['admin']), (req, res) => {
    init();
    const state = db.prepare('SELECT * FROM audit_chain_state WHERE id=1').get() || {};
    const rows = db.prepare('SELECT id, user_id, action, entity, entity_id, created_at, prev_hash, row_hash FROM audit_log ORDER BY id DESC LIMIT 50').all();
    res.json({ state, rows, verdict: verify() });
  });
};

module.exports.seal = null;
module.exports.rowHash = rowHash;
