// Small shared helpers for the ops modules (kept out of index.js so the
// modules can be read and tested on their own).
const J = JSON.stringify;
const parse = (s, d = null) => { try { return JSON.parse(s); } catch { return d; } };
const nowIso = () => new Date().toISOString();
// Clinic time is India time: a UTC date is still yesterday until 05:30 IST.
const IST_OFFSET_MS = 5.5 * 60 * 60 * 1000;
const istDate = (d = new Date()) => new Date(d.getTime() + IST_OFFSET_MS).toISOString().slice(0, 10);
const today = () => istDate();

const audit = (db, uid, action, entity, id, detail) => {
  try {
    db.prepare('INSERT INTO audit_log(user_id,action,entity,entity_id,detail) VALUES(?,?,?,?,?)')
      .run(uid || null, action, entity, id || null, detail ? String(detail).slice(0, 500) : null);
  } catch (e) { /* auditing must never break a request */ }
};

// Columns added after a database already exists on the host.
function ensureColumn(db, table, column, def) {
  try {
    const cols = db.prepare('PRAGMA table_info(' + table + ')').all().map((c) => c.name);
    if (!cols.includes(column)) db.exec('ALTER TABLE ' + table + ' ADD COLUMN ' + column + ' ' + def);
    return true;
  } catch (e) { console.error('[schema] ' + table + '.' + column + ':', (e && e.message) || e); return false; }
}

function ensureTable(db, name, sql) {
  try { db.exec('CREATE TABLE IF NOT EXISTS ' + name + ' ' + sql); } catch (e) { console.error('[schema] ' + name + ':', (e && e.message) || e); }
}

// 10 digit Indian mobile, stored as digits. +91 99058 46149 -> 9905846149
function phoneDigits(p) {
  const d = String(p || '').replace(/\D/g, '');
  if (d.length === 12 && d.startsWith('91')) return d.slice(2);
  if (d.length === 11 && d.startsWith('0')) return d.slice(1);
  return d;
}

const csvCell = (v) => {
  const s = v === null || v === undefined ? '' : String(v);
  return /[",\n]/.test(s) ? '"' + s.replace(/"/g, '""') + '"' : s;
};
const csv = (rows) => rows.map((r) => r.map(csvCell).join(',')).join('\n');

// Indian rupees in words, used on invoices and receipts.
function rupeesInWords(num) {
  const n = Math.round(Number(num) || 0);
  if (n === 0) return 'Zero Rupees Only';
  const ones = ['', 'One', 'Two', 'Three', 'Four', 'Five', 'Six', 'Seven', 'Eight', 'Nine', 'Ten', 'Eleven', 'Twelve', 'Thirteen', 'Fourteen', 'Fifteen', 'Sixteen', 'Seventeen', 'Eighteen', 'Nineteen'];
  const tens = ['', '', 'Twenty', 'Thirty', 'Forty', 'Fifty', 'Sixty', 'Seventy', 'Eighty', 'Ninety'];
  const two = (x) => (x < 20 ? ones[x] : tens[Math.floor(x / 10)] + (x % 10 ? ' ' + ones[x % 10] : ''));
  const parts = [];
  const crore = Math.floor(n / 10000000);
  const lakh = Math.floor((n % 10000000) / 100000);
  const thousand = Math.floor((n % 100000) / 1000);
  const hundred = Math.floor((n % 1000) / 100);
  const rest = n % 100;
  if (crore) parts.push(two(crore) + ' Crore');
  if (lakh) parts.push(two(lakh) + ' Lakh');
  if (thousand) parts.push(two(thousand) + ' Thousand');
  if (hundred) parts.push(ones[hundred] + ' Hundred');
  if (rest) parts.push(two(rest));
  return parts.join(' ') + ' Rupees Only';
}

const money = (n) => (Math.round((Number(n) || 0) * 100) / 100).toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 });


// Money and download helpers shared by every printable document.
const inr = (n) => 'Rs ' + money(n);
function pdfHeaders(res, filename) {
  res.setHeader('content-type', 'application/pdf');
  res.setHeader('content-disposition', `inline; filename="${filename}"`);
  res.setHeader('cache-control', 'private, max-age=60');
}
module.exports = { J, parse, nowIso, today, istDate, audit, ensureColumn, ensureTable, phoneDigits, csv, csvCell, rupeesInWords, money, inr, pdfHeaders };
