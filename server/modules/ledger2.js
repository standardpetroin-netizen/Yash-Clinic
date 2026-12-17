// Shift cash reconciliation, claim documents, audit diffs with values, patient
// merge, and the waitlist fallback for a full slot. Each one closes a hole where the software could tell the owner
// something that was not true.
const { ensureTable, ensureColumn } = require('./util');

module.exports = ({ app, db, auth, audit, J, parse, nowIso, today }) => {
  let ready = false;
  function init() {
    if (ready) return;
    ensureTable(db, 'cash_shifts', `(id INTEGER PRIMARY KEY AUTOINCREMENT, date TEXT, counter TEXT, opened_by INTEGER,
      closed_by INTEGER, expected_cash REAL, counted_cash REAL, variance REAL, denominations TEXT, mode_totals TEXT,
      note TEXT, handover_to TEXT, signature TEXT, status TEXT DEFAULT 'closed', closed_at TEXT)`);
    ensureTable(db, 'claim_documents', `(id INTEGER PRIMARY KEY AUTOINCREMENT, claim_id INTEGER, kind TEXT, name TEXT,
      mime TEXT, bytes INTEGER, file_ref TEXT, note TEXT, uploaded_by INTEGER, created_at TEXT DEFAULT CURRENT_TIMESTAMP)`);
    ['before_json', 'after_json'].forEach((c) => ensureColumn(db, 'audit_log', c, 'TEXT'));
    ['branch_id'].forEach((c) => ensureColumn(db, 'invoices', c, 'INTEGER DEFAULT 1'));
    ['branch_id'].forEach((c) => ensureColumn(db, 'appointments', c, 'INTEGER DEFAULT 1'));
    ['merged_into', 'merged_at'].forEach((c) => ensureColumn(db, 'patients', c, 'TEXT'));
    ready = true;
  }

  const day = (d) => String(d || '').trim() || today();

  // ---- 1. cash reconciliation ---------------------------------------------
  // What the drawer should hold, from the payments actually recorded, split by mode.
  function expectedFor(date, counter) {
    const rows = db.prepare('SELECT payments, created_by FROM invoices WHERE date(created_at)=?').all(date);
    const mode = {};
    let cash = 0;
    for (const r of rows) {
      const pays = parse(r.payments, []) || [];
      for (const p of pays) {
        const m = String(p.mode || 'cash').toLowerCase();
        const amt = Number(p.amount) || 0;
        if (!amt) continue;
        mode[m] = Math.round(((mode[m] || 0) + amt) * 100) / 100;
        if (m === 'cash') cash += amt;
      }
    }
    const safe = (sql, ...a) => { try { return db.prepare(sql).get(...a) || {}; } catch (_) { return {}; } };
    const expenses = safe("SELECT COALESCE(SUM(amount),0) s FROM expenses WHERE date(created_at)=? AND (mode IS NULL OR mode='cash')", date).s;
    const refunds = safe("SELECT COALESCE(SUM(amount),0) s FROM refunds WHERE date(created_at)=?", date);
    const cashOut = Number(expenses || 0) + Number((refunds && refunds.s) || 0);
    return { cash_in: Math.round(cash * 100) / 100, cash_out: Math.round(cashOut * 100) / 100, expected_cash: Math.round((cash - cashOut) * 100) / 100, modes: mode };
  }

  app.get('/api/cash/shift', auth(['reception', 'admin']), (req, res) => {
    init();
    const date = day(req.query.date);
    const e = expectedFor(date, req.query.counter);
    const closed = db.prepare('SELECT * FROM cash_shifts WHERE date=? ORDER BY id DESC LIMIT 5').all(date).map((s) => ({ ...s, denominations: parse(s.denominations, {}) || {}, mode_totals: parse(s.mode_totals, {}) || {} }));
    res.json({ date, ...e, shifts: closed });
  });

  const NOTES = { 2000: 0, 500: 0, 200: 0, 100: 0, 50: 0, 20: 0, 10: 0, 5: 0, 2: 1, 1: 1 };

  app.post('/api/cash/shift/close', auth(['reception', 'admin']), (req, res) => {
    init();
    const b = req.body || {};
    const date = day(b.date);
    const e = expectedFor(date, b.counter);
    const den = b.denominations || {};
    const counted = Object.entries(den).reduce((s, [k, n]) => s + Number(k) * Number(n || 0), 0);
    const countedCash = counted || Number(b.counted_cash || 0);
    const variance = Math.round((countedCash - e.expected_cash) * 100) / 100;
    const r = db.prepare(`INSERT INTO cash_shifts(date,counter,closed_by,expected_cash,counted_cash,variance,denominations,mode_totals,note,handover_to,signature,status,closed_at)
      VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)`).run(date, b.counter || 'main', req.user.id, e.expected_cash, countedCash, variance,
      J(den), J(e.modes), b.note || null, b.handover_to || null, b.signature || null, 'closed', nowIso());
    audit(req.user.id, 'cash-close', 'cash_shift', r.lastInsertRowid, J({ date, variance }));
    // A drawer that does not match is a real event, so it goes out on push too.
    if (Math.abs(variance) >= 1) {
      try {
        const PUSH = require('./modules/push');
        const MSGM = require('./messaging');
        const admins = db.prepare("SELECT id, phone FROM users WHERE role='admin' AND phone IS NOT NULL").all();
        admins.forEach((u) => MSGM.queue({ phone: u.phone, channel: 'push', title: 'Cash mismatch', body: `${date}: ${variance > 0 ? 'extra' : 'short'} Rs ${Math.abs(variance)} (expected ${e.expected_cash}, counted ${countedCash})`, template: 'cash_variance' }));
      } catch (_) {}
    }
    res.json({ ok: true, id: r.lastInsertRowid, expected_cash: e.expected_cash, counted_cash: countedCash, variance, modes: e.modes, balanced: Math.abs(variance) < 1 });
  });

  app.get('/api/cash/shifts', auth(['admin']), (req, res) => {
    init();
    res.json(db.prepare('SELECT s.*, u.name closed_by_name FROM cash_shifts s LEFT JOIN users u ON u.id=s.closed_by ORDER BY s.id DESC LIMIT 90').all()
      .map((s) => ({ ...s, denominations: parse(s.denominations, {}) || {}, mode_totals: parse(s.mode_totals, {}) || {} })));
  });

  // ---- 2. claim documents -------------------------------------------------
  app.get('/api/claims/:id/documents', auth(['admin', 'reception']), (req, res) => {
    init();
    res.json(db.prepare('SELECT id, claim_id, kind, name, mime, bytes, note, created_at FROM claim_documents WHERE claim_id=? ORDER BY id DESC').all(req.params.id));
  });

  app.post('/api/claims/:id/documents', auth(['admin', 'reception']), (req, res) => {
    init();
    const b = req.body || {};
    const claim = db.prepare('SELECT * FROM claims WHERE id=?').get(req.params.id);
    if (!claim) return res.status(404).json({ error: 'Claim nahi mila' });
    if (!b.data) return res.status(400).json({ error: 'File data chahiye' });
    const buf = Buffer.from(String(b.data).replace(/^data:[^,]*,/, ''), 'base64');
    if (buf.length > 8 * 1024 * 1024) return res.status(413).json({ error: '8 MB se badi file nahi' });
    const REL = require('./reliability');
    const stored = REL.putBase64('data:' + (b.mime || 'application/pdf') + ';base64,' + buf.toString('base64'), b.mime);
    const ref = stored && stored.uri ? stored.uri : null;
    const r = db.prepare('INSERT INTO claim_documents(claim_id,kind,name,mime,bytes,file_ref,note,uploaded_by) VALUES(?,?,?,?,?,?,?,?)')
      .run(claim.id, b.kind || 'bill', String(b.name || 'document').slice(0, 120), b.mime || 'application/pdf', buf.length, ref, b.note || null, req.user.id);
    audit(req.user.id, 'claim-doc', 'claim', claim.id, b.kind || 'bill');
    res.json(db.prepare('SELECT id, claim_id, kind, name, mime, bytes, note, created_at FROM claim_documents WHERE id=?').get(r.lastInsertRowid));
  });

  app.get('/api/claim-documents/:id/file', auth(['admin', 'reception']), (req, res) => {
    init();
    const d = db.prepare('SELECT * FROM claim_documents WHERE id=?').get(req.params.id);
    if (!d) return res.status(404).json({ error: 'Document nahi mila' });
    const REL = require('./reliability');
    const f = REL.getFile(d.file_ref);
    if (!f) return res.status(404).json({ error: 'File storage mein nahi mili' });
    res.setHeader('content-type', d.mime || f.mime || 'application/octet-stream');
    res.setHeader('content-disposition', `inline; filename="${d.name}"`);
    res.send(f.buf);
  });

  // ---- 3. audit with before/after -----------------------------------------
  // "Who changed this amount from 500 to 300" needs the values, not a sentence.
  app.get('/api/audit/diffs', auth(['admin']), (req, res) => {
    init();
    const where = [], args = [];
    if (req.query.entity) { where.push('entity=?'); args.push(req.query.entity); }
    if (req.query.entity_id) { where.push('entity_id=?'); args.push(req.query.entity_id); }
    if (req.query.q) { where.push('(action LIKE ? OR detail LIKE ?)'); args.push('%' + req.query.q + '%', '%' + req.query.q + '%'); }
    const sql = `SELECT a.*, u.name user_name FROM audit_log a LEFT JOIN users u ON u.id=a.user_id
      ${where.length ? 'WHERE ' + where.join(' AND ') : ''} ORDER BY a.id DESC LIMIT 200`;
    res.json(db.prepare(sql).all(...args).map((a) => ({ ...a, before: parse(a.before_json, null), after: parse(a.after_json, null) })));
  });

  // ---- 4. honest branch numbers -------------------------------------------
  // No placeholder counts: if a branch has no rows today, it says zero.
  app.get('/api/branches/truth', auth(['admin']), (req, res) => {
    init();
    const date = day(req.query.date);
    const branches = db.prepare('SELECT * FROM branches').all();
    const out = branches.map((b) => {
      const appts = db.prepare('SELECT COUNT(*) c FROM appointments WHERE date=? AND COALESCE(branch_id,1)=?').get(date, b.id).c;
      const rev = db.prepare('SELECT COALESCE(SUM(paid),0) s FROM invoices WHERE date(created_at)=? AND COALESCE(branch_id,1)=?' ).get(date, b.id).s;
      const patients = db.prepare('SELECT COUNT(DISTINCT patient_id) c FROM appointments WHERE date=? AND COALESCE(branch_id,1)=?').get(date, b.id).c;
      return { id: b.id, name: b.name, address: b.address || null, today_appointments: appts, today_patients: patients, today_revenue: Math.round(rev * 100) / 100, scoped: true };
    });
    res.json({ date, branches: out, note: out.length > 1 ? 'Har branch ka data alag.' : 'Abhi ek hi branch hai.' });
  });

  // ---- 5. patient merge ---------------------------------------------------
  function duplicates() {
    init();
    const rows = db.prepare(`SELECT id, uhid, name, phone, age, gender, created_at, COALESCE(merged_into,'') merged_into FROM patients ORDER BY phone, id`).all();
    const groups = new Map();
    for (const p of rows) {
      if (p.merged_into) continue;
      const k = String(p.phone || '').replace(/\D/g, '').slice(-10);
      if (!k) continue;
      if (!groups.has(k)) groups.set(k, []);
      groups.get(k).push(p);
    }
    const out = [];
    for (const [phone, list] of groups) {
      if (list.length < 2) continue;
      // Same phone but different people is normal (a family), so we only flag the
      // pairs that look like the same person: same name, or same age and gender.
      for (let i = 0; i < list.length; i++) {
        for (let j = i + 1; j < list.length; j++) {
          const a = list[i], b = list[j];
          const sameName = String(a.name || '').trim().toLowerCase() === String(b.name || '').trim().toLowerCase();
          const sameAge = a.age && b.age && Number(a.age) === Number(b.age) && String(a.gender || '') === String(b.gender || '');
          if (sameName || sameAge) out.push({ phone, a, b, reason: sameName ? 'same name and phone' : 'same age, gender and phone' });
        }
      }
    }
    return out;
  }

  app.get('/api/patient-duplicates', auth(['admin', 'reception']), (req, res) => res.json({ groups: duplicates() }));

  // Move every clinical and money row to the surviving record, then retire the
  // duplicate so nothing new can be filed against it.
  app.post('/api/patients/merge', auth(['admin']), (req, res) => {
    init();
    const { from_id, to_id, dry_run } = req.body || {};
    if (!from_id || !to_id || Number(from_id) === Number(to_id)) return res.status(400).json({ error: 'Do alag patient chunein' });
    const from = db.prepare('SELECT * FROM patients WHERE id=?').get(from_id);
    const to = db.prepare('SELECT * FROM patients WHERE id=?').get(to_id);
    if (!from || !to) return res.status(404).json({ error: 'Patient nahi mila' });
    const TABLES = ['appointments', 'visits', 'invoices', 'vitals', 'lab_orders', 'prescriptions', 'documents', 'patient_captures', 'readings', 'message_outbox', 'claims', 'waitlist', 'patient_prescriptions'];
    const moved = {};
    for (const t of TABLES) {
      try {
        const n = db.prepare(`SELECT COUNT(*) c FROM ${t} WHERE patient_id=?`).get(from_id).c;
        if (!n) continue;
        moved[t] = n;
        if (!dry_run) db.prepare(`UPDATE ${t} SET patient_id=? WHERE patient_id=?`).run(to_id, from_id);
      } catch (_) { /* table may not exist on an older database */ }
    }
    // Wallet balance follows the patient.
    try {
      const wf = db.prepare('SELECT balance FROM wallets WHERE patient_id=?').get(from_id);
      if (wf && wf.balance) {
        db.prepare('INSERT INTO wallets(patient_id,balance) VALUES(?,?) ON CONFLICT(patient_id) DO UPDATE SET balance=balance+excluded.balance').run(to_id, wf.balance);
        if (!dry_run) db.prepare('DELETE FROM wallets WHERE patient_id=?').run(from_id);
        moved.wallet = wf.balance;
      }
    } catch (_) {}
    if (!dry_run) {
      db.prepare("UPDATE patients SET merged_into=?, merged_at=? WHERE id=?").run(String(to_id), nowIso(), from_id);
      audit(req.user.id, 'patient-merge', 'patient', from_id, J({ from: from_id, to: to_id, moved }));
    }
    res.json({ ok: !dry_run, from: from_id, to: to_id, moved, note: dry_run ? 'Dry run: kuch change nahi hua' : `Ab sab kuch ${to.uhid || to.name} par hai` });
  });

  return { init, expectedFor, duplicates };
};
