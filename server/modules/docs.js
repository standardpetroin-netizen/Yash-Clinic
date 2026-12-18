// Printable documents: GST invoice, thermal receipt, prescription, lab report,
// payslip and the patient's full record. All rendered with ./pdf (no packages).
const { PDF } = require('./pdf');
const { parse, today, audit, money, rupeesInWords, phoneDigits } = require('./util');

const BRAND = '#0C4EA2', INK = '#0A204B', MUTED = '#5A6B85', SOFT = '#E3EEFB', LINE = '#D8E4F5', HEART = '#E31C2D';

function db() { return require('../db').db; }

function clinic() {
  const c = db().prepare('SELECT * FROM clinics WHERE id=1').get() || {};
  let upi = '';
  try { upi = (db().prepare("SELECT value FROM settings WHERE key='upi_vpa'").get() || {}).value || ''; } catch {}
  return { name: c.name || 'Yash Clinic', city: c.city || 'Indore', phone: c.phone || '', address: c.address || '', gstin: c.gstin || '', upi };
}

function head(doc, c, right) {
  doc.badge(40, 36, 30);
  doc.text(c.name, 80, 40, { size: 17, bold: true, color: BRAND });
  doc.text([c.address, c.city].filter(Boolean).join(', '), 80, 60, { size: 8.5, color: MUTED });
  doc.text([c.phone, c.gstin ? 'GSTIN ' + c.gstin : ''].filter(Boolean).join('  |  '), 80, 72, { size: 8.5, color: MUTED });
  if (right) {
    doc.text(right.title, 555, 42, { size: 13, bold: true, align: 'right', color: INK });
    (right.lines || []).forEach((l, i) => doc.text(l, 555, 60 + i * 12, { size: 8.5, align: 'right', color: MUTED }));
  }
  doc.line(40, 92, 555, 92, { color: LINE });
  return 108;
}

function kv(doc, x, y, label, value, w) {
  doc.text(label.toUpperCase(), x, y, { size: 7, color: MUTED, bold: true });
  doc.text(value || '-', x, y + 12, { size: 10, width: w || 220, color: INK });
  return y + 30;
}

function footer(doc, c, note) {
  const y = doc.H - 54;
  doc.line(40, y - 10, 555, y - 10, { color: LINE });
  doc.text(note || 'Computer generated document. Please keep it for your records.', 40, y, { size: 7.5, color: MUTED, width: 330 });
  doc.text(c.name + (c.upi ? '  |  UPI ' + c.upi : ''), 555, y, { size: 7.5, color: MUTED, align: 'right' });
}

function send(res, buf, name) {
  res.setHeader('Content-Type', 'application/pdf');
  res.setHeader('Content-Disposition', `inline; filename="${name}"`);
  res.setHeader('Cache-Control', 'no-store');
  res.send(buf);
}

// ---------------------------------------------------------------- invoice ---
function invoicePdf(inv) {
  const c = clinic();
  const d = new PDF({ size: 'A4', margin: 40 });
  let y = head(d, c, { title: 'TAX INVOICE', lines: ['No. INV-' + String(inv.id).padStart(5, '0'), 'Date ' + String(inv.created_at || today()).slice(0, 10), inv.status === 'paid' ? 'PAID' : 'DUE'] });
  const p = inv.patient_name || 'Walk-in';
  const half = 250;
  const y1 = kv(d, 40, y, 'Billed to', p + (inv.uhid ? ' (' + inv.uhid + ')' : ''), half);
  kv(d, 320, y, 'Phone', inv.phone || '-', half);
  let y2 = kv(d, 40, y1, 'Service', String(inv.kind || 'opd').toUpperCase(), half);
  kv(d, 320, y1, 'Panel / insurer', inv.panel || (inv.insurance ? (parse(inv.insurance, {}) || {}).insurer || 'Insurance' : 'Self pay'), half);
  if (inv.doctor_name) y2 = kv(d, 40, y2, 'Doctor', inv.doctor_name, half);

  const items = parse(inv.items, []) || [];
  const rows = items.map((it, i) => [String(i + 1), it.desc || it.name || '-', String(it.qty || 1), money(it.rate), String(it.gst_pct || 0) + '%', money(it.amount !== undefined ? it.amount : (it.qty || 1) * (it.rate || 0))]);
  const ty = d.table({
    x: 40, y: y2 + 6, widths: [30, 235, 40, 80, 45, 85],
    header: ['#', 'Item / service', 'Qty', 'Rate', 'GST', 'Amount'],
    rows, align: ['left', 'left', 'right', 'right', 'right', 'right'], size: 9.5,
  });
  let ty2 = ty + 14;
  const totalRow = (label, value, bold, color) => {
    d.text(label, 470, ty2, { size: bold ? 10.5 : 9.5, bold, align: 'right', color: color || INK });
    d.text(value, 555, ty2, { size: bold ? 10.5 : 9.5, bold, align: 'right', color: color || INK });
    ty2 += bold ? 20 : 15;
  };
  totalRow('Subtotal', 'Rs ' + money(inv.subtotal));
  if (inv.discount) totalRow('Discount', '- Rs ' + money(inv.discount));
  totalRow('GST', 'Rs ' + money(inv.gst));
  d.line(430, ty2 - 6, 555, ty2 - 6, { color: LINE });
  totalRow('Total', 'Rs ' + money(inv.total), true, BRAND);
  totalRow('Paid', 'Rs ' + money(inv.paid));
  if (Number(inv.total) - Number(inv.paid) > 0.009) totalRow('Balance due', 'Rs ' + money(Number(inv.total) - Number(inv.paid)), true, HEART);
  d.text('Amount in words: ' + rupeesInWords(inv.total), 40, ty2 + 4, { size: 8.5, color: MUTED, width: 380 });

  const pays = parse(inv.payments, []) || [];
  if (pays.length) {
    d.text('PAYMENTS', 40, ty2 + 34, { size: 8, bold: true, color: MUTED });
    d.table({
      x: 40, y: ty2 + 46, widths: [120, 110, 110, 175], size: 8.5,
      header: ['Mode', 'Amount', 'Reference', 'Received'],
      rows: pays.map((x) => [String(x.mode || 'cash').toUpperCase(), 'Rs ' + money(x.amount), x.ref || x.utr || '-', String(x.at || x.date || '').slice(0, 19).replace('T', ' ')]),
    });
  }
  if (c.upi) d.text('Pay by UPI: ' + c.upi, 40, d.H - 80, { size: 9, bold: true, color: BRAND });
  footer(d, c, 'This is a computer generated GST invoice. Goods/services once billed are not refundable except as per clinic policy.');
  return d.build();
}

// ------------------------------------------------------- thermal receipt ---
function receiptPdf(inv, width) {
  const c = clinic();
  const d = new PDF({ size: 'roll', roll: width === 58 ? 58 : 80, margin: 8 });
  const W = d.W - 16;
  const center = (txt, y, o = {}) => d.text(txt, d.W / 2, y, { align: 'center', width: W, ...o });
  let y = 14;
  center(c.name, y, { size: 12, bold: true, color: BRAND }); y += 15;
  center(c.address, y, { size: 6.5, color: MUTED }); y += 10;
  center(c.phone, y, { size: 6.5, color: MUTED }); y += 12;
  d.line(8, y, d.W - 8, y, { color: LINE }); y += 8;
  center('RECEIPT', y, { size: 8, bold: true }); y += 12;
  d.text('Inv #' + inv.id, 8, y, { size: 7 }); d.text(String(inv.created_at || '').slice(0, 10), d.W - 8, y, { size: 7, align: 'right' }); y += 11;
  d.text('Patient: ' + (inv.patient_name || 'Walk-in'), 8, y, { size: 7, width: W }); y += 12;
  d.line(8, y, d.W - 8, y, { color: LINE }); y += 6;
  (parse(inv.items, []) || []).forEach((it) => {
    const name = it.desc || it.name || '-';
    d.text(name, 8, y, { size: 7, width: W }); y += 9;
    d.text('  ' + (it.qty || 1) + ' x ' + money(it.rate), 8, y, { size: 6.5, color: MUTED });
    d.text(money(it.amount !== undefined ? it.amount : (it.qty || 1) * (it.rate || 0)), d.W - 8, y, { size: 7, align: 'right' }); y += 10;
  });
  d.line(8, y, d.W - 8, y, { color: LINE }); y += 6;
  d.text('TOTAL', 8, y, { size: 9, bold: true }); d.text('Rs ' + money(inv.total), d.W - 8, y, { size: 9, bold: true, align: 'right' }); y += 13;
  d.text('Paid', 8, y, { size: 7 }); d.text('Rs ' + money(inv.paid), d.W - 8, y, { size: 7, align: 'right' }); y += 10;
  const due = Number(inv.total) - Number(inv.paid);
  if (due > 0.009) { d.text('Due', 8, y, { size: 8, bold: true, color: HEART }); d.text('Rs ' + money(due), d.W - 8, y, { size: 8, bold: true, align: 'right', color: HEART }); y += 12; }
  if (c.upi) { center('UPI: ' + c.upi, y, { size: 6.5, color: MUTED }); y += 10; }
  center('Get well soon', y + 4, { size: 7, bold: true, color: BRAND });
  center('Powered by Yash Clinic', y + 16, { size: 6, color: MUTED });
  return d.build();
}

// ------------------------------------------------------------ prescription ---
function prescriptionPdf(rx) {
  const c = clinic();
  const d = new PDF({ size: 'A5', margin: 26 });
  const doc = rx.doctor || {};
  const p = rx.patient || {};
  d.badge(26, 24, 22);
  d.text(c.name, 56, 26, { size: 12.5, bold: true, color: BRAND });
  d.text([c.address, c.phone].filter(Boolean).join('  |  '), 56, 41, { size: 7, color: MUTED });
  d.text(doc.name || 'Doctor', 393, 26, { size: 10.5, bold: true, align: 'right' });
  d.text([doc.specialty, doc.reg_no ? 'Reg. ' + doc.reg_no : ''].filter(Boolean).join('  |  '), 393, 39, { size: 7, align: 'right', color: MUTED });
  d.line(26, 54, 393, 54, { color: LINE });

  const v = rx.visit || {};
  d.text(p.name || '-', 26, 66, { size: 11, bold: true });
  d.text('UHID ' + (p.uhid || '-') + (p.age ? '  |  ' + p.age + ' yrs' : '') + (p.gender ? '  |  ' + p.gender : '') + (p.phone ? '  |  ' + p.phone : ''), 26, 80, { size: 7.5, color: MUTED });
  d.text('Date ' + String(rx.created_at || today()).slice(0, 10), 393, 66, { size: 8, align: 'right' });
  d.text('Rx', 26, 96, { size: 13, bold: true, color: BRAND });
  if (v.diagnosis) d.text('Diagnosis: ' + v.diagnosis + (v.icd10 ? ' (' + v.icd10 + ')' : ''), 60, 98, { size: 8, color: INK, width: 330 });

  const items = parse(rx.items, []) || [];
  const y = d.table({
    x: 26, y: 116, widths: [160, 60, 35, 40, 72], size: 8.5,
    header: ['Medicine', 'Dosage', 'Days', 'Qty', 'Timing'],
    rows: items.map((it) => [((it.name || '') + ' ' + (it.strength || '')).trim() + (it.form ? ' (' + it.form + ')' : ''), it.dosage || '', String(it.days || ''), String(it.qty || ''), it.timing || '']),
    headFill: SOFT,
  });

  let yy = y + 12;
  if (v.advice) { d.text('ADVICE', 26, yy, { size: 7, bold: true, color: MUTED }); yy += 11; d.text(v.advice, 26, yy, { size: 8, width: 360 }); yy += 14 * Math.ceil(String(v.advice).length / 70); }
  if (v.follow_up_date) { d.text('Follow-up: ' + v.follow_up_date, 26, yy, { size: 8.5, bold: true, color: BRAND }); yy += 14; }
  const labs = rx.labs || [];
  if (labs.length) { d.text('Investigations advised: ' + labs.map((l) => l.name || l).join(', '), 26, yy, { size: 7.5, color: INK, width: 360 }); yy += 12; }
  d.text('_____________________________', 250, d.H - 46, { size: 8, color: MUTED });
  d.text((doc.name || '') + (doc.reg_no ? '  |  Reg. ' + doc.reg_no : ''), 393, d.H - 32, { size: 7.5, align: 'right', color: INK });
  d.text('Digitally prepared in Yash Clinic. Valid with the doctor signature above.', 26, d.H - 20, { size: 6.5, color: MUTED, width: 300 });
  return d.build();
}

// -------------------------------------------------------------- lab report ---
function labReportPdf(o) {
  const c = clinic();
  const d = new PDF({ size: 'A4', margin: 40 });
  const p = o.patient || {};
  let y = head(d, c, { title: 'LABORATORY REPORT', lines: ['Report ' + String(o.id).padStart(5, '0'), 'Date ' + String(o.reported_at || today()).slice(0, 10)] });
  kv(d, 40, y, 'Patient', (p.name || '-') + (p.uhid ? ' (' + p.uhid + ')' : ''), 250);
  kv(d, 320, y, 'Age / sex', [p.age, p.gender].filter(Boolean).join(' / ') || '-', 220);
  y = kv(d, 40, y + 30, 'Test', o.test_name || o.name || '-', 250);
  kv(d, 320, y - 30, 'Sample', o.barcode ? 'Barcode ' + o.barcode : 'As received', 220);
  const res = parse(o.results, []) || [];
  const rows = res.map((r) => [r.name || r.code || '-', String(r.value) + (r.unit ? ' ' + r.unit : ''), r.low !== undefined && r.high !== undefined ? r.low + ' - ' + r.high : (r.range || '-'), r.flag === 'H' ? 'HIGH' : r.flag === 'L' ? 'LOW' : 'Normal']);
  const ty = d.table({
    x: 40, y: y + 8, widths: [220, 110, 110, 75], size: 10,
    header: ['Parameter', 'Result', 'Reference range', 'Flag'],
    rows: rows.length ? rows : [['Results pending', '-', '-', '-']],
    align: ['left', 'left', 'left', 'center'],
  });
  // An X-ray, a USG or an ECG has no parameter table: the report is the written
  // findings and impression, so it is printed in full instead of "Results pending".
  let wy = ty + 8;
  if (o.findings) {
    d.text('FINDINGS', 40, wy + 6, { size: 8.5, bold: true, color: MUTED });
    d.paragraph(String(o.findings), 40, wy + 18, { size: 10, color: INK, width: 515 });
    wy = d.y + 10;
  }
  if (o.impression) {
    d.text('IMPRESSION', 40, wy + 6, { size: 8.5, bold: true, color: MUTED });
    d.paragraph(String(o.impression), 40, wy + 18, { size: 10.5, bold: true, color: INK, width: 515 });
    wy = d.y + 10;
  }
  if (o.attachment_count) {
    d.text(`${o.attachment_count} film / scan file(s) attached in the app and the patient portal`, 40, wy + 6, { size: 8.5, color: MUTED });
  }
  const abnormal = res.filter((r) => r.flag === 'H' || r.flag === 'L');
  if (abnormal.length) {
    d.rect(40, ty + 12, 515, 16 + abnormal.length * 12, { fill: '#FDECEA' });
    d.text('Values outside the reference range', 50, ty + 22, { size: 9, bold: true, color: HEART });
    abnormal.forEach((r, i) => d.text(`${r.name || r.code}: ${r.value} ${r.unit || ''} (${r.flag === 'H' ? 'high' : 'low'})`, 50, ty + 36 + i * 12, { size: 8.5, color: INK }));
  }
  d.text('Verified by', 40, d.H - 96, { size: 8, bold: true, color: MUTED });
  d.text('Dr. R. K. Sharma, MD (Pathology)', 40, d.H - 82, { size: 9.5, color: INK });
  d.text('_______________________', 400, d.H - 96, { size: 8, color: MUTED });
  d.text('Lab in-charge', 470, d.H - 82, { size: 8.5, align: 'right', color: MUTED });
  footer(d, c, 'Reference ranges are method dependent. Please correlate with clinical findings.');
  return d.build();
}

// --------------------------------------------------------- patient record ---
function recordPdf(patientId) {
  const d0 = db();
  const p = d0.prepare('SELECT * FROM patients WHERE id=?').get(patientId);
  if (!p) return null;
  const c = clinic();
  const doc = new PDF({ size: 'A4', margin: 40 });
  let y = head(doc, c, { title: 'PATIENT RECORD', lines: ['Generated ' + today(), 'UHID ' + (p.uhid || '-')] });
  y = kv(doc, 40, y, 'Name', p.name, 250);
  kv(doc, 320, y - 30, 'Phone', p.phone || '-', 220);
  y = kv(doc, 40, y, 'Age / sex', [p.age, p.gender].filter(Boolean).join(' / ') || '-', 250);
  kv(doc, 320, y - 30, 'Blood group', p.blood_group || '-', 220);
  y = kv(doc, 40, y, 'Address', p.address || '-', 500);
  y = kv(doc, 40, y, 'Allergies', p.allergies || 'None recorded', 500);

  const sec = (title) => { doc.space(60); doc.text(title, 40, y + 6, { size: 10.5, bold: true, color: BRAND }); doc.line(40, y + 18, 555, y + 18, { color: LINE }); y += 28; };

  const visits = d0.prepare('SELECT v.*, u.name doctor FROM visits v LEFT JOIN users u ON u.id=v.doctor_id WHERE v.patient_id=? ORDER BY v.id DESC LIMIT 30').all(patientId);
  sec('CONSULTATIONS');
  if (visits.length) {
    y = doc.table({
      x: 40, y, widths: [70, 110, 180, 155], size: 8.5,
      header: ['Date', 'Doctor', 'Diagnosis', 'Advice / follow-up'],
      rows: visits.map((v) => [String(v.created_at || '').slice(0, 10), v.doctor || '-', v.diagnosis || '-', [v.advice, v.follow_up_date ? 'Follow-up ' + v.follow_up_date : ''].filter(Boolean).join(' | ') || '-']),
    }) + 16;
  } else { doc.text('No consultations recorded.', 40, y, { size: 9, color: MUTED }); y += 18; }

  const vit = d0.prepare('SELECT * FROM vitals WHERE patient_id=? ORDER BY id DESC LIMIT 15').all(patientId);
  sec('VITALS (latest 15)');
  if (vit.length) {
    y = doc.table({
      x: 40, y, widths: [80, 90, 90, 80, 90, 85], size: 8.5,
      header: ['When', 'BP', 'Pulse', 'SpO2', 'Temp', 'Sugar'],
      rows: vit.map((v) => [String(v.created_at || '').slice(5, 16).replace('T', ' '), (v.bp_sys || '-') + '/' + (v.bp_dia || '-'), v.pulse || '-', v.spo2 || '-', v.temp || '-', v.sugar || '-']),
    }) + 16;
  } else { doc.text('No vitals recorded.', 40, y, { size: 9, color: MUTED }); y += 18; }

  const rxs = d0.prepare('SELECT * FROM prescriptions WHERE patient_id=? ORDER BY id DESC LIMIT 10').all(patientId);
  sec('PRESCRIPTIONS');
  if (rxs.length) {
    rxs.forEach((r) => {
      const items = parse(r.items, []) || [];
      doc.space(40);
      doc.text(String(r.created_at || '').slice(0, 10) + '  (Rx #' + r.id + ')', 40, y, { size: 8.5, bold: true, color: INK });
      y += 13;
      items.forEach((it) => {
        doc.text(`- ${((it.name || '') + ' ' + (it.strength || '')).trim()}  ${it.dosage || ''}  ${it.days ? it.days + ' days' : ''}  ${it.timing || ''}`, 52, y, { size: 8.5, width: 500, color: INK });
        y += 12;
      });
      y += 6;
    });
  } else { doc.text('No prescriptions.', 40, y, { size: 9, color: MUTED }); y += 18; }

  const labs = d0.prepare('SELECT o.*, t.name test_name FROM lab_orders o LEFT JOIN lab_tests t ON t.id=o.test_id WHERE o.patient_id=? ORDER BY o.id DESC LIMIT 20').all(patientId);
  sec('LABORATORY');
  if (labs.length) {
    y = doc.table({
      x: 40, y, widths: [80, 200, 90, 145], size: 8.5,
      header: ['Date', 'Test', 'Status', 'Abnormal values'],
      rows: labs.map((l) => [String(l.created_at || '').slice(0, 10), l.test_name || '-', l.status || '-', (parse(l.results, []) || []).filter((x) => x.flag === 'H' || x.flag === 'L').map((x) => x.name + ' ' + x.value).join(', ') || '-']),
    }) + 16;
  } else { doc.text('No lab orders.', 40, y, { size: 9, color: MUTED }); y += 18; }

  const bills = d0.prepare('SELECT * FROM invoices WHERE patient_id=? ORDER BY id DESC LIMIT 20').all(patientId);
  sec('BILLS');
  if (bills.length) {
    y = doc.table({
      x: 40, y, widths: [80, 90, 110, 110, 125], size: 8.5,
      header: ['Date', 'Invoice', 'Total', 'Paid', 'Status'],
      rows: bills.map((b) => [String(b.created_at || '').slice(0, 10), '#' + b.id, 'Rs ' + money(b.total), 'Rs ' + money(b.paid), String(b.status || '').toUpperCase()]),
      align: ['left', 'left', 'right', 'right', 'left'],
    }) + 16;
  } else { doc.text('No bills.', 40, y, { size: 9, color: MUTED }); y += 18; }

  const imgs = d0.prepare("SELECT id, kind, title, created_at FROM documents WHERE patient_id=? AND kind!='prescription_upload' ORDER BY id DESC LIMIT 15").all(patientId);
  if (imgs.length) {
    sec('DOCUMENTS ON FILE');
    imgs.forEach((x) => { doc.text(`- ${x.title || x.kind} (${String(x.created_at || '').slice(0, 10)})`, 52, y, { size: 8.5, width: 500 }); y += 12; });
    y += 6;
  }
  footer(doc, c, 'Confidential medical record. Shared with the patient or an authorised clinician only.');
  return doc.build();
}

// ---------------------------------------------------------------- payslip ---
function payslipPdf(ps) {
  const c = clinic();
  const d = new PDF({ size: 'A4', margin: 40 });
  let y = head(d, c, { title: 'PAYSLIP', lines: [ps.month || '', 'Slip ' + ps.id] });
  y = kv(d, 40, y, 'Employee', ps.name, 250);
  kv(d, 320, y - 30, 'Role', ps.role || '-', 220);
  y = kv(d, 40, y, 'Payable days', String((ps.attendance && ps.attendance.payable_days) || ps.payable_days || '-'), 250);
  kv(d, 320, y - 30, 'Paid on', String(ps.paid_at || '').slice(0, 10) || '-', 220);
  const det = parse(ps.detail || ps.details, {}) || {};
  const earn = [['Basic + allowances', ps.gross], ['Overtime / incentive', (det.earnings && det.earnings.overtime) || 0]];
  const ded = Object.entries(det.deductions || {}).filter(([, v]) => Number(v) > 0);
  y = d.table({ x: 40, y: y + 6, widths: [300, 120], size: 9.5, header: ['Earnings', 'Amount'], rows: earn.map(([k, v]) => [k, 'Rs ' + money(v)]), align: ['left', 'right'] });
  y = d.table({ x: 40, y: y + 12, widths: [300, 120], size: 9.5, header: ['Deductions', 'Amount'], rows: ded.length ? ded.map(([k, v]) => [k.replace(/_/g, ' '), 'Rs ' + money(v)]) : [['None', 'Rs 0.00']], align: ['left', 'right'] });
  d.rect(40, y + 10, 420, 26, { fill: SOFT });
  d.text('NET PAY', 52, y + 19, { size: 11, bold: true, color: INK });
  d.text('Rs ' + money(ps.net), 448, y + 19, { size: 11, bold: true, align: 'right', color: BRAND });
  footer(d, c, 'System generated payslip. For queries contact the clinic accounts desk.');
  return d.build();
}

function mount(app, ctx) {
  const { auth } = ctx;

  const scope = (req, invoice) => {
    if (req.user.role !== 'patient') return true;
    const d = db();
    return !!d.prepare('SELECT 1 FROM patients p JOIN patients me ON me.phone=p.phone WHERE me.user_id=? AND p.id=?').get(req.user.id, invoice.patient_id);
  };

  app.get('/api/invoices/:id/pdf', auth(), (req, res) => {
    const d = db();
    const inv = d.prepare('SELECT i.*, p.name patient_name, p.uhid, p.phone, u.name doctor_name FROM invoices i LEFT JOIN patients p ON p.id=i.patient_id LEFT JOIN users u ON u.id=i.doctor_id WHERE i.id=?').get(req.params.id);
    if (!inv) return res.status(404).json({ error: 'Invoice not found' });
    if (!scope(req, inv)) return res.status(403).json({ error: 'Access denied' });
    audit(d, req.user.id, 'print', 'invoice', inv.id);
    send(res, invoicePdf(inv), 'invoice-' + inv.id + '.pdf');
  });

  app.get('/api/invoices/:id/receipt.pdf', auth(), (req, res) => {
    const d = db();
    const inv = d.prepare('SELECT i.*, p.name patient_name, p.uhid, p.phone FROM invoices i LEFT JOIN patients p ON p.id=i.patient_id WHERE i.id=?').get(req.params.id);
    if (!inv) return res.status(404).json({ error: 'Invoice not found' });
    if (!scope(req, inv)) return res.status(403).json({ error: 'Access denied' });
    send(res, receiptPdf(inv, Number(req.query.width) || 80), 'receipt-' + inv.id + '.pdf');
  });

  app.get('/api/prescriptions/:id/pdf', auth(), (req, res) => {
    const d = db();
    const r = d.prepare('SELECT * FROM prescriptions WHERE id=?').get(req.params.id);
    if (!r) return res.status(404).json({ error: 'Prescription not found' });
    const p = d.prepare('SELECT * FROM patients WHERE id=?').get(r.patient_id) || {};
    if (req.user.role === 'patient') {
      const me = d.prepare('SELECT * FROM patients WHERE user_id=?').get(req.user.id);
      if (!me || me.phone !== p.phone) return res.status(403).json({ error: 'Access denied' });
    }
    const doctor = d.prepare('SELECT * FROM users WHERE id=?').get(r.doctor_id) || {};
    const visit = d.prepare('SELECT * FROM visits WHERE id=?').get(r.visit_id) || {};
    const labs = d.prepare('SELECT t.name FROM lab_orders o JOIN lab_tests t ON t.id=o.test_id WHERE o.visit_id=?').all(r.visit_id);
    audit(d, req.user.id, 'print', 'prescription', r.id);
    send(res, prescriptionPdf({ ...r, patient: p, doctor, visit, labs }), 'prescription-' + r.id + '.pdf');
  });

  app.get('/api/lab/orders/:id/report.pdf', auth(), (req, res) => {
    const d = db();
    const o = d.prepare('SELECT o.*, t.name test_name FROM lab_orders o LEFT JOIN lab_tests t ON t.id=o.test_id WHERE o.id=?').get(req.params.id);
    if (!o) return res.status(404).json({ error: 'Order not found' });
    try { o.attachment_count = d.prepare('SELECT COUNT(*) n FROM lab_attachments WHERE order_id=?').get(o.id).n; } catch (_) { o.attachment_count = 0; }
    const p = d.prepare('SELECT * FROM patients WHERE id=?').get(o.patient_id) || {};
    if (req.user.role === 'patient') {
      const me = d.prepare('SELECT * FROM patients WHERE user_id=?').get(req.user.id);
      if (!me || me.phone !== p.phone) return res.status(403).json({ error: 'Access denied' });
    }
    audit(d, req.user.id, 'print', 'lab_order', o.id);
    send(res, labReportPdf({ ...o, patient: p }), 'lab-report-' + o.id + '.pdf');
  });

  app.get('/api/patients/:id/record.pdf', auth(), (req, res) => {
    const d = db();
    const p = d.prepare('SELECT * FROM patients WHERE id=?').get(req.params.id);
    if (!p) return res.status(404).json({ error: 'Patient not found' });
    if (req.user.role === 'patient') {
      const me = d.prepare('SELECT * FROM patients WHERE user_id=?').get(req.user.id);
      if (!me || me.phone !== p.phone) return res.status(403).json({ error: 'Access denied' });
    }
    audit(d, req.user.id, 'download', 'patient_record', p.id);
    const buf = recordPdf(p.id);
    send(res, buf, 'patient-record-' + (p.uhid || p.id) + '.pdf');
  });

  app.get('/api/hr/payslips/:id/pdf', auth(), (req, res) => {
    const d = db();
    const ps = d.prepare('SELECT p.*, u.name, u.role, u.phone FROM payslips p JOIN users u ON u.id=p.user_id WHERE p.id=?').get(req.params.id);
    if (!ps) return res.status(404).json({ error: 'Payslip not found' });
    if (req.user.role !== 'admin' && ps.user_id !== req.user.id) return res.status(403).json({ error: 'Access denied' });
    send(res, payslipPdf(ps), 'payslip-' + ps.id + '.pdf');
  });
}

module.exports = { mount, invoicePdf, receiptPdf, prescriptionPdf, labReportPdf, recordPdf, payslipPdf };
