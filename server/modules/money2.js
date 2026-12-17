// Money that has to balance: GST credit notes and refunds, doctor payouts with
// 194J TDS and statements, claim/panel ageing, where patients come from, and the
// Google-review ask after a visit.
const { PDF } = require('./pdf');
const { J, parse, today, nowIso, audit, ensureTable, ensureColumn, csv, pdfHeaders, inr, money } = require('./util');

function db() { return require('../db').db; }
let ready = false;
function init() {
  if (ready) return;
  const d = db();
  ensureTable(d, 'credit_notes', `(id INTEGER PRIMARY KEY AUTOINCREMENT, invoice_id INTEGER, note_no TEXT UNIQUE, note_date TEXT,
    reason TEXT, items TEXT, taxable REAL, cgst REAL, sgst REAL, total REAL, mode TEXT, refund_ref TEXT,
    restock INTEGER DEFAULT 0, created_by INTEGER, created_at TEXT DEFAULT CURRENT_TIMESTAMP)`);
  ensureTable(d, 'doctor_payouts', `(id INTEGER PRIMARY KEY AUTOINCREMENT, doctor_id INTEGER, month TEXT, gross REAL, tds REAL,
    net REAL, paid_on TEXT, mode TEXT, ref TEXT, statement_no TEXT, note TEXT, created_by INTEGER, created_at TEXT DEFAULT CURRENT_TIMESTAMP)`);
  ensureTable(d, 'review_asks', `(id INTEGER PRIMARY KEY AUTOINCREMENT, patient_id INTEGER, visit_id INTEGER, sent_on TEXT,
    channel TEXT, status TEXT DEFAULT 'sent', link TEXT, created_by INTEGER, created_at TEXT DEFAULT CURRENT_TIMESTAMP)`);
  d.exec('CREATE INDEX IF NOT EXISTS idx_credit_invoice ON credit_notes(invoice_id)');
  ready = true;
}

const fyOf = (date) => {
  const dt = new Date(String(date || today()) + 'T00:00:00Z');
  const y = dt.getUTCMonth() >= 3 ? dt.getUTCFullYear() : dt.getUTCFullYear() - 1;
  return `${y}-${String((y + 1) % 100).padStart(2, '0')}`;
};

const nextNoteNo = () => {
  const d = db();
  const ym = today().slice(0, 7).replace('-', '');
  const n = d.prepare("SELECT COUNT(*) c FROM credit_notes WHERE note_no LIKE ?").get('CN-' + ym + '-%').c + 1;
  return `CN-${ym}-${String(n).padStart(4, '0')}`;
};

// GST is split on the invoice's own ratio so the credit note mirrors the bill.
function splitGst(invoice, taxable) {
  const totalTaxable = Number(invoice.subtotal || 0) - Number(invoice.discount || 0);
  const ratio = totalTaxable > 0 ? Number(invoice.gst || 0) / totalTaxable : 0;
  const gst = Math.round(taxable * ratio * 100) / 100;
  return { gst, cgst: Math.round(gst / 2 * 100) / 100, sgst: Math.round((gst - Math.round(gst / 2 * 100) / 100) * 100) / 100 };
}

function mount(app, ctx) {
  const { auth, notify } = ctx;
  init();

  // ---- credit note / refund -------------------------------------------------
  app.post('/api/invoices/:id/credit-note', auth(['admin', 'reception']), (req, res) => {
    init();
    const d = db();
    const inv = d.prepare('SELECT * FROM invoices WHERE id=?').get(Number(req.params.id));
    if (!inv) return res.status(404).json({ error: 'Invoice nahi mila' });
    const b = req.body || {};
    const items = Array.isArray(b.items) && b.items.length ? b.items : null;
    const amount = Number(b.amount || 0);
    const taxable = items ? items.reduce((s, i) => s + Number(i.amount || 0), 0) : amount;
    if (!taxable || taxable <= 0) return res.status(400).json({ error: 'Amount ya items chahiye' });
    const already = d.prepare('SELECT COALESCE(SUM(total),0) t FROM credit_notes WHERE invoice_id=?').get(inv.id).t;
    const cap = Number(inv.total || 0) - already;
    if (taxable > cap + 0.01) return res.status(400).json({ error: `Sirf ${money(cap)} tak credit note ban sakta hai` });
    if (!b.reason) return res.status(400).json({ error: 'Refund ki wajah likhein' });
    const g = splitGst(inv, taxable);
    const total = Math.round((taxable + g.gst) * 100) / 100;
    const no = nextNoteNo();
    const r = d.prepare('INSERT INTO credit_notes(invoice_id,note_no,note_date,reason,items,taxable,cgst,sgst,total,mode,refund_ref,restock,created_by) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)')
      .run(inv.id, no, b.note_date || today(), b.reason, J(items || [{ desc: b.reason, amount: taxable }]), taxable, g.cgst, g.sgst, total, b.mode || 'cash', b.refund_ref || null, b.restock ? 1 : 0, req.user.id);
    const paid = Number(inv.paid || 0) - total;
    const status = paid <= 0 ? 'refunded' : paid < Number(inv.total || 0) ? 'partial' : inv.status;
    d.prepare('UPDATE invoices SET paid=?, status=? WHERE id=?').run(Math.max(0, paid), status, inv.id);
    audit(req.user.id, 'credit-note', 'invoice', inv.id, `${no} ${total}`);
    res.json({ ok: true, id: r.lastInsertRowid, note_no: no, total, taxable, cgst: g.cgst, sgst: g.sgst });
  });
  app.get('/api/credit-notes', auth(['admin', 'reception']), (req, res) => {
    init();
    const d = db();
    const from = req.query.from || today().slice(0, 8) + '01';
    const rows = d.prepare(`SELECT c.*, i.id AS invoice_no, p.name patient, p.uhid, u.name by_name FROM credit_notes c
      LEFT JOIN invoices i ON i.id=c.invoice_id LEFT JOIN patients p ON p.id=i.patient_id LEFT JOIN users u ON u.id=c.created_by
      WHERE c.note_date >= ? ORDER BY c.id DESC`).all(from);
    res.json({ rows: rows.map((r) => ({ ...r, items: parse(r.items, []) })), total: rows.reduce((s, r) => s + Number(r.total || 0), 0) });
  });
  app.get('/api/credit-notes/:id/pdf', auth(['admin', 'reception']), (req, res) => {
    const d = db();
    const c = d.prepare('SELECT * FROM credit_notes WHERE id=?').get(Number(req.params.id));
    if (!c) return res.status(404).json({ error: 'Not found' });
    const inv = d.prepare('SELECT *, id AS invoice_no FROM invoices WHERE id=?').get(c.invoice_id) || {};
    const p = d.prepare('SELECT * FROM patients WHERE id=?').get(inv.patient_id) || {};
    const clinic = d.prepare('SELECT * FROM clinics WHERE id=1').get() || {};
    const doc = new PDF({ size: 'A4', margin: 46 });
    const W = doc.width - 92;
    doc.badge(46, 34, 24);
    doc.text(clinic.name || 'Yash Clinic', 78, 42, { size: 16, bold: true });
    doc.text(clinic.address || '', 78, 58, { size: 8, color: [0.36, 0.44, 0.57] });
    doc.text(`GSTIN ${clinic.gstin || ''}`, 78, 70, { size: 8, color: [0.36, 0.44, 0.57] });
    doc.text('CREDIT NOTE', doc.width - 160, 46, { size: 14, bold: true, color: [0.7, 0.11, 0.12] });
    doc.text(c.note_no, doc.width - 160, 64, { size: 9, color: [0.36, 0.44, 0.57] });
    doc.text(String(c.note_date), doc.width - 160, 78, { size: 9, color: [0.36, 0.44, 0.57] });
    doc.hr(46, 96, doc.width - 46);
    doc.text(`Against invoice #${inv.invoice_no || inv.id}`, 46, 114, { size: 10, bold: true });
    doc.text(`${p.name || ''}   UHID ${p.uhid || ''}   ${p.phone || ''}`, 46, 130, { size: 9 });
    doc.text(`Reason: ${c.reason}`, 46, 146, { size: 9 });
    let y = 170;
    doc.table({ x: 46, y, widths: [W * 0.64, W * 0.36], header: ['Description', 'Amount'], rows: parse(c.items, []).map((i) => [i.desc || i.name || 'Refund', Number(i.amount || 0).toFixed(2)]), size: 9 });
    y = doc.y + 12;
    const lines = [['Taxable value', c.taxable], ['CGST', c.cgst], ['SGST', c.sgst], ['Total credit', c.total]];
    lines.forEach(([k, v], i) => {
      doc.text(k, W - 60, y + i * 15, { size: 9, align: 'right', color: k === 'Total credit' ? [0.05, 0.31, 0.64] : [0.36, 0.44, 0.57], bold: k === 'Total credit' });
      doc.text(Number(v || 0).toFixed(2), doc.width - 46, y + i * 15, { size: k === 'Total credit' ? 10.5 : 9, align: 'right', bold: k === 'Total credit' });
    });
    doc.text(`Refund mode: ${c.mode || 'cash'}${c.refund_ref ? ' • Ref ' + c.refund_ref : ''}`, 46, y + 72, { size: 9 });
    doc.text('This credit note reverses the GST charged on the original invoice.', 46, doc.height - 60, { size: 7.5, color: [0.55, 0.63, 0.74] });
    pdfHeaders(res, `${c.note_no}.pdf`);
    res.send(doc.build());
  });

  // ---- doctor payouts + 194J TDS --------------------------------------------
  const tdsRate = () => {
    const row = db().prepare("SELECT value FROM settings WHERE key='tds'").get();
    const cfg = row ? parse(row.value, {}) : {};
    return { rate: Number(cfg.rate || 10), threshold: Number(cfg.threshold || 30000) };
  };
  const computed = (doctorId, month) => {
    const d = db();
    const doc = d.prepare('SELECT * FROM users WHERE id=?').get(doctorId);
    if (!doc) return null;
    const inv = d.prepare("SELECT COALESCE(SUM(total),0) s, COUNT(*) c FROM invoices WHERE doctor_id=? AND kind='opd' AND substr(created_at,1,7)=?").get(doctorId, month);
    const labRef = d.prepare('SELECT COUNT(*) c FROM lab_orders WHERE doctor_id=? AND substr(created_at,1,7)=?').get(doctorId, month).c;
    const gross = Math.round(doc.commission_type === 'percent' ? inv.s * doc.commission_value / 100
      : doc.commission_type === 'per_patient' ? inv.c * doc.commission_value : Number(doc.salary || 0));
    const { rate, threshold } = tdsRate();
    const fy = fyOf(month + '-15');
    const paidThisFy = d.prepare('SELECT COALESCE(SUM(gross),0) g FROM doctor_payouts WHERE doctor_id=? AND substr(paid_on,1,7) BETWEEN ? AND ?')
      .get(doctorId, fy.slice(0, 4) + '-04', fy.slice(5) + '-03').g;
    const tds = gross + paidThisFy > threshold ? Math.round(gross * rate / 100) : 0;
    return { doctor_id: doc.id, name: doc.name, pan: doc.pan || null, month, consultations: inv.c, revenue: inv.s, lab_referrals: labRef, gross, tds, net: gross - tds, rate, threshold, fy };
  };
  app.get('/api/doctor-payouts', auth(['admin']), (req, res) => {
    init();
    const month = req.query.month || today().slice(0, 7);
    const docs = db().prepare("SELECT id FROM users WHERE role='doctor'").all();
    res.json(docs.map((x) => computed(x.id, month)).filter(Boolean));
  });
  app.post('/api/doctor-payouts/run', auth(['admin']), (req, res) => {
    init();
    const d = db();
    const month = (req.body || {}).month || today().slice(0, 7);
    const docs = d.prepare("SELECT id FROM users WHERE role='doctor' AND active=1").all();
    const done = [];
    docs.forEach((x) => {
      if (d.prepare('SELECT id FROM doctor_payouts WHERE doctor_id=? AND month=?').get(x.id, month)) return;
      const c = computed(x.id, month);
      if (!c || c.gross <= 0) return;
      const no = `PS-${month.replace('-', '')}-${String(x.id).padStart(3, '0')}`;
      d.prepare('INSERT INTO doctor_payouts(doctor_id,month,gross,tds,net,paid_on,mode,statement_no,created_by) VALUES(?,?,?,?,?,?,?,?,?)')
        .run(x.id, month, c.gross, c.tds, c.net, (req.body || {}).paid_on || today(), (req.body || {}).mode || 'bank', no, req.user.id);
      done.push({ ...c, statement_no: no });
    });
    audit(req.user.id, 'payout-run', 'doctor_payouts', null, month);
    res.json({ ok: true, month, count: done.length, rows: done });
  });
  app.get('/api/doctor-payouts/register', auth(['admin']), (req, res) => {
    init();
    const fy = req.query.fy || fyOf(today());
    const rows = db().prepare(`SELECT p.*, u.name, u.pan FROM doctor_payouts p JOIN users u ON u.id=p.doctor_id
      WHERE p.month BETWEEN ? AND ? ORDER BY p.month DESC, u.name`).all(fy.slice(0, 4) + '-04', fy.slice(5) + '-03');
    res.json({ fy, rows, gross: rows.reduce((s, r) => s + r.gross, 0), tds: rows.reduce((s, r) => s + r.tds, 0), net: rows.reduce((s, r) => s + r.net, 0) });
  });
  app.get('/api/doctor-payouts/:id/statement.pdf', auth(['admin', 'doctor']), (req, res) => {
    const d = db();
    const row = d.prepare('SELECT p.*, u.name, u.pan, u.specialty, u.reg_no FROM doctor_payouts p JOIN users u ON u.id=p.doctor_id WHERE p.id=?').get(Number(req.params.id));
    if (!row) return res.status(404).json({ error: 'Not found' });
    const clinic = d.prepare('SELECT * FROM clinics WHERE id=1').get() || {};
    const doc = new PDF({ size: 'A4', margin: 46 });
    const W = doc.width - 92;
    doc.badge(46, 34, 24);
    doc.text(clinic.name || 'Yash Clinic', 78, 42, { size: 16, bold: true });
    doc.text(clinic.address || '', 78, 58, { size: 8, color: [0.36, 0.44, 0.57] });
    doc.text('CONSULTANT PAYOUT STATEMENT', 46, 100, { size: 13, bold: true, color: [0.05, 0.31, 0.64] });
    doc.text(`${row.statement_no} • ${row.month}`, doc.width - 200, 100, { size: 9, color: [0.36, 0.44, 0.57] });
    doc.hr(46, 112, doc.width - 46);
    doc.text(row.name, 46, 134, { size: 12, bold: true });
    doc.text(`${row.specialty || ''}${row.reg_no ? ' • Reg. ' + row.reg_no : ''}${row.pan ? ' • PAN ' + row.pan : ''}`, 46, 150, { size: 9, color: [0.36, 0.44, 0.57] });
    const rows = [
      ['Professional fee (gross)', row.gross],
      ['TDS u/s 194J', -row.tds],
      ['Net payable', row.net],
    ];
    let y = 180;
    doc.table({ x: 46, y, widths: [W * 0.7, W * 0.3], header: ['Particulars', 'Amount (Rs)'], rows: rows.map(([k, v]) => [k, Number(v).toFixed(2)]), size: 10 });
    y = doc.y + 18;
    doc.text(`Paid on ${row.paid_on || '-'} by ${row.mode || 'bank'}${row.ref ? ' • Ref ' + row.ref : ''}`, 46, y, { size: 9 });
    doc.text('TDS is deposited under section 194J and reflected in Form 26Q.', 46, y + 16, { size: 8, color: [0.55, 0.63, 0.74] });
    doc.text('Authorised signatory', doc.width - 180, doc.height - 90, { size: 9 });
    doc.hr(doc.width - 200, doc.height - 100, doc.width - 46);
    pdfHeaders(res, `${row.statement_no}.pdf`);
    res.send(doc.build());
  });
  app.get('/api/finance/tds26q', auth(['admin']), (req, res) => {
    init();
    const fy = req.query.fy || fyOf(today());
    const rows = db().prepare(`SELECT u.name, u.pan, p.month, p.gross, p.tds FROM doctor_payouts p JOIN users u ON u.id=p.doctor_id
      WHERE p.month BETWEEN ? AND ? AND p.tds > 0 ORDER BY u.name, p.month`).all(fy.slice(0, 4) + '-04', fy.slice(5) + '-03');
    const body = csv([['Deductee', 'PAN', 'Month', 'Amount paid', 'TDS 194J', 'Section'], ...rows.map((r) => [r.name, r.pan || '', r.month, r.gross, r.tds, '194J'])]);
    res.setHeader('content-type', 'text/csv; charset=utf-8');
    res.setHeader('content-disposition', `attachment; filename="26q-${fy}.csv"`);
    res.send(body);
  });

  // ---- ageing ---------------------------------------------------------------
  app.get('/api/claims/aging', auth(['admin']), (req, res) => {
    init();
    try { require('./claims').init(); } catch (_) {}
    let rows = [];
    try { rows = db().prepare("SELECT * FROM claims WHERE status NOT IN ('settled','rejected')").all(); } catch (_) { rows = []; }
    const bucket = (days) => days <= 30 ? '0-30' : days <= 60 ? '31-60' : days <= 90 ? '61-90' : '90+';
    const out = { '0-30': 0, '31-60': 0, '61-90': 0, '90+': 0 };
    const detail = rows.map((c) => {
      const days = Math.max(0, Math.round((Date.now() - new Date(String(c.submitted_at || c.created_at || today()).slice(0, 10)) ) / 86400000));
      const amt = Number(c.claimed || 0) - Number(c.settled || 0);
      out[bucket(days)] += amt;
      return { id: c.id, insurer: c.insurer, patient_id: c.patient_id, claimed: c.claimed, settled: c.settled, outstanding: amt, days, bucket: bucket(days), status: c.status };
    }).sort((a, b) => b.days - a.days);
    res.json({ buckets: out, total: Object.values(out).reduce((a, b) => a + b, 0), rows: detail });
  });
  app.get('/api/panels/aging', auth(['admin']), (req, res) => {
    init();
    const rows = db().prepare(`SELECT id, panel, patient_id, total, paid, created_at FROM invoices
      WHERE panel IS NOT NULL AND panel != '' AND status != 'paid' AND total > COALESCE(paid,0)`).all();
    const byPanel = {};
    rows.forEach((r) => {
      const days = Math.max(0, Math.round((Date.now() - new Date(String(r.created_at).slice(0, 10))) / 86400000));
      const p = byPanel[r.panel] = byPanel[r.panel] || { panel: r.panel, outstanding: 0, invoices: 0, '0-30': 0, '31-60': 0, '61-90': 0, '90+': 0 };
      const amt = Number(r.total || 0) - Number(r.paid || 0);
      p.outstanding += amt; p.invoices += 1;
      p[days <= 30 ? '0-30' : days <= 60 ? '31-60' : days <= 90 ? '61-90' : '90+'] += amt;
    });
    res.json({ rows: Object.values(byPanel).sort((a, b) => b.outstanding - a.outstanding), total: Object.values(byPanel).reduce((s, p) => s + p.outstanding, 0) });
  });

  // ---- where patients come from --------------------------------------------
  app.get('/api/reports/acquisition', auth(['admin']), (req, res) => {
    init();
    const d = db();
    const from = req.query.from || today().slice(0, 8) + '01';
    const to = req.query.to || today();
    const rows = d.prepare(`SELECT COALESCE(NULLIF(referral_source,''),'walk-in') source, COUNT(*) patients,
        SUM(CASE WHEN date(created_at) >= ? THEN 1 ELSE 0 END) new_in_period
      FROM patients GROUP BY source ORDER BY patients DESC`).all(from);
    const rev = d.prepare(`SELECT COALESCE(NULLIF(p.referral_source,''),'walk-in') source, COALESCE(SUM(i.total),0) revenue, COUNT(DISTINCT i.patient_id) payers
      FROM invoices i JOIN patients p ON p.id=i.patient_id WHERE date(i.created_at) BETWEEN ? AND ? GROUP BY source`).all(from, to);
    const bySource = rows.map((r) => ({ ...r, revenue: (rev.find((x) => x.source === r.source) || {}).revenue || 0, payers: (rev.find((x) => x.source === r.source) || {}).payers || 0 }));
    const visits = d.prepare('SELECT COUNT(*) c FROM visits WHERE date(created_at) BETWEEN ? AND ?').get(from, to).c;
    const newPatients = d.prepare('SELECT COUNT(*) c FROM patients WHERE date(created_at) BETWEEN ? AND ?').get(from, to).c;
    res.json({ from, to, by_source: bySource, new_patients: newPatients, visits, repeat_rate: newPatients ? Math.round((visits - newPatients) / visits * 100) : 0 });
  });

  // ---- Google review ask ----------------------------------------------------
  app.get('/api/reviews/asks', auth(['admin']), (req, res) => {
    init();
    const rows = db().prepare(`SELECT r.*, p.name patient, p.phone FROM review_asks r LEFT JOIN patients p ON p.id=r.patient_id ORDER BY r.id DESC LIMIT 200`).all();
    const sent = rows.filter((r) => r.status !== 'failed').length;
    res.json({ rows, sent, total: rows.length, link: (parse((db().prepare("SELECT value FROM settings WHERE key='review'").get() || {}).value, {}) || {}).url || null });
  });
  app.post('/api/reviews/ask', auth(['admin', 'reception', 'doctor']), (req, res) => {
    init();
    const d = db();
    const b = req.body || {};
    const pid = Number(b.patient_id);
    if (!pid) return res.status(400).json({ error: 'patient_id chahiye' });
    const cfg = parse((d.prepare("SELECT value FROM settings WHERE key='review'").get() || {}).value, {}) || {};
    const link = b.link || cfg.url || '';
    const p = d.prepare('SELECT * FROM patients WHERE id=?').get(pid);
    if (!p) return res.status(404).json({ error: 'Patient nahi mila' });
    const r = d.prepare('INSERT INTO review_asks(patient_id,visit_id,sent_on,channel,status,link,created_by) VALUES(?,?,?,?,?,?,?)')
      .run(pid, b.visit_id || null, today(), 'whatsapp', 'sent', link, req.user.id);
    if (notify) notify(p.phone, `Yash Clinic: aapke visit ke liye dhanyavaad ${p.name.split(' ')[0]}! 30 second mein apna experience share karein: ${link || '(link clinic se lein)'}`, pid);
    audit(req.user.id, 'review-ask', 'patient', pid);
    res.json({ ok: true, id: r.lastInsertRowid });
  });
  app.post('/api/reviews/settings', auth(['admin']), (req, res) => {
    init();
    const b = req.body || {};
    db().prepare("INSERT OR REPLACE INTO settings(key,value) VALUES('review',?)").run(J({ url: b.url || '' }));
    res.json({ ok: true });
  });
}

module.exports = { mount, fyOf };
