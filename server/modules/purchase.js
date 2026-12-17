// Stock below the reorder level becomes a purchase order draft, so nobody has to
// notice by walking past an empty shelf.
const { ensureTable, ensureColumn } = require('./util');

module.exports = ({ app, db, auth, audit, J, parse, nowIso, today }) => {
  let ready = false;
  function init() {
    if (ready) return;
    ensureTable(db, 'purchase_orders', `(id INTEGER PRIMARY KEY AUTOINCREMENT, po_no TEXT UNIQUE, supplier_id INTEGER,
      supplier_name TEXT, status TEXT DEFAULT 'draft', items TEXT, total REAL DEFAULT 0, note TEXT,
      created_by INTEGER, created_at TEXT DEFAULT CURRENT_TIMESTAMP, sent_at TEXT, received_at TEXT)`);
    ensureColumn(db, 'purchase_orders', 'expected_on', 'TEXT');
    ensureColumn(db, 'drug_batches', 'supplier_id', 'INTEGER');
    ensureColumn(db, 'drug_batches', 'cost', 'REAL');
    ready = true;
  }

  // What to order and how much: enough to reach twice the reorder level.
  app.get('/api/pharmacy/reorder-suggestions', auth(['pharmacy', 'admin']), (req, res) => {
    init();
    const rows = db.prepare(`SELECT d.id drug_id, d.name, d.generic, d.form, d.strength, d.price,
        COALESCE(SUM(CASE WHEN b.expiry > date('now') THEN b.qty ELSE 0 END),0) stock,
        COALESCE(MAX(b.reorder_level),20) reorder_level,
        (SELECT supplier_id FROM drug_batches x WHERE x.drug_id=d.id ORDER BY x.id DESC LIMIT 1) supplier_id,
        (SELECT MIN(expiry) FROM drug_batches x WHERE x.drug_id=d.id AND x.qty>0 AND x.expiry>date('now')) next_expiry
      FROM drugs d LEFT JOIN drug_batches b ON b.drug_id=d.id GROUP BY d.id`).all()
      .map((r) => {
        const stock = Number(r.stock || 0), level = Number(r.reorder_level || 20);
        const suggest = stock <= level ? Math.max(level * 2 - stock, level) : 0;
        return { ...r, stock, reorder_level: level, suggest_qty: suggest, below: stock <= level, out: stock === 0, value: Math.round(suggest * Number(r.price || 0) * 100) / 100 };
      })
      .filter((r) => r.below)
      .sort((a, b) => (a.stock - a.reorder_level) - (b.stock - b.reorder_level));
    const expiry = db.prepare("SELECT b.*, d.name FROM drug_batches b JOIN drugs d ON d.id=b.drug_id WHERE b.qty>0 AND b.expiry <= date('now','+60 day') ORDER BY b.expiry").all();
    res.json({ rows, below: rows.length, out: rows.filter((r) => r.out).length, suggested_value: Math.round(rows.reduce((s, r) => s + r.value, 0)), expiring_60d: expiry });
  });

  app.post('/api/pharmacy/purchase-orders', auth(['pharmacy', 'admin']), (req, res) => {
    init();
    const b = req.body || {};
    let items = Array.isArray(b.items) ? b.items : [];
    if (!items.length) {
      // Build the draft from every drug that is below its level.
      items = db.prepare(`SELECT d.id drug_id, d.name, COALESCE(SUM(CASE WHEN b.expiry > date('now') THEN b.qty ELSE 0 END),0) stock, COALESCE(MAX(b.reorder_level),20) level, d.price
        FROM drugs d LEFT JOIN drug_batches b ON b.drug_id=d.id GROUP BY d.id`).all()
        .map((r) => { const s = Number(r.stock), l = Number(r.level); return s <= l ? { drug_id: r.drug_id, name: r.name, qty: Math.max(l * 2 - s, l), rate: Number(r.price || 0) } : null; })
        .filter(Boolean);
    }
    if (!items.length) return res.status(400).json({ error: 'Kuch order karne layak nahi hai: stock theek hai' });
    const total = items.reduce((s, i) => s + Number(i.qty || 0) * Number(i.rate || 0), 0);
    const poNo = 'PO' + today().replace(/-/g, '') + '-' + String((db.prepare('SELECT COUNT(*) c FROM purchase_orders').get() || {}).c + 1).padStart(3, '0');
    const r = db.prepare('INSERT INTO purchase_orders(po_no,supplier_id,supplier_name,items,total,note,expected_on,created_by) VALUES(?,?,?,?,?,?,?,?)')
      .run(poNo, b.supplier_id || null, b.supplier_name || null, J(items), total, b.note || null, b.expected_on || null, req.user.id);
    audit(req.user.id, 'po-create', 'purchase_order', r.lastInsertRowid, `${poNo} ${items.length} items`);
    const po = db.prepare('SELECT * FROM purchase_orders WHERE id=?').get(r.lastInsertRowid);
    res.json({ ...po, items: parse(po.items, []) });
  });

  app.get('/api/pharmacy/purchase-orders', auth(['pharmacy', 'admin']), (req, res) => {
    init();
    const rows = db.prepare('SELECT * FROM purchase_orders ORDER BY id DESC LIMIT 100').all().map((p) => ({ ...p, items: parse(p.items, []), item_count: (parse(p.items, []) || []).length }));
    res.json({ rows, drafts: rows.filter((r) => r.status === 'draft').length, open_value: Math.round(rows.filter((r) => r.status !== 'received').reduce((s, r) => s + Number(r.total || 0), 0)) });
  });

  app.post('/api/pharmacy/purchase-orders/:id/send', auth(['pharmacy', 'admin']), (req, res) => {
    init();
    db.prepare("UPDATE purchase_orders SET status='sent', sent_at=? WHERE id=?").run(nowIso(), req.params.id);
    audit(req.user.id, 'po-send', 'purchase_order', req.params.id, null);
    res.json({ ok: true });
  });

  // Receiving puts the stock back as batches, which is what the dispenser reads.
  app.post('/api/pharmacy/purchase-orders/:id/receive', auth(['pharmacy', 'admin']), (req, res) => {
    init();
    const po = db.prepare('SELECT * FROM purchase_orders WHERE id=?').get(req.params.id);
    if (!po) return res.status(404).json({ error: 'PO nahi mila' });
    const items = parse(po.items, []) || [];
    const b = req.body || {};
    const batchNo = b.batch_no || 'PO' + po.id;
    const expiry = b.expiry || null;
    items.forEach((i) => {
      db.prepare('INSERT INTO drug_batches(drug_id,batch_no,expiry,qty,reorder_level,supplier_id) VALUES(?,?,?,?,?,?)')
        .run(i.drug_id, i.batch_no || batchNo, i.expiry || expiry || '2027-12-31', Number(i.qty || 0), 20, po.supplier_id || null);
    });
    db.prepare("UPDATE purchase_orders SET status='received', received_at=? WHERE id=?").run(nowIso(), po.id);
    audit(req.user.id, 'po-receive', 'purchase_order', po.id, `${items.length} items`);
    res.json({ ok: true, batches: items.length });
  });
};
