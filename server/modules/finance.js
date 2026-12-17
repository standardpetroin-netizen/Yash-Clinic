// Money out (expenses), profit and loss, day book and the exports a CA asks for:
// GSTR-1 rate summary, HSN summary, TDS register, Tally day book.
const { J, parse, today, audit, ensureTable, ensureColumn, csv, money } = require('./util');

const CATEGORIES = ['Rent', 'Salaries', 'Electricity', 'Water', 'Internet & phone', 'Medical consumables', 'Pharmacy purchase', 'Lab reagents', 'Housekeeping', 'Maintenance & AMC', 'Marketing', 'Software', 'Transport', 'Professional fees', 'Printing & stationery', 'GST & taxes', 'Loan EMI', 'Miscellaneous'];
const MODES = ['cash', 'upi', 'card', 'bank', 'cheque'];

let ready = false;
function init() {
  if (ready) return;
  const d = require('../db').db;
  ensureTable(d, 'expenses', `(
    id INTEGER PRIMARY KEY AUTOINCREMENT, date TEXT, category TEXT, vendor TEXT, note TEXT,
    amount REAL DEFAULT 0, gst REAL DEFAULT 0, mode TEXT DEFAULT 'cash', paid_by TEXT,
    branch_id INTEGER, attachment TEXT, created_by INTEGER, created_at TEXT DEFAULT CURRENT_TIMESTAMP
  )`);
  ensureTable(d, 'vendors', `(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT, phone TEXT, gstin TEXT, kind TEXT, address TEXT, active INTEGER DEFAULT 1)`);
  ready = true;
}

function db() { init(); return require('../db').db; }

// Revenue rows and their GST split, shared by every report below.
function revenue(from, to) {
  const rows = db().prepare(`SELECT i.*, p.name patient_name, p.uhid FROM invoices i LEFT JOIN patients p ON p.id=i.patient_id
    WHERE date(i.created_at) BETWEEN ? AND ? ORDER BY i.id`).all(from, to);
  return rows.map((r) => {
    const items = parse(r.items, []) || [];
    const payments = parse(r.payments, []) || [];
    const gstRate = Number(r.gst) > 0 ? Math.round((Number(r.gst) / Math.max(1, Number(r.subtotal) - Number(r.discount || 0))) * 100) : 0;
    return { ...r, items, payments, gst_rate: gstRate, taxable: Math.round((Number(r.total) - Number(r.gst)) * 100) / 100 };
  });
}

function pnl(from, to) {
  const d = db();
  const rev = revenue(from, to);
  const exp = d.prepare('SELECT * FROM expenses WHERE date BETWEEN ? AND ? ORDER BY date DESC').all(from, to);
  const billed = rev.reduce((s, r) => s + Number(r.total || 0), 0);
  const gstCollected = rev.reduce((s, r) => s + Number(r.gst || 0), 0);
  const collected = rev.reduce((s, r) => s + Number(r.paid || 0), 0);
  const due = Math.round((billed - collected) * 100) / 100;
  const spent = exp.reduce((s, e) => s + Number(e.amount || 0) + Number(e.gst || 0), 0);
  const byCategory = {};
  exp.forEach((e) => { byCategory[e.category || 'Miscellaneous'] = Math.round(((byCategory[e.category || 'Miscellaneous'] || 0) + Number(e.amount || 0) + Number(e.gst || 0)) * 100) / 100; });
  const byMode = {};
  rev.forEach((r) => r.payments.forEach((p) => { const k = String(p.mode || 'cash').toLowerCase(); byMode[k] = Math.round(((byMode[k] || 0) + Number(p.amount || 0)) * 100) / 100; }));
  const byDay = {};
  rev.forEach((r) => { const k = String(r.created_at || '').slice(0, 10); byDay[k] = byDay[k] || { date: k, billed: 0, collected: 0 }; byDay[k].billed += Number(r.total || 0); byDay[k].collected += Number(r.paid || 0); });
  exp.forEach((e) => { const k = e.date; byDay[k] = byDay[k] || { date: k, billed: 0, collected: 0 }; byDay[k].expense = (byDay[k].expense || 0) + Number(e.amount || 0) + Number(e.gst || 0); });
  const serviceMix = {};
  rev.forEach((r) => { const k = r.kind || 'opd'; serviceMix[k] = Math.round(((serviceMix[k] || 0) + Number(r.total || 0)) * 100) / 100; });
  return {
    from, to,
    revenue: { billed: Math.round(billed * 100) / 100, collected: Math.round(collected * 100) / 100, due, gst_collected: Math.round(gstCollected * 100) / 100, invoices: rev.length },
    expenses: { total: Math.round(spent * 100) / 100, count: exp.length, by_category: byCategory },
    net: Math.round((collected - spent) * 100) / 100,
    margin_pct: collected > 0 ? Math.round(((collected - spent) / collected) * 1000) / 10 : 0,
    by_mode: byMode,
    by_day: Object.values(byDay).sort((a, b) => a.date.localeCompare(b.date)),
    service_mix: serviceMix,
    recent_expenses: exp.slice(0, 20),
  };
}

function gstr1(month) {
  const rows = db().prepare(`SELECT i.*, p.name patient_name, p.uhid FROM invoices i LEFT JOIN patients p ON p.id=i.patient_id
    WHERE substr(i.created_at,1,7)=? ORDER BY i.id`).all(month);
  const buckets = {};
  rows.forEach((r) => {
    const taxable = Math.round((Number(r.total) - Number(r.gst)) * 100) / 100;
    const rate = Number(r.gst) > 0 && taxable > 0 ? Math.round((Number(r.gst) / taxable) * 100) : 0;
    const b2b = !!(r.gstin || r.panel);
    const key = (b2b ? 'B2B' : 'B2C') + '|' + rate;
    buckets[key] = buckets[key] || { section: b2b ? 'B2B' : 'B2C', rate, taxable: 0, cgst: 0, sgst: 0, invoices: 0 };
    buckets[key].taxable += taxable; buckets[key].cgst += Number(r.gst) / 2; buckets[key].sgst += Number(r.gst) / 2; buckets[key].invoices++;
  });
  const lines = Object.values(buckets).map((b) => ({ ...b, taxable: Math.round(b.taxable * 100) / 100, cgst: Math.round(b.cgst * 100) / 100, sgst: Math.round(b.sgst * 100) / 100, igst: 0 }))
    .sort((a, b) => a.section.localeCompare(b.section) || a.rate - b.rate);
  const total = lines.reduce((s, l) => ({ taxable: s.taxable + l.taxable, cgst: s.cgst + l.cgst, sgst: s.sgst + l.sgst }), { taxable: 0, cgst: 0, sgst: 0 });
  return { month, place_of_supply: 'Madhya Pradesh (23)', lines, total: { taxable: Math.round(total.taxable * 100) / 100, cgst: Math.round(total.cgst * 100) / 100, sgst: Math.round(total.sgst * 100) / 100 }, invoices: rows.length };
}

function hsn(month) {
  const rows = db().prepare('SELECT * FROM invoices WHERE substr(created_at,1,7)=?').all(month);
  const map = {};
  rows.forEach((r) => {
    (parse(r.items, []) || []).forEach((it) => {
      const code = it.hsn || it.hsn_code || (r.kind === 'pharmacy' ? '3004' : '9993');
      const amount = Number(it.amount !== undefined ? it.amount : (it.qty || 1) * (it.rate || 0));
      const rate = Number(it.gst_pct || 0);
      const key = code + '|' + rate;
      map[key] = map[key] || { hsn: code, rate, taxable: 0, cgst: 0, sgst: 0, qty: 0 };
      map[key].taxable += amount; map[key].cgst += (amount * rate) / 200; map[key].sgst += (amount * rate) / 200; map[key].qty += Number(it.qty || 1);
    });
  });
  return Object.values(map).map((x) => ({ ...x, taxable: Math.round(x.taxable * 100) / 100, cgst: Math.round(x.cgst * 100) / 100, sgst: Math.round(x.sgst * 100) / 100 })).sort((a, b) => b.taxable - a.taxable);
}

function tdsRegister(fy) {
  // fy like 2026-27 -> Apr 2026 to Mar 2027
  const start = (fy || '').slice(0, 4) || String(new Date().getFullYear());
  const from = start + '-04-01'; const to = (Number(start) + 1) + '-03-31';
  let slips = [];
  try { slips = db().prepare('SELECT p.*, u.name, u.pan FROM payslips p JOIN users u ON u.id=p.user_id WHERE p.month BETWEEN ? AND ?').all(start + '-04', (Number(start) + 1) + '-03'); } catch {}
  const byPerson = {};
  slips.forEach((s) => {
    const det = parse(s.detail || s.details, {}) || {};
    const tds = Number((det.deductions || {}).tds || 0);
    if (tds <= 0) return;
    byPerson[s.name] = byPerson[s.name] || { name: s.name, pan: s.pan || '', months: 0, gross: 0, tds: 0 };
    byPerson[s.name].months++; byPerson[s.name].gross += Number(s.gross || 0); byPerson[s.name].tds += tds;
  });
  return { fy: start + '-' + String(Number(start) + 1).slice(2), from, to, section: '192B salary', rows: Object.values(byPerson) };
}

function daybook(date) {
  const d = db();
  const rev = revenue(date, date);
  const exp = d.prepare('SELECT * FROM expenses WHERE date=?').all(date);
  const modes = {};
  rev.forEach((r) => r.payments.forEach((p) => { const k = String(p.mode || 'cash').toLowerCase(); modes[k] = Math.round(((modes[k] || 0) + Number(p.amount || 0)) * 100) / 100; }));
  const cashOut = exp.filter((e) => (e.mode || 'cash') === 'cash').reduce((s, e) => s + Number(e.amount || 0) + Number(e.gst || 0), 0);
  return {
    date,
    invoices: rev.map((r) => ({ id: r.id, patient: r.patient_name || 'Walk-in', kind: r.kind, total: r.total, paid: r.paid, status: r.status })),
    payments_by_mode: modes,
    expenses: exp,
    cash_in: modes.cash || 0,
    cash_out: Math.round(cashOut * 100) / 100,
    cash_closing: Math.round(((modes.cash || 0) - cashOut) * 100) / 100,
    billed: Math.round(rev.reduce((s, r) => s + Number(r.total || 0), 0) * 100) / 100,
    collected: Math.round(rev.reduce((s, r) => s + Number(r.paid || 0), 0) * 100) / 100,
  };
}

function mount(app, ctx) {
  const { auth } = ctx;

  app.get('/api/expenses', auth(['admin', 'reception']), (req, res) => {
    const d = db();
    const from = req.query.from || today().slice(0, 8) + '01'; const to = req.query.to || today();
    let sql = 'SELECT e.*, u.name created_by_name FROM expenses e LEFT JOIN users u ON u.id=e.created_by WHERE e.date BETWEEN ? AND ?';
    const a = [from, to];
    if (req.query.category) { sql += ' AND e.category=?'; a.push(req.query.category); }
    res.json({ categories: CATEGORIES, modes: MODES, rows: d.prepare(sql + ' ORDER BY e.date DESC, e.id DESC').all(...a) });
  });

  app.post('/api/expenses', auth(['admin', 'reception']), (req, res) => {
    const b = req.body || {};
    if (!b.amount) return res.status(400).json({ error: 'Amount chahiye' });
    const d = db();
    const r = d.prepare('INSERT INTO expenses(date,category,vendor,note,amount,gst,mode,paid_by,attachment,created_by) VALUES(?,?,?,?,?,?,?,?,?,?)')
      .run(b.date || today(), b.category || 'Miscellaneous', b.vendor || null, b.note || null, Number(b.amount) || 0, Number(b.gst) || 0, b.mode || 'cash', b.paid_by || req.user.name, b.attachment || null, req.user.id);
    audit(d, req.user.id, 'create', 'expense', r.lastInsertRowid, b.category + ' ' + b.amount);
    res.json(d.prepare('SELECT * FROM expenses WHERE id=?').get(r.lastInsertRowid));
  });

  app.put('/api/expenses/:id', auth(['admin']), (req, res) => {
    const b = req.body || {}; const d = db();
    const e = d.prepare('SELECT * FROM expenses WHERE id=?').get(req.params.id);
    if (!e) return res.status(404).json({ error: 'Not found' });
    d.prepare('UPDATE expenses SET date=?,category=?,vendor=?,note=?,amount=?,gst=?,mode=? WHERE id=?')
      .run(b.date || e.date, b.category || e.category, b.vendor === undefined ? e.vendor : b.vendor, b.note === undefined ? e.note : b.note, b.amount === undefined ? e.amount : Number(b.amount), b.gst === undefined ? e.gst : Number(b.gst), b.mode || e.mode, e.id);
    audit(d, req.user.id, 'update', 'expense', e.id);
    res.json(d.prepare('SELECT * FROM expenses WHERE id=?').get(e.id));
  });

  app.delete('/api/expenses/:id', auth(['admin']), (req, res) => {
    const d = db();
    d.prepare('DELETE FROM expenses WHERE id=?').run(req.params.id);
    audit(d, req.user.id, 'delete', 'expense', req.params.id);
    res.json({ ok: true });
  });

  app.get('/api/finance/pnl', auth(['admin']), (req, res) => {
    const from = req.query.from || today().slice(0, 8) + '01'; const to = req.query.to || today();
    res.json(pnl(from, to));
  });

  app.get('/api/finance/daybook', auth(['admin', 'reception']), (req, res) => res.json(daybook(req.query.date || today())));

  app.get('/api/finance/gstr1', auth(['admin']), (req, res) => {
    const month = req.query.month || today().slice(0, 7);
    const data = gstr1(month);
    if (req.query.format === 'csv') {
      const rows = [['Section', 'Rate %', 'Taxable value', 'CGST', 'SGST', 'Invoices'], ...data.lines.map((l) => [l.section, l.rate, l.taxable, l.cgst, l.sgst, l.invoices]), ['TOTAL', '', data.total.taxable, data.total.cgst, data.total.sgst, data.invoices]];
      res.type('text/csv').setHeader('Content-Disposition', 'attachment; filename="GSTR1-' + month + '.csv"');
      return res.send(csv(rows));
    }
    res.json(data);
  });

  app.get('/api/finance/hsn', auth(['admin']), (req, res) => {
    const month = req.query.month || today().slice(0, 7);
    const rows = hsn(month);
    if (req.query.format === 'csv') {
      res.type('text/csv').setHeader('Content-Disposition', 'attachment; filename="HSN-' + month + '.csv"');
      return res.send(csv([['HSN', 'Rate %', 'Qty', 'Taxable', 'CGST', 'SGST'], ...rows.map((r) => [r.hsn, r.rate, r.qty, r.taxable, r.cgst, r.sgst])]));
    }
    res.json({ month, rows });
  });

  app.get('/api/finance/tds', auth(['admin']), (req, res) => {
    const data = tdsRegister(req.query.fy);
    if (req.query.format === 'csv') {
      res.type('text/csv').setHeader('Content-Disposition', 'attachment; filename="TDS-' + data.fy + '.csv"');
      return res.send(csv([['Name', 'PAN', 'Months', 'Gross', 'TDS'], ...data.rows.map((r) => [r.name, r.pan, r.months, r.gross, r.tds])]));
    }
    res.json(data);
  });

  app.get('/api/finance/daybook.csv', auth(['admin']), (req, res) => {
    const b = daybook(req.query.date || today());
    res.type('text/csv').setHeader('Content-Disposition', 'attachment; filename="daybook-' + b.date + '.csv"');
    res.send(csv([['Invoice', 'Patient', 'Kind', 'Total', 'Paid', 'Status'], ...b.invoices.map((i) => [i.id, i.patient, i.kind, i.total, i.paid, i.status]), [], ['Expense', 'Category', 'Vendor', 'Amount', 'GST', 'Mode'], ...b.expenses.map((e) => [e.id, e.category, e.vendor || '', e.amount, e.gst, e.mode]), [], ['Cash closing', b.cash_closing]]));
  });

  // One screen of numbers for the app's money tab.
  app.get('/api/finance/overview', auth(['admin']), (req, res) => {
    const to = today(); const from = to.slice(0, 8) + '01';
    const p = pnl(from, to);
    const month = to.slice(0, 7);
    res.json({ month, pnl: p, gstr1: gstr1(month), top_expenses: Object.entries(p.expenses.by_category).sort((a, b) => b[1] - a[1]).slice(0, 6) });
  });
}

module.exports = { mount, pnl, gstr1, hsn, tdsRegister, daybook, CATEGORIES };
