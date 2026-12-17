// Pharmacy stock in (supplier, purchase/GRN), stock out, near-expiry, expiry
// return, payables and the safety checks that run before a counter dispense.
const { J, parse, today, audit, ensureTable, ensureColumn, csv, money } = require('./util');

let ready = false;
function init() {
  if (ready) return;
  const d = require('../db').db;
  ensureTable(d, 'suppliers', `(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT, phone TEXT, gstin TEXT, address TEXT, terms TEXT, active INTEGER DEFAULT 1)`);
  ensureTable(d, 'purchases', `(
    id INTEGER PRIMARY KEY AUTOINCREMENT, supplier_id INTEGER, invoice_no TEXT, date TEXT, items TEXT,
    subtotal REAL DEFAULT 0, gst REAL DEFAULT 0, total REAL DEFAULT 0, paid REAL DEFAULT 0,
    status TEXT DEFAULT 'unpaid', note TEXT, created_by INTEGER, created_at TEXT DEFAULT CURRENT_TIMESTAMP
  )`);
  ensureTable(d, 'purchase_returns', `(id INTEGER PRIMARY KEY AUTOINCREMENT, supplier_id INTEGER, purchase_id INTEGER, date TEXT, items TEXT, total REAL DEFAULT 0, note TEXT, created_by INTEGER, created_at TEXT DEFAULT CURRENT_TIMESTAMP)`);
  ensureColumn(d, 'drug_batches', 'cost', 'REAL');
  ensureColumn(d, 'drug_batches', 'supplier_id', 'INTEGER');
  ensureColumn(d, 'drugs', 'reorder_level', 'INTEGER');
  ensureColumn(d, 'drugs', 'pregnancy_risk', 'INTEGER');
  ready = true;
}

function db() { init(); return require('../db').db; }

// ---- safety -------------------------------------------------------------
// Medicines that must not be handed to a pregnant patient without the doctor
// re-confirming. Small on purpose: the point is to catch the obvious ones.
// Allergy families: a patient says "penicillin", the shelf says "Amoxil 500".
const ALLERGY_FAMILIES = {
  penicillin: ['amox', 'amoxicillin', 'ampicillin', 'cloxacillin', 'piperacillin', 'augmentin', 'penicillin', 'penidure'],
  sulfa: ['sulfa', 'sulfamethoxazole', 'cotrimoxazole', 'septran', 'bactrim'],
  nsaid: ['ibuprofen', 'diclofenac', 'aceclofenac', 'naproxen', 'aspirin', 'ketorolac', 'nimesulide'],
  aspirin: ['aspirin', 'ecosprin', 'disprin'],
  cephalosporin: ['cefixime', 'ceftriaxone', 'cefuroxime', 'cephalexin', 'cefadroxil', 'taxim'],
  macrolide: ['azithromycin', 'azee', 'clarithromycin', 'erythromycin'],
  quinolone: ['ciprofloxacin', 'levofloxacin', 'ofloxacin', 'moxifloxacin'],
  paracetamol: ['paracetamol', 'acetaminophen', 'dolo', 'crocin', 'calpol'],
  codeine: ['codeine', 'tramadol'],
  iodine: ['iodine', 'povidone', 'betadine'],
};
const PREGNANCY_AVOID = ['isotretinoin', 'doxycycline', 'warfarin', 'methotrexate', 'misoprostol', 'atorvastatin', 'ramipril', 'enalapril', 'losartan', 'valproate', 'tramadol'];

function checkBasket(patientId, drugIds, opts = {}) {
  const d = db();
  const p = d.prepare('SELECT * FROM patients WHERE id=?').get(patientId) || {};
  const warnings = [];
  const drugs = (drugIds || []).map((id) => d.prepare('SELECT * FROM drugs WHERE id=?').get(id)).filter(Boolean);
  const allergyText = String(p.allergies || '').toLowerCase();
  const allergyList = allergyText.split(/[,;\/]|and/).map((s) => s.trim()).filter((s) => s.length > 2);

  drugs.forEach((dr) => {
    const hay = (dr.name + ' ' + (dr.generic || '')).toLowerCase();
    const hit = allergyList.find((a) => {
      if (hay.includes(a) || a.includes(hay.split(' ')[0])) return true;
      const fam = Object.keys(ALLERGY_FAMILIES).find((k) => a.includes(k));
      return fam ? ALLERGY_FAMILIES[fam].some((x) => hay.includes(x)) : false;
    });
    if (hit) warnings.push({ level: 'critical', drug: dr.name, code: 'allergy', message: `Patient ki allergy "${hit}" se milti hai. Ye dawa mat dein.` });
    if (Number(p.age) && Number(p.age) < 12 && /tablet|capsule/i.test(dr.form || '')) {
      warnings.push({ level: 'warn', drug: dr.name, code: 'paediatric', message: 'Bachche ke liye tablet/capsule hai, syrup ya weight-based dose confirm karein.' });
    }
    if ((p.gender || '').toLowerCase().startsWith('f') && Number(p.age) >= 15 && Number(p.age) <= 50 && PREGNANCY_AVOID.some((x) => hay.includes(x))) {
      warnings.push({ level: 'warn', drug: dr.name, code: 'pregnancy', message: 'Pregnancy mein ye dawa avoid hoti hai. Doctor se confirm karein.' });
    }
  });

  const generics = {};
  drugs.forEach((dr) => { const g = (dr.generic || dr.name || '').toLowerCase().trim(); if (g) generics[g] = (generics[g] || 0) + 1; });
  Object.entries(generics).forEach(([g, n]) => { if (n > 1) warnings.push({ level: 'warn', drug: g, code: 'duplicate', message: 'Same salt (duplicate therapy) do baar likhi gayi hai.' }); });

  // Same salt dispensed from this clinic in the last 30 days.
  try {
    const since = new Date(Date.now() - 30 * 86400000).toISOString().slice(0, 10);
    const past = d.prepare(`SELECT i.items FROM invoices i WHERE i.patient_id=? AND i.kind='pharmacy' AND date(i.created_at)>=?`).all(patientId, since);
    const pastNames = new Set();
    past.forEach((row) => (parse(row.items, []) || []).forEach((it) => pastNames.add(String(it.desc || '').toLowerCase())));
    drugs.forEach((dr) => {
      const base = String(dr.generic || dr.name || '').toLowerCase().trim();
      if (!base) return;
      const found = [...pastNames].find((n) => n.includes(base));
      if (found) warnings.push({ level: 'info', drug: dr.name, code: 'recent', message: 'Ye salt pichhle 30 din mein di ja chuki hai: ' + found + '.' });
    });
  } catch {}

  if (opts.pregnancyTest === 'positive') warnings.push({ level: 'critical', drug: '-', code: 'pregnancy_flag', message: 'Pregnancy test positive hai, dawa se pehle doctor confirm karein.' });
  return warnings;
}

// ---- stock in -----------------------------------------------------------
function receivePurchase(b) {
  const d = db();
  const items = (b.items || []).map((it) => {
    let drugId = it.drug_id;
    if (!drugId && it.name) {
      let dr = d.prepare('SELECT * FROM drugs WHERE lower(name)=lower(?)').get(it.name.trim());
      if (!dr) {
        const rid = d.prepare('INSERT INTO drugs(name,generic,form,strength,price,gst,mrp,stock) VALUES(?,?,?,?,?,?,?,0)')
          .run(it.name.trim(), it.generic || null, it.form || 'Tablet', it.strength || null, Number(it.mrp || it.cost || 0), Number(it.gst_pct === undefined ? 12 : it.gst_pct), Number(it.mrp || 0));
        dr = d.prepare('SELECT * FROM drugs WHERE id=?').get(rid.lastInsertRowid);
      }
      drugId = dr.id;
    }
    return {
      drug_id: drugId, name: it.name || null, batch_no: it.batch_no || 'B' + Date.now().toString().slice(-6),
      expiry: it.expiry || null, qty: Number(it.qty) || 0, cost: Number(it.cost) || 0,
      gst_pct: Number(it.gst_pct === undefined ? 12 : it.gst_pct), mrp: Number(it.mrp) || 0,
    };
  });
  const subtotal = items.reduce((s, x) => s + x.qty * x.cost, 0);
  const gst = items.reduce((s, x) => s + (x.qty * x.cost * x.gst_pct) / 100, 0);
  const total = Math.round((subtotal + gst) * 100) / 100;
  const r = d.prepare('INSERT INTO purchases(supplier_id,invoice_no,date,items,subtotal,gst,total,paid,status,note,created_by) VALUES(?,?,?,?,?,?,?,?,?,?,?)')
    .run(b.supplier_id || null, b.invoice_no || null, b.date || today(), J(items), Math.round(subtotal * 100) / 100, Math.round(gst * 100) / 100, total, Number(b.paid) || 0, (Number(b.paid) || 0) >= total ? 'paid' : 'unpaid', b.note || null, b.created_by || null);
  const purchaseId = r.lastInsertRowid;
  items.forEach((it) => {
    const existing = it.expiry ? d.prepare('SELECT * FROM drug_batches WHERE drug_id=? AND batch_no=? AND expiry=?').get(it.drug_id, it.batch_no, it.expiry) : null;
    if (existing) {
      d.prepare('UPDATE drug_batches SET qty=qty+?, cost=?, supplier_id=? WHERE id=?').run(it.qty, it.cost, b.supplier_id || null, existing.id);
    } else {
      d.prepare('INSERT INTO drug_batches(drug_id,batch_no,expiry,qty,reorder_level,cost,supplier_id) VALUES(?,?,?,?,?,?,?)')
        .run(it.drug_id, it.batch_no, it.expiry, it.qty, 20, it.cost, b.supplier_id || null);
    }
  });
  return d.prepare('SELECT * FROM purchases WHERE id=?').get(purchaseId);
}

function expiring(days) {
  const d = db();
  const limit = new Date(Date.now() + (days || 90) * 86400000).toISOString().slice(0, 10);
  const rows = d.prepare(`SELECT b.*, d.name, d.generic, d.price FROM drug_batches b JOIN drugs d ON d.id=b.drug_id
    WHERE b.qty>0 AND b.expiry IS NOT NULL AND b.expiry<=? ORDER BY b.expiry`).all(limit);
  return rows.map((r) => ({ ...r, value: Math.round(r.qty * (r.cost || r.price || 0) * 100) / 100, days_left: Math.round((new Date(r.expiry) - new Date()) / 86400000) }));
}

function payables() {
  const d = db();
  const rows = d.prepare(`SELECT p.supplier_id, s.name supplier, SUM(p.total) billed, SUM(p.paid) paid, SUM(p.total-p.paid) due, COUNT(*) bills
    FROM purchases p LEFT JOIN suppliers s ON s.id=p.supplier_id GROUP BY p.supplier_id ORDER BY due DESC`).all();
  return rows.map((r) => ({ ...r, billed: Math.round((r.billed || 0) * 100) / 100, paid: Math.round((r.paid || 0) * 100) / 100, due: Math.round((r.due || 0) * 100) / 100 }));
}

function mount(app, ctx) {
  const { auth } = ctx;

  app.get('/api/pharmacy/suppliers', auth(['admin', 'pharmacy']), (req, res) => res.json(db().prepare('SELECT * FROM suppliers ORDER BY name').all()));
  app.post('/api/pharmacy/suppliers', auth(['admin', 'pharmacy']), (req, res) => {
    const b = req.body || {};
    if (!b.name) return res.status(400).json({ error: 'Supplier name chahiye' });
    const d = db();
    const r = d.prepare('INSERT INTO suppliers(name,phone,gstin,address,terms) VALUES(?,?,?,?,?)').run(b.name, b.phone || null, b.gstin || null, b.address || null, b.terms || null);
    res.json(d.prepare('SELECT * FROM suppliers WHERE id=?').get(r.lastInsertRowid));
  });

  app.get('/api/pharmacy/purchases', auth(['admin', 'pharmacy']), (req, res) => {
    const d = db();
    const rows = d.prepare(`SELECT p.*, s.name supplier FROM purchases p LEFT JOIN suppliers s ON s.id=p.supplier_id ORDER BY p.id DESC LIMIT 200`).all();
    res.json(rows.map((r) => ({ ...r, items: parse(r.items, []) })));
  });

  app.post('/api/pharmacy/purchases', auth(['admin', 'pharmacy']), (req, res) => {
    const b = req.body || {};
    if (!Array.isArray(b.items) || !b.items.length) return res.status(400).json({ error: 'Kam se kam ek item chahiye' });
    const p = receivePurchase({ ...b, created_by: req.user.id });
    audit(db(), req.user.id, 'grn', 'purchase', p.id, 'supplier ' + (b.supplier_id || '-') + ' total ' + p.total);
    res.json({ ...p, items: parse(p.items, []) });
  });

  app.post('/api/pharmacy/purchases/:id/pay', auth(['admin', 'pharmacy']), (req, res) => {
    const d = db();
    const p = d.prepare('SELECT * FROM purchases WHERE id=?').get(req.params.id);
    if (!p) return res.status(404).json({ error: 'Not found' });
    const amt = Number((req.body || {}).amount) || 0;
    const paid = Math.min(Number(p.total), Number(p.paid) + amt);
    d.prepare('UPDATE purchases SET paid=?, status=? WHERE id=?').run(paid, paid >= Number(p.total) - 0.009 ? 'paid' : 'partial', p.id);
    audit(d, req.user.id, 'pay', 'purchase', p.id, amt);
    res.json(d.prepare('SELECT * FROM purchases WHERE id=?').get(p.id));
  });

  app.get('/api/pharmacy/payables', auth(['admin', 'pharmacy']), (req, res) => res.json({ suppliers: payables(), purchases: db().prepare("SELECT p.*, s.name supplier FROM purchases p LEFT JOIN suppliers s ON s.id=p.supplier_id WHERE p.status!='paid' ORDER BY p.date").all() }));

  app.get('/api/pharmacy/expiring', auth(['admin', 'pharmacy']), (req, res) => {
    const rows = expiring(Number(req.query.days) || 90);
    res.json({ days: Number(req.query.days) || 90, rows, value: Math.round(rows.reduce((s, r) => s + r.value, 0) * 100) / 100 });
  });

  app.post('/api/pharmacy/returns', auth(['admin', 'pharmacy']), (req, res) => {
    const b = req.body || {};
    const d = db();
    const items = [];
    let total = 0;
    (b.items || []).forEach((it) => {
      const batch = d.prepare('SELECT * FROM drug_batches WHERE id=?').get(it.batch_id);
      if (!batch) return;
      const qty = Math.min(Number(it.qty) || 0, batch.qty);
      if (qty <= 0) return;
      d.prepare('UPDATE drug_batches SET qty=qty-? WHERE id=?').run(qty, batch.id);
      const amount = Math.round(qty * (batch.cost || 0) * 100) / 100;
      total += amount;
      items.push({ batch_id: batch.id, drug_id: batch.drug_id, batch_no: batch.batch_no, qty, amount });
    });
    const r = d.prepare('INSERT INTO purchase_returns(supplier_id,purchase_id,date,items,total,note,created_by) VALUES(?,?,?,?,?,?,?)')
      .run(b.supplier_id || null, b.purchase_id || null, b.date || today(), J(items), Math.round(total * 100) / 100, b.note || null, req.user.id);
    audit(d, req.user.id, 'return', 'purchase_return', r.lastInsertRowid, 'value ' + total);
    res.json({ id: r.lastInsertRowid, items, total: Math.round(total * 100) / 100 });
  });

  app.get('/api/pharmacy/stock-value', auth(['admin', 'pharmacy']), (req, res) => {
    const d = db();
    const rows = d.prepare('SELECT b.*, d.name, d.price FROM drug_batches b JOIN drugs d ON d.id=b.drug_id').all();
    const atCost = rows.reduce((s, r) => s + r.qty * (r.cost || 0), 0);
    const atMrp = rows.reduce((s, r) => s + r.qty * (r.price || 0), 0);
    const dead = rows.filter((r) => r.expiry && r.expiry < today() && r.qty > 0);
    res.json({ at_cost: Math.round(atCost * 100) / 100, at_mrp: Math.round(atMrp * 100) / 100, batches: rows.length, expired_batches: dead.length, expired_value: Math.round(dead.reduce((s, r) => s + r.qty * (r.cost || 0), 0) * 100) / 100 });
  });

  app.get('/api/pharmacy/orders/:id/dispense-check', auth(['pharmacy', 'doctor', 'admin']), (req, res) => {
    const d = db();
    const o = d.prepare('SELECT * FROM pharmacy_orders WHERE id=?').get(req.params.id);
    if (!o) return res.status(404).json({ error: 'Order not found' });
    const rx = d.prepare('SELECT * FROM prescriptions WHERE id=?').get(o.prescription_id);
    const ids = (parse(rx.items, []) || []).map((i) => i.drug_id);
    res.json({ patient_id: o.patient_id, warnings: checkBasket(o.patient_id, ids) });
  });

  app.post('/api/pharmacy/safety-check', auth(['pharmacy', 'doctor', 'nurse', 'admin']), (req, res) => {
    const { patient_id, drug_ids, pregnancy_test } = req.body || {};
    res.json({ warnings: checkBasket(patient_id, drug_ids || [], { pregnancyTest: pregnancy_test }) });
  });

  app.get('/api/pharmacy/export/expiring.csv', auth(['admin', 'pharmacy']), (req, res) => {
    const rows = expiring(Number(req.query.days) || 90);
    res.type('text/csv').setHeader('Content-Disposition', 'attachment; filename="expiring-stock.csv"');
    res.send(csv([['Drug', 'Batch', 'Expiry', 'Qty', 'Cost', 'Value', 'Days left'], ...rows.map((r) => [r.name, r.batch_no, r.expiry, r.qty, r.cost, r.value, r.days_left])]));
  });
}

module.exports = { mount, checkBasket, receivePurchase, expiring, payables, PREGNANCY_AVOID, ALLERGY_FAMILIES };
