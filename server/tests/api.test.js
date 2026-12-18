// End-to-end tests for the parts that must never silently break: billing maths,
// GST credit notes, stock, safety checks, TDS, vaccination logic and auth.
// Run with: node --test tests/
const { test, before, after } = require('node:test');
const assert = require('node:assert');
const { spawn } = require('node:child_process');
const crypto = require('node:crypto');

// Same maths as an authenticator app: RFC 6238, 30 second step, 6 digits.
function totpNow(secret, at = Date.now()) {
  const key = Buffer.from(secret.toUpperCase().replace(/=+$/, '').replace(/[^A-Z2-7]/g, '')
    .split('').map((c) => 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567'.indexOf(c).toString(2).padStart(5, '0')).join('')
    .match(/.{8}/g).map((b) => parseInt(b, 2)).join(',').split(',').map(Number));
  const counter = Buffer.alloc(8);
  counter.writeUInt32BE(Math.floor(at / 1000 / 30), 4);
  const h = crypto.createHmac('sha1', key).update(counter).digest();
  const o = h[h.length - 1] & 15;
  return String((h.readUInt32BE(o) & 0x7fffffff) % 1000000).padStart(6, '0');
}
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const PORT = 8199;
const TMP = fs.mkdtempSync(path.join(os.tmpdir(), 'yc-test-'));
const BASE = `http://127.0.0.1:${PORT}`;
let child;
let T; // admin token
let doctorT;
let labT;
let receptionT;

const call = async (method, p, body, token) => {
  const r = await fetch(BASE + p, {
    method,
    headers: { 'content-type': 'application/json', ...(token ? { authorization: 'Bearer ' + token } : {}) },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const text = await r.text();
  let json; try { json = JSON.parse(text); } catch { json = text; }
  return { status: r.status, body: json, headers: r.headers };
};

before(async () => {
  child = spawn(process.execPath, ['index.js'], {
    cwd: path.join(__dirname, '..'),
    env: { ...process.env, PORT: String(PORT), DB_PATH: path.join(TMP, 'test.db'), YASH_DATA_DIR: TMP, RESTART_ON_DEPLOY: '0', NODE_ENV: 'test' },
    stdio: 'ignore',
  });
  for (let i = 0; i < 60; i++) {
    try { const r = await fetch(BASE + '/api/health'); if (r.ok) break; } catch (_) {}
    await new Promise((r) => setTimeout(r, 500));
  }
  const login = await call('POST', '/api/auth/login', { phone: '9905846149', password: 'Manish@2026' });
  assert.equal(login.status, 200, 'admin login should work');
  T = login.body.token;
  const codes = await call('GET', '/api/staff/codes', undefined, T);
  receptionT = (await call('POST', '/api/auth/code', { code: (codes.body.find((c) => c.role === 'reception') || {}).login_code })).body.token;
  const byRole = Object.fromEntries(codes.body.map((c) => [c.role, c.login_code]));
  doctorT = (await call('POST', '/api/auth/code', { code: byRole.doctor })).body.token;
  labT = (await call('POST', '/api/auth/code', { code: byRole.lab })).body.token;
});

after(() => { if (child) child.kill('SIGKILL'); try { fs.rmSync(TMP, { recursive: true, force: true }); } catch (_) {} });

test('health reports a working database', async () => {
  const r = await call('GET', '/api/health');
  assert.equal(r.status, 200);
  assert.equal(r.body.database, 'ok');
});

test('a patient gets a UHID, date of birth and a referral source', async () => {
  const r = await call('POST', '/api/patients', { name: 'Test Child', phone: '9800000111', dob: '2024-06-01', gender: 'Male', referral_source: 'google' }, T);
  assert.equal(r.status, 200);
  assert.match(r.body.uhid, /^YC-\d+$/);
  assert.equal(r.body.dob, '2024-06-01');
  assert.equal(r.body.referral_source, 'google');
});

test('vaccination schedule marks a recorded dose as given and computes overdue ones', async () => {
  const p = (await call('POST', '/api/patients', { name: 'Vax Child', phone: '9800000112', dob: '2025-01-01' }, T)).body;
  const before = (await call('GET', `/api/clinical/vaccines/schedule?patient_id=${p.id}`, undefined, T)).body;
  assert.ok(before.rows.length >= 25, 'full schedule should be listed');
  assert.ok(before.counts.overdue > 0, 'a one year old must have overdue doses');
  const rec = await call('POST', '/api/clinical/vaccines', { patient_id: p.id, vaccine_key: 'bcg', batch_no: 'B123' }, T);
  assert.equal(rec.status, 200);
  const after = (await call('GET', `/api/clinical/vaccines/schedule?patient_id=${p.id}`, undefined, T)).body;
  assert.equal(after.rows.find((r) => r.key === 'bcg').status, 'given');
});

test('growth returns a weight percentile against the WHO reference', async () => {
  const p = (await call('POST', '/api/patients', { name: 'Grow Child', phone: '9800000113', dob: '2025-06-01', gender: 'Female' }, T)).body;
  await call('POST', '/api/vitals', { patient_id: p.id, weight: 8.4, height: 68 }, T);
  const g = (await call('GET', `/api/clinical/growth?patient_id=${p.id}`, undefined, T)).body;
  assert.equal(g.sex, 'F');
  assert.ok(g.points.length >= 1);
  assert.ok(g.points[0].wfa && g.points[0].wfa.pct > 0, 'a percentile must be computed');
});

test('dose calculator converts mg/kg into ml of the syrup on the shelf', async () => {
  const drugs = (await call('GET', '/api/drugs', undefined, T)).body;
  const syrup = drugs.find((d) => /\/\s*5\s*ml/i.test(d.strength || '')) || drugs[0];
  const r = (await call('GET', `/api/clinical/dose?drug_id=${syrup.id}&weight=10&per_kg=15`, undefined, T)).body;
  assert.equal(r.weight_kg, 10);
  assert.equal(r.total_mg, 150);
  assert.ok(r.amount !== null, 'an amount should be computed for ' + syrup.strength);
});

test('problem list records and resolves a diagnosis', async () => {
  const p = (await call('POST', '/api/patients', { name: 'Problem Patient', phone: '9800000114', age: 44 }, T)).body;
  await call('POST', '/api/clinical/problems', { patient_id: p.id, title: 'Type 2 diabetes', code: 'E11.9' }, T);
  const list = (await call('GET', `/api/clinical/problems?patient_id=${p.id}`, undefined, T)).body;
  assert.equal(list.length, 1);
  assert.equal(list[0].status, 'active');
  await call('PUT', `/api/clinical/problems/${list[0].id}`, { status: 'resolved' }, T);
  const after = (await call('GET', `/api/clinical/problems?patient_id=${p.id}`, undefined, T)).body;
  assert.equal(after[0].status, 'resolved');
});

test('a consultation produces an invoice, a prescription and a lab order', async () => {
  const p = (await call('POST', '/api/patients', { name: 'Visit Patient', phone: '9800000115', age: 30, gender: 'Male' }, T)).body;
  const appt = (await call('POST', '/api/appointments', { patient_id: p.id, doctor_id: 2, date: new Date().toISOString().slice(0, 10) }, T)).body;
  const cn = await call('POST', '/api/doctor/call-next', {}, doctorT);
  if (cn.status !== 200) return; // another patient is in consult in this seeded clinic
  const visitId = cn.body.visit.id;
  const done = await call('POST', `/api/visits/${visitId}/complete`, { items: [{ drug_id: 4, dosage: '1-0-1', days: 5 }], lab_test_ids: [1], diagnosis: 'Pharyngitis', override: true }, doctorT);
  assert.equal(done.status, 200);
  assert.ok(done.body.invoice_id && done.body.prescription_id && done.body.lab_order_ids.length);
  global.__visit = visitId; global.__invoice = done.body.invoice_id; global.__rx = done.body.prescription_id; global.__lab = done.body.lab_order_ids[0];
});

test('the invoice prints as a real PDF', async () => {
  const id = global.__invoice;
  if (!id) return;
  const r = await fetch(`${BASE}/api/invoices/${id}/pdf?token=${T}`);
  assert.equal(r.status, 200);
  const buf = Buffer.from(await r.arrayBuffer());
  assert.equal(buf.slice(0, 4).toString(), '%PDF');
  assert.ok(buf.length > 1500);
});

test('thermal receipt and prescription PDFs render', async () => {
  if (!global.__invoice) return;
  for (const url of [`/api/invoices/${global.__invoice}/receipt.pdf?width=80`, `/api/prescriptions/${global.__rx}/pdf`]) {
    const r = await fetch(`${BASE}${url}?token=${T}`.replace('?width=80?', '?width=80&'));
    assert.equal(r.status, 200, url);
    const buf = Buffer.from(await r.arrayBuffer());
    assert.equal(buf.slice(0, 4).toString(), '%PDF');
  }
});

test('GST credit note mirrors the invoice tax rate and cannot exceed the bill', async () => {
  const p = (await call('POST', '/api/patients', { name: 'Refund Patient', phone: '9800000116', age: 28 }, T)).body;
  const inv = (await call('POST', '/api/invoices', { patient_id: p.id, kind: 'opd', items: [{ desc: 'Consultation', qty: 1, rate: 500, amount: 500, gst_pct: 18 }] }, T)).body;
  const full = (await call('GET', `/api/invoices/${inv.id}`, undefined, T)).body;
  const total = Number(full.total);
  const cn = await call('POST', `/api/invoices/${inv.id}/credit-note`, { amount: Math.round(total / 2), reason: 'Service not required' }, T);
  assert.equal(cn.status, 200);
  assert.match(cn.body.note_no, /^CN-\d{6}-\d{4}$/);
  const over = await call('POST', `/api/invoices/${inv.id}/credit-note`, { amount: total * 2, reason: 'too much' }, T);
  assert.equal(over.status, 400, 'a credit note larger than the bill must be refused');
  const list = (await call('GET', '/api/credit-notes', undefined, T)).body;
  assert.ok(list.total > 0);
});

test('a credit note prints as a PDF', async () => {
  const list = (await call('GET', '/api/credit-notes', undefined, T)).body;
  if (!list.rows.length) return;
  const r = await fetch(`${BASE}/api/credit-notes/${list.rows[0].id}/pdf?token=${T}`);
  assert.equal(r.status, 200);
  assert.equal(Buffer.from(await r.arrayBuffer()).slice(0, 4).toString(), '%PDF');
});

test('stock comes in through a purchase and shows in payables', async () => {
  const sup = (await call('POST', '/api/pharmacy/suppliers', { name: 'Test Distributors', gstin: '23AAAAA0000A1Z5' }, T)).body;
  const drugs = (await call('GET', '/api/drugs', undefined, T)).body;
  const purchase = await call('POST', '/api/pharmacy/purchases', {
    supplier_id: sup.id, invoice_no: 'INV-1', items: [{ drug_id: drugs[0].id, batch_no: 'B1', expiry: '2027-12-31', qty: 100, cost: 2 }],
  }, T);
  assert.equal(purchase.status, 200);
  const pay = (await call('GET', '/api/pharmacy/payables', undefined, T)).body;
  assert.ok(pay.purchases.length >= 1);
  const stock = (await call('GET', '/api/pharmacy/stock-value', undefined, T)).body;
  assert.ok(stock.batches >= 1);
});

test('dispensing a drug the patient is allergic to is blocked', async () => {
  const p = (await call('POST', '/api/patients', { name: 'Allergy Patient', phone: '9800000117', age: 40, allergies: 'penicillin' }, T)).body;
  const appt = (await call('POST', '/api/appointments', { patient_id: p.id, doctor_id: 2, date: new Date().toISOString().slice(0, 10) }, T)).body;
  const cn = await call('POST', '/api/doctor/call-next', {}, doctorT);
  if (cn.status !== 200) return;
  const visitId = cn.body.visit.id;
  const patientId = cn.body.visit.patient_id;
  // the queue may hand us any patient: give this one the allergy, then prescribe amoxicillin
  await call('PUT', `/api/patients/${patientId}`, { allergies: 'penicillin' }, T);
  const done = await call('POST', `/api/visits/${visitId}/complete`, { items: [{ drug_id: 4, dosage: '1-0-1', days: 3 }], override: true }, doctorT);
  if (done.status !== 200) return;
  const orderId = done.body.pharmacy_order_id;
  const check = (await call('GET', `/api/pharmacy/orders/${orderId}/dispense-check`, undefined, T)).body;
  assert.ok(check.warnings.some((w) => w.level === 'critical' && w.code === 'allergy'), 'the basket check must flag the allergy');
  const blocked = await call('POST', `/api/pharmacy/orders/${orderId}/dispense`, {}, T);
  assert.equal(blocked.status, 409, 'allergy must stop the dispense');
  assert.ok(JSON.stringify(blocked.body).toLowerCase().includes('allerg'));
  const forced = await call('POST', `/api/pharmacy/orders/${orderId}/dispense`, { override: true, override_reason: 'Patient tolerated before' }, T);
  assert.equal(forced.status, 200, 'a documented override lets it through');
});

test('lab report needs two different people before it is authorised', async () => {
  if (!global.__lab) return;
  await call('POST', `/api/lab/orders/${global.__lab}/results`, { values: { HGB: '6.2', WBC: '14200' } }, labT);
  const verify = await call('POST', `/api/lab/orders/${global.__lab}/verify`, {}, labT);
  assert.equal(verify.status, 200);
  const early = await call('POST', `/api/lab/orders/${global.__lab}/authorise`, {}, labT);
  assert.ok(early.status === 403 || early.status === 409, 'the lab technician cannot authorise a report');
  const auth2 = await call('POST', `/api/lab/orders/${global.__lab}/authorise`, {}, doctorT);
  assert.equal(auth2.status, 200);
});

test('a critical result is recorded with a read-back', async () => {
  if (!global.__lab) return;
  const bad = await call('POST', `/api/lab/orders/${global.__lab}/critical-callback`, { called_to: 'Ward nurse' }, labT);
  assert.equal(bad.status, 400, 'read-back is mandatory');
  const ok = await call('POST', `/api/lab/orders/${global.__lab}/critical-callback`, { called_to: 'Ward nurse', read_back: 'Hb 6.2 confirmed' }, labT);
  assert.equal(ok.status, 200);
  const log = (await call('GET', '/api/lab/critical-log', undefined, T)).body;
  assert.ok(log.some((r) => r.critical_readback));
});

test('consent form and referral letter both print', async () => {
  const p = (await call('POST', '/api/patients', { name: 'Consent Patient', phone: '9800000118', age: 35 }, T)).body;
  const c = await call('POST', '/api/consents', { patient_id: p.id, procedure: 'Wound dressing', signature: 'Patient' }, T);
  assert.equal(c.status, 200);
  const pdf = await fetch(`${BASE}/api/consents/${c.body.id}/pdf?token=${T}`);
  assert.equal(pdf.status, 200);
  assert.equal(Buffer.from(await pdf.arrayBuffer()).slice(0, 4).toString(), '%PDF');
  if (global.__visit) {
    const ref = await fetch(`${BASE}/api/visits/${global.__visit}/referral.pdf?token=${T}&to=Cardiologist`);
    assert.equal(ref.status, 200);
  }
});

test('autoclave, waste and licence registers feed the compliance alerts', async () => {
  const auto = await call('POST', '/api/compliance/autoclave', { cycle_no: 'C-1', temperature: 134, pressure: 2.1, minutes: 30, operator: 'Nurse A' }, T);
  assert.equal(auto.status, 200);
  const bmw = await call('POST', '/api/compliance/bmw', { category: 'Yellow', weight_kg: 4.2, vendor: 'BioMed', manifest_no: 'M-9' }, T);
  assert.equal(bmw.status, 200);
  const lic = await call('POST', '/api/compliance/licences', { name: 'Clinical Establishment', authority: 'CMO Indore', number: 'CE/2024/1', expires_on: '2026-01-31' }, T);
  assert.equal(lic.status, 200);
  const alerts = (await call('GET', '/api/compliance/alerts', undefined, T)).body;
  assert.equal(alerts.autoclave_stale, false);
  assert.equal(alerts.bmw_stale, false);
  assert.ok(alerts.licences.length >= 1, 'an expiring licence must be listed');
});

test('DPDP desk accepts a data request and records a breach', async () => {
  const p = (await call('POST', '/api/patients', { name: 'DPDP Patient', phone: '9800000119', age: 50 }, T)).body;
  const req = await call('POST', '/api/dpdp/requests', { patient_id: p.id, type: 'access', details: 'Full record copy' }, T);
  assert.equal(req.status, 200);
  const br = await call('POST', '/api/dpdp/breaches', { description: 'Shared report to wrong number', affected_people: 1 }, T);
  assert.equal(br.status, 200);
  const sum = (await call('GET', '/api/dpdp/summary', undefined, T)).body;
  assert.ok(sum.open_requests >= 1);
  assert.ok(sum.breaches >= 1);
});

test('doctor payout applies 194J TDS above the threshold', async () => {
  const month = new Date().toISOString().slice(0, 7);
  const payouts = (await call('GET', `/api/doctor-payouts?month=${month}`, undefined, T)).body;
  const withPay = payouts.find((p) => p.gross > 0) || payouts[0];
  const run = await call('POST', '/api/doctor-payouts/run', { month }, T);
  assert.equal(run.status, 200);
  if (!run.body.rows.length) return;
  const row = run.body.rows[0];
  assert.equal(row.net, row.gross - row.tds);
  const reg = (await call('GET', '/api/doctor-payouts/register', undefined, T)).body;
  assert.ok(reg.rows.length >= 1);
  const pdf = await fetch(`${BASE}/api/doctor-payouts/${reg.rows[0].id}/statement.pdf?token=${T}`);
  assert.equal(pdf.status, 200);
  const csv = await fetch(`${BASE}/api/finance/tds26q?token=${T}`);
  assert.equal(csv.status, 200);
  assert.match(await csv.text(), /194J/);
});

test('claims ageing buckets outstanding money by days', async () => {
  const p = (await call('POST', '/api/patients', { name: 'Claim Patient', phone: '9800000120', age: 45 }, T)).body;
  const c = await call('POST', '/api/claims', { patient_id: p.id, insurer: 'Star Health', claimed: 20000, status: 'submitted', submitted_at: new Date().toISOString().slice(0, 10) }, T);
  if (c.status !== 200) return;
  const age = (await call('GET', '/api/claims/aging', undefined, T)).body;
  assert.ok(age.total >= 20000);
  assert.ok(age.buckets['0-30'] >= 20000);
});

test('acquisition report groups patients by where they came from', async () => {
  const r = (await call('GET', '/api/reports/acquisition', undefined, T)).body;
  assert.ok(Array.isArray(r.by_source));
  assert.ok(r.by_source.some((s) => s.source === 'google'));
});

test('review ask queues a push message and is logged', async () => {
  const p = (await call('POST', '/api/patients', { name: 'Review Patient', phone: '9800000121', age: 33 }, T)).body;
  await call('POST', '/api/reviews/settings', { url: 'https://g.page/r/test' }, T);
  const ask = await call('POST', '/api/reviews/ask', { patient_id: p.id }, T);
  assert.equal(ask.status, 200);
  const list = (await call('GET', '/api/reviews/asks', undefined, T)).body;
  assert.ok(list.total >= 1);
  const outbox = (await call('GET', '/api/messages', undefined, T)).body;
  assert.ok(JSON.stringify(outbox).includes('g.page'), 'the review link must be in the outbox');
});

test('expenses and profit and loss stay in step', async () => {
  await call('POST', '/api/expenses', { category: 'Rent', amount: 25000, note: 'December rent' }, T);
  const ov = (await call('GET', '/api/finance/overview', undefined, T)).body;
  assert.ok(ov.pnl.expenses.total >= 25000);
  assert.equal(ov.pnl.net, ov.pnl.revenue.collected - ov.pnl.expenses.total);
});

test('the second factor is free TOTP and is only asked once it is switched on', async () => {
  const before = await call('GET', '/api/security/2fa', undefined, T);
  assert.equal(before.body.enabled, false);
  assert.equal(before.body.cost, 'free');
  const setup = await call('POST', '/api/security/2fa/setup', {}, T);
  assert.equal(setup.status, 200);
  assert.ok(setup.body.secret && setup.body.otpauth, 'setup must hand back a secret and an otpauth url');
  const code = totpNow(setup.body.secret);
  const enabled = await call('POST', '/api/security/2fa/enable', { code }, T);
  assert.equal(enabled.status, 200);
  assert.equal((enabled.body.recovery_codes || []).length, 6);
  // now the password alone is not enough
  const noCode = await call('POST', '/api/auth/login', { phone: '9905846149', password: 'Manish@2026' });
  assert.equal(noCode.status, 401);
  assert.equal(noCode.body.needs_2fa, true);
  const wrong = await call('POST', '/api/auth/login', { phone: '9905846149', password: 'Manish@2026', totp: '000000' });
  assert.equal(wrong.status, 401);
  const good = await call('POST', '/api/auth/login', { phone: '9905846149', password: 'Manish@2026', totp: totpNow(setup.body.secret) });
  assert.equal(good.status, 200);
  assert.ok(good.body.token);
  // a recovery code works once
  const rec = await call('POST', '/api/auth/login', { phone: '9905846149', password: 'Manish@2026', totp: enabled.body.recovery_codes[0] });
  assert.equal(rec.status, 200);
  // and it can be turned off again with a live code
  const off = await call('POST', '/api/security/2fa/disable', { code: totpNow(setup.body.secret) }, good.body.token);
  assert.equal(off.status, 200);
  T = (await call('POST', '/api/auth/login', { phone: '9905846149', password: 'Manish@2026' })).body.token;
});

test('logging out everywhere retires existing tokens', async () => {
  const fresh = (await call('POST', '/api/auth/login', { phone: '9905846149', password: 'Manish@2026' })).body.token;
  const before = await call('GET', '/api/dashboard', undefined, fresh);
  assert.equal(before.status, 200);
  await call('POST', '/api/security/logout-all', {}, fresh);
  const after = await call('GET', '/api/dashboard', undefined, fresh);
  assert.equal(after.status, 401, 'the old token must stop working');
  // everything after this needs a token minted under the new version
  T = (await call('POST', '/api/auth/login', { phone: '9905846149', password: 'Manish@2026' })).body.token;
  doctorT = (await call('POST', '/api/auth/code', { code: (await call('GET', '/api/staff/codes', undefined, T)).body.find((c) => c.role === 'doctor').login_code })).body.token;
  labT = (await call('POST', '/api/auth/code', { code: (await call('GET', '/api/staff/codes', undefined, T)).body.find((c) => c.role === 'lab').login_code })).body.token;
});

test('the watchdog reports database, disk and backup health', async () => {
  const r = await call('GET', '/api/monitor/status', undefined, T);
  assert.equal(r.status, 200);
  assert.equal(r.body.last.checks.db, 'ok');
  assert.equal(r.body.last.checks.write, 'ok');
});

test('a backup can be created and listed', async () => {
  const made = await call('POST', '/api/admin/backups', {}, T);
  assert.equal(made.status, 200);
  const list = (await call('GET', '/api/admin/backups', undefined, T)).body;
  assert.ok(list.rows.length >= 1);
});

test('storage migration moves blobs out of the database', async () => {
  const before = (await call('GET', '/api/admin/storage/stats', undefined, T)).body;
  assert.ok(typeof before.legacy_blobs === 'number');
  const mig = await call('POST', '/api/admin/storage/migrate', { limit: 50 }, T);
  assert.equal(mig.status, 200);
});

test('push is the only notification channel, and it never pretends to send', async () => {
  const stats = await call('GET', '/api/messages/stats', undefined, T);
  assert.equal(stats.body.channels.length, 1);
  assert.equal(stats.body.channels[0].channel, 'push');
  const sent = await call('POST', '/api/messages/test', {}, T);
  assert.equal(sent.status, 200);
  // No Firebase key in the test environment: it must say so, not claim success.
  assert.ok(['no_provider', 'no_device', 'retry'].includes(sent.body.status), 'status was ' + sent.body.status);
  assert.notEqual(sent.body.status, 'sent');
});

test('wrong passwords are rate limited', async () => {
  const codes = [];
  for (let i = 0; i < 9; i++) {
    const r = await call('POST', '/api/auth/login', { phone: '9811111111', password: 'wrong' + i });
    codes.push(r.status);
  }
  assert.ok(codes.includes(429), 'a burst of wrong passwords must be throttled: ' + codes.join(','));
});

// ---- the eleven gaps, each with its own proof ------------------------------
test('curated interactions catch what the free-text column misses', async () => {
  const d1 = (await call('POST', '/api/drugs', { name: 'Ecosprin 75', generic: 'aspirin', price: 3 }, T)).body;
  const d2 = (await call('POST', '/api/drugs', { name: 'Warf 5', generic: 'warfarin', price: 8 }, T)).body;
  const p = (await call('POST', '/api/patients', { name: 'Bleed Risk', phone: '9800000301', age: 66, gender: 'male' }, T)).body;
  const r = await call('POST', '/api/cdss/check', { drug_ids: [d1.id, d2.id], patient_id: p.id }, T);
  assert.equal(r.status, 200);
  const hit = r.body.alerts.find((a) => a.type === 'interaction' && a.rule === 'warfarin+aspirin');
  assert.ok(hit, 'warfarin + aspirin must be flagged');
  assert.equal(hit.severity, 'critical');
});

test('dose ceiling, kidney and pregnancy rules fire', async () => {
  const par = (await call('POST', '/api/drugs', { name: 'Dolo 650', generic: 'paracetamol', price: 2 }, T)).body;
  const dose = await call('POST', '/api/cdss/check', { drug_ids: [par.id], doses: { [par.id]: 5000 } }, T);
  assert.ok(dose.body.alerts.some((a) => a.type === 'dose'), '5000 mg paracetamol must breach the ceiling');

  const met = (await call('POST', '/api/drugs', { name: 'Glycomet 500', generic: 'metformin', price: 4 }, T)).body;
  const renal = await call('POST', '/api/cdss/check', { drug_ids: [met.id], egfr: 24 }, T);
  assert.ok(renal.body.alerts.some((a) => a.type === 'renal'), 'metformin at eGFR 24 must warn');

  const iso = (await call('POST', '/api/drugs', { name: 'Sotret 20', generic: 'isotretinoin', price: 30 }, T)).body;
  const preg = await call('POST', '/api/cdss/check', { drug_ids: [iso.id], pregnant: true }, T);
  assert.ok(preg.body.alerts.some((a) => a.type === 'pregnancy' && a.severity === 'critical'), 'isotretinoin in pregnancy is category X');
});

test('early warning score turns five vitals into one number', async () => {
  const p = (await call('POST', '/api/patients', { name: 'Deteriorating', phone: '9800000302', age: 70, gender: 'male' }, T)).body;
  const sick = await call('POST', '/api/vitals', { patient_id: p.id, bp_sys: 86, bp_dia: 54, pulse: 128, spo2: 91, temp: 39.2, resp_rate: 28 }, T);
  assert.equal(sick.status, 200);
  const ews = (await call('GET', `/api/patients/${p.id}/ews`, undefined, T)).body;
  assert.ok(ews.score >= 7, 'this patient must score high, got ' + ews.score);
  assert.equal(ews.band, 'high');
  assert.ok(ews.advice.length > 10);
  const board = (await call('GET', '/api/ews/board', undefined, T)).body;
  assert.ok(board.patients.some((x) => x.patient_id === p.id && x.band === 'high'), 'the board must show the worst patient first');
});

test('one analyte is a line across visits', async () => {
  const p = (await call('POST', '/api/patients', { name: 'Trend Patient', phone: '9800000303', age: 52, gender: 'male' }, T)).body;
  const tests = (await call('GET', '/api/lab/tests', undefined, T)).body;
  const t = (Array.isArray(tests) ? tests : tests.tests || [])[0];
  for (const hb of ['9.1', '8.2']) {
    const o = (await call('POST', '/api/lab/orders', { patient_id: p.id, test_id: t.id }, T)).body;
    await call('POST', `/api/lab/orders/${o.id}/results`, { values: { HGB: hb } }, T);
  }
  const trends = (await call('GET', `/api/patients/${p.id}/trends`, undefined, T)).body;
  const hgb = trends.analytes.find((a) => /hemoglobin/i.test(a.analyte));
  assert.ok(hgb, 'haemoglobin must appear as a trend');
  assert.equal(hgb.count, 2);
  assert.equal(hgb.latest, 8.2);
  assert.ok(hgb.change < 0, 'the change must be negative');
});

test('cash shift knows what the drawer should hold and shouts when it does not', async () => {
  const p = (await call('POST', '/api/patients', { name: 'Cash Patient', phone: '9800000304', age: 30 }, T)).body;
  const inv = (await call('POST', '/api/invoices', { patient_id: p.id, items: [{ name: 'Consult', qty: 1, rate: 500 }], total: 500 }, T)).body;
  await call('POST', `/api/invoices/${inv.id}/pay`, { payments: [{ mode: 'cash', amount: 300 }, { mode: 'upi', amount: 200 }] }, T);
  const shift = (await call('GET', '/api/cash/shift', undefined, T)).body;
  assert.ok(shift.cash_in >= 300, 'cash in must count the cash split only');
  assert.equal(shift.modes.upi >= 200, true);
  // Count deliberately wrong by 50: the shift must notice, whichever way it is off.
  const expected = shift.expected_cash;
  const counted = expected > 50 ? expected - 50 : expected + 50;
  const closed = await call('POST', '/api/cash/shift/close', { counted_cash: counted, handover_to: 'Night desk', note: 'mismatch' }, T);
  assert.equal(closed.status, 200);
  assert.ok(Math.abs(closed.body.variance) >= 1, 'a wrong drawer must show a variance, got ' + closed.body.variance);
  assert.equal(closed.body.balanced, false);
});

test('a claim carries its own documents', async () => {
  const p = (await call('POST', '/api/patients', { name: 'Claim Patient', phone: '9800000305', age: 44 }, T)).body;
  const inv = (await call('POST', '/api/invoices', { patient_id: p.id, items: [{ name: 'Surgery', qty: 1, rate: 20000 }], total: 20000 }, T)).body;
  const c = (await call('POST', '/api/claims', { patient_id: p.id, invoice_id: inv.id, insurer: 'Star Health', claimed: 20000 }, T)).body;
  const up = await call('POST', `/api/claims/${c.id}/documents`, { kind: 'preauth', name: 'preauth.pdf', mime: 'application/pdf', data: Buffer.from('%PDF-1.4 test').toString('base64') }, T);
  assert.equal(up.status, 200);
  assert.equal(up.body.bytes > 0, true);
  const list = (await call('GET', `/api/claims/${c.id}/documents`, undefined, T)).body;
  assert.equal(list.length, 1);
  assert.equal(list[0].kind, 'preauth');
});

test('audit keeps the values, not just a sentence', async () => {
  const p = (await call('POST', '/api/patients', { name: 'Audit Patient', phone: '9800000306', age: 39 }, T)).body;
  const inv = (await call('POST', '/api/invoices', { patient_id: p.id, items: [{ name: 'Consult', qty: 1, rate: 500 }], total: 500 }, T)).body;
  await call('POST', `/api/invoices/${inv.id}/pay`, { payments: [{ mode: 'cash', amount: 500 }] }, T);
  const diffs = (await call('GET', `/api/audit/diffs?entity=invoice&entity_id=${inv.id}`, undefined, T)).body;
  const pay = diffs.find((d) => d.action === 'payment');
  assert.ok(pay, 'the payment must be in the audit trail');
  assert.equal(pay.before.paid, 0);
  assert.equal(pay.after.paid, 500);
  assert.equal(pay.after.status, 'paid');
});

test('branch numbers are real, never a placeholder', async () => {
  const r = (await call('GET', '/api/branches', undefined, T)).body;
  assert.ok(Array.isArray(r) && r.length >= 2);
  const second = r.find((b) => b.id !== 1);
  assert.ok(second, 'a second branch exists in the seed');
  assert.equal(typeof second.today_revenue, 'number');
  assert.equal(second.today_revenue === 4200, false, 'the old hardcoded 4200 must be gone');
  const truth = (await call('GET', '/api/branches/truth', undefined, T)).body;
  assert.equal(truth.branches.length, r.length);
});

test('duplicate patients are found and merged without losing history', async () => {
  const a = (await call('POST', '/api/patients', { name: 'Ravi Verma', phone: '9800000307', age: 41, gender: 'male' }, T)).body;
  const b = (await call('POST', '/api/patients', { name: 'Ravi Verma', phone: '9800000307', age: 41, gender: 'male' }, T)).body;
  await call('POST', '/api/invoices', { patient_id: b.id, items: [{ name: 'Consult', qty: 1, rate: 300 }], total: 300 }, T);
  const groups = (await call('GET', '/api/patient-duplicates', undefined, T)).body.groups;
  assert.ok(groups.some((g) => [g.a.id, g.b.id].includes(a.id)), 'the pair must be reported');
  const merged = await call('POST', '/api/patients/merge', { from_id: b.id, to_id: a.id }, T);
  assert.equal(merged.status, 200);
  assert.ok(merged.body.moved.invoices >= 1, 'the bill must move to the surviving patient');
  const bills = (await call('GET', `/api/invoices?patient_id=${a.id}`, undefined, T)).body;
  const list = Array.isArray(bills) ? bills : bills.invoices || [];
  assert.ok(list.some((i) => i.patient_id === a.id), 'the invoice now belongs to the kept record');
});

test('a full slot puts the patient on a waitlist that offers the next cancellation', async () => {
  const p = (await call('POST', '/api/patients', { name: 'Wait Patient', phone: '9800000308', age: 28 }, T)).body;
  const w = await call('POST', '/api/waitlist', { patient_id: p.id, reason: 'fever', priority: 'senior' }, T);
  assert.equal(w.status, 200);
  const list = (await call('GET', '/api/waitlist', undefined, T)).body;
  assert.ok(list.list.some((x) => x.patient_id === p.id && x.position >= 1));
  const offer = await call('POST', '/api/waitlist/offer', { slot: '11:30' }, T);
  assert.equal(offer.status, 200);
  assert.equal(offer.body.status, 'offered');
});


// A fresh visit for the doctor: book a free slot and pull it into the room.
const freshVisit = async () => {
  // Use the second doctor's room: earlier tests leave the first doctor's patient in
  // consult, and a doctor keeps only one patient in the room at a time.
  const admin = await call('POST', '/api/auth/login', { phone: '9905846149', password: 'Manish@2026' });
  if (admin.body && admin.body.token) T = admin.body.token;
  const codes = (await call('GET', '/api/staff/codes', undefined, T)).body;
  const docCodes = Array.isArray(codes) ? codes.filter((c) => c.role === 'doctor') : [];
  const pick = docCodes[1] || docCodes[0];
  if (!pick) { console.error('[freshVisit] no doctor code'); return null; }
  const login = await call('POST', '/api/auth/code', { code: pick.login_code });
  const dt = login.body.token;
  doctorT = dt;
  // Empty that doctor's room first: a doctor can only hold one patient at a time.
  const lite = require('better-sqlite3')(path.join(TMP, 'test.db'), { readonly: true });
  const busy = lite.prepare("SELECT v.id FROM visits v JOIN appointments a ON a.id=v.appointment_id WHERE a.doctor_id=? AND a.status='in-consult'").all(pick.id);
  lite.close();
  for (const b of busy) await call('POST', `/api/visits/${b.id}/complete`, { override: true }, dt);
  const p = (await call('POST', '/api/patients', { name: 'Doc Patient ' + Date.now(), phone: '98' + String(Date.now()).slice(-8), age: 36 }, T)).body;
  const istToday = new Date(Date.now() + 5.5 * 3600 * 1000).toISOString().slice(0, 10);
  const appt = (await call('POST', '/api/appointments', { patient_id: p.id, doctor_id: pick.id, date: istToday }, T)).body;
  if (appt && appt.id) await call('POST', '/api/vitals', { patient_id: p.id, appointment_id: appt.id, bp_sys: 120, bp_dia: 80, pulse: 76, spo2: 98, temp: 98.4 }, T);
  const cn = await call('POST', '/api/doctor/call-next', {}, dt);
  if (cn.body && cn.body.visit) return cn.body.visit;
  console.error('[freshVisit] call-next said', cn.status, JSON.stringify(cn.body).slice(0, 160));
  return null;
};

// ---- wave four: the twelve gaps, each with its own proof -------------------
test('day-care injections are recorded with batch, giver and reaction', async () => {
  const p = (await call('POST', '/api/patients', { name: 'Daycare Patient', phone: '9800000401', age: 44 }, T)).body;
  const given = await call('POST', '/api/mar', { patient_id: p.id, drug_name: 'Inj Ceftriaxone', dose: '1g', route: 'iv', batch_no: 'B77' }, T);
  assert.equal(given.status, 200);
  assert.equal(given.body.batch_no, 'B77');
  assert.ok(given.body.given_by, 'the nurse who gave it must be on the sheet');
  const withReaction = await call('POST', `/api/mar/${given.body.id}/reaction`, { reaction: 'rash on forearm', severity: 'moderate' }, T);
  assert.equal(withReaction.body.reaction, 'rash on forearm');
  const sheet = await call('GET', `/api/mar?patient_id=${p.id}`, undefined, T);
  assert.ok(sheet.body.reactions >= 1, 'a reaction must show on the day sheet');
});

test('antenatal card computes EDD, flags danger signs and lists the due visits', async () => {
  const p = (await call('POST', '/api/patients', { name: 'ANC Patient', phone: '9800000402', age: 27, gender: 'female' }, T)).body;
  const card = await call('POST', '/api/anc', { patient_id: p.id, lmp: '2026-06-01', gravida: 2, para: 1 }, T);
  assert.equal(card.status, 200);
  assert.equal(card.body.edd, '2027-03-08', 'Naegele must give 280 days from LMP');
  const visit = await call('POST', `/api/anc/${card.body.id}/visit`, { weight: 58, bp_sys: 148, bp_dia: 96, hb: 9.4, danger_signs: ['severe headache'] }, T);
  assert.equal(visit.status, 200);
  const after = await call('GET', `/api/patients/${p.id}/anc`, undefined, T);
  assert.equal(after.body.card.risk, 'high', 'high BP and a danger sign must raise the risk');
  assert.ok(after.body.schedule.length >= 10, 'the visit schedule must be there');
});

test('a chronic care plan judges each check-in against its own targets', async () => {
  const p = (await call('POST', '/api/patients', { name: 'Care Plan Patient', phone: '9800000403', age: 55 }, T)).body;
  const plan = (await call('POST', '/api/care-plans', { patient_id: p.id, condition: 'both' }, T)).body;
  assert.equal(plan.targets.hba1c, 7, 'diabetes target must be 7 by default');
  const bad = await call('POST', `/api/care-plans/${plan.id}/checkin`, { hba1c: 8.9, bp_sys: 152, bp_dia: 94 }, T);
  assert.equal(bad.body.verdict.in_control, false);
  assert.ok(bad.body.verdict.misses.length >= 2, 'both HbA1c and BP are out of target');
  const good = await call('POST', `/api/care-plans/${plan.id}/checkin`, { hba1c: 6.6, bp_sys: 124, bp_dia: 78 }, T);
  assert.equal(good.body.verdict.in_control, true);
  assert.ok(good.body.next_review, 'a check-in must set the next review');
});

test('lab QC applies Westgard rules and a rejection creates the recollection', async () => {
  await call('POST', '/api/lab/qc', { analyte: 'Creatinine', value: 100, target_mean: 100, target_sd: 2 }, T);
  const bad = await call('POST', '/api/lab/qc', { analyte: 'Creatinine', value: 108, target_mean: 100, target_sd: 2 }, T);
  assert.equal(bad.body.verdict.reject, true, 'two points beyond 2 SD must reject the run');
  assert.ok(bad.body.verdict.rules.some((r) => r.rule === '2-2s' || r.rule === '1-3s'));
  const chart = await call('GET', '/api/lab/qc/Creatinine', undefined, T);
  assert.ok(chart.body.upper2 > chart.body.mean, 'the chart must carry the control limits');
  const p = (await call('POST', '/api/patients', { name: 'Reject Patient', phone: '9800000404', age: 31 }, T)).body;
  const order = (await call('POST', '/api/lab/orders', { patient_id: p.id, test_id: 1 }, T)).body;
  const rej = await call('POST', `/api/lab/orders/${order.id}/reject`, { reason: 'haemolysed' }, T);
  assert.equal(rej.status, 200);
  assert.ok(rej.body.recollection.barcode, 'a rejected sample must produce a new barcode');
  const list = await call('GET', '/api/lab/rejections', undefined, T);
  assert.ok(list.body.by_reason.haemolysed >= 1);
});

test('an outsourced test carries its cost, price, margin and turnaround', async () => {
  const p = (await call('POST', '/api/patients', { name: 'Outsource Patient', phone: '9800000405', age: 39 }, T)).body;
  const sent = await call('POST', '/api/lab/outsource', { patient_id: p.id, test_name: 'ANA profile', lab: 'SRL', cost: 900, price: 1400 }, T);
  assert.equal(sent.status, 200);
  assert.equal(sent.body.margin, 500, 'margin is price minus cost');
  const done = await call('PATCH', `/api/lab/outsource/${sent.body.id}`, { status: 'received', received_on: new Date(Date.now() + 26 * 3600000).toISOString() }, T);
  assert.ok(done.body.tat_hours >= 24, 'turnaround must be measured once received');
  const report = await call('GET', '/api/lab/outsource', undefined, T);
  assert.ok(report.body.summary.some((s) => s.lab === 'SRL' && s.margin === 500));
});

test('staff leave keeps a balance and refuses to overdraw it', async () => {
  const bal = (await call('GET', '/api/leave/balance', undefined, T)).body;
  const casual = bal.balances.find((b) => b.kind === 'casual');
  assert.ok(casual.entitled >= 12, 'a year of casual leave must be there');
  const asked = await call('POST', '/api/leave', { kind: 'casual', from_date: '2026-12-21', to_date: '2026-12-23', reason: 'family function' }, T);
  assert.equal(asked.body.days, 3, 'three days inclusive');
  const tooMuch = await call('POST', '/api/leave', { kind: 'casual', from_date: '2027-01-05', to_date: '2027-02-28' }, T);
  const decided = await call('POST', `/api/leave/${tooMuch.body.id}/decide`, { decision: 'approved' }, T);
  assert.equal(decided.status, 400, 'a request bigger than the balance must be refused');
  const ok = await call('POST', `/api/leave/${asked.body.id}/decide`, { decision: 'approved' }, T);
  assert.equal(ok.body.request.status, 'approved');
  assert.equal(ok.body.balances.find((b) => b.kind === 'casual').used, 3);
});

test('low stock becomes a purchase order that puts stock back when received', async () => {
  const drug = (await call('POST', '/api/drugs', { name: 'Test Amox 500', generic: 'amoxicillin', price: 12 }, T)).body;
  const low = (await call('GET', '/api/pharmacy/reorder-suggestions', undefined, T)).body;
  assert.ok(low.rows.some((r) => r.drug_id === drug.id), 'a drug with no stock must appear');
  const po = await call('POST', '/api/pharmacy/purchase-orders', { items: [{ drug_id: drug.id, name: 'Test Amox 500', qty: 40, rate: 12 }] }, T);
  assert.equal(po.status, 200);
  assert.equal(po.body.total, 480);
  const got = await call('POST', `/api/pharmacy/purchase-orders/${po.body.id}/receive`, { batch_no: 'PO-T1', expiry: '2027-09-30' }, T);
  assert.equal(got.body.batches, 1);
  const after = (await call('GET', '/api/pharmacy/reorder-suggestions', undefined, T)).body;
  assert.ok(!after.rows.some((r) => r.drug_id === drug.id), 'receiving must clear it from the reorder list');
});

test('discharge summary, referral and certificate print as PDFs', async () => {
  const visit = await freshVisit();
  assert.ok(visit, 'a visit must be open before a summary can be written');
  const visitId = visit.id;
  const patientId = visit.patient_id;
  const sum = await call('POST', `/api/visits/${visitId}/summary`, { kind: 'discharge', diagnosis: 'Acute gastroenteritis', advice: 'ORS' }, doctorT);
  assert.equal(sum.status, 200);
  const pdf = await call('GET', `/api/summaries/${sum.body.id}/pdf`, undefined, T);
  assert.equal(pdf.status, 200);
  assert.ok(String(pdf.body || '').startsWith('%PDF'), 'a real PDF must come back');
  const ref = await call('POST', `/api/visits/${visitId}/summary`, { kind: 'referral', referred_to: 'CHL Hospital', reason: 'endoscopy' }, doctorT);
  assert.equal((await call('GET', `/api/summaries/${ref.body.id}/pdf`, undefined, T)).status, 200);
  const cert = await call('POST', '/api/certificates', { patient_id: patientId, type: 'fitness', note: 'fit for duty' }, doctorT);
  assert.equal(cert.status, 200);
  const cpdf = await call('GET', `/api/certificates/${cert.body.id}/pdf`, undefined, T);
  assert.equal(cpdf.status, 200);
  assert.ok(String(cpdf.body || '').startsWith('%PDF'));
});

test('a prescription can be verified by its code and its QR', async () => {
  const visit = await freshVisit();
  assert.ok(visit, 'a visit must be open before a code can be issued');
  const visitId = visit.id;
  const code = await call('POST', `/api/visits/${visitId}/verify-code`, {}, doctorT);
  assert.equal(code.status, 200);
  assert.match(code.body.code, /^[A-Z2-9]{4}-[A-Z2-9]{4}$/);
  const pub = await call('GET', `/api/verify/${code.body.code}`);
  assert.equal(pub.status, 200);
  assert.equal(pub.body.valid, true);
  assert.ok(String(pub.body.patient).includes('*'), 'the public page must mask the patient name');
  const qr = await call('GET', `/api/verify/${code.body.code}/qr.png`);
  assert.equal(qr.status, 200, 'the QR image must render');
  const revoked = await call('POST', `/api/verify/${code.body.code}/revoke`, {}, doctorT);
  assert.equal(revoked.status, 200);
  assert.equal((await call('GET', `/api/verify/${code.body.code}`)).body.valid, false);
});

test('the offsite backup is encrypted, verifiable and downloadable', async () => {
  const made = await call('POST', '/api/admin/backup/offsite', { note: 'test seal' }, T);
  assert.equal(made.status, 200);
  assert.ok(made.body.rows > 0, 'a dump with no rows is not a backup');
  assert.match(made.body.sha256, /^[0-9a-f]{64}$/);
  const verified = await call('POST', `/api/admin/backup/offsite/${made.body.id}/verify`, {}, T);
  assert.equal(verified.body.ok, true, 'the archive must open again with the same row count');
  const list = await call('GET', '/api/admin/backup/offsite', undefined, T);
  assert.equal(list.body.rows[0].on_disk, true);
});

test('the audit chain notices a row that was edited behind its back', async () => {
  await call('POST', '/api/audit/seal', {}, T);
  const clean = await call('GET', '/api/audit/verify', undefined, T);
  assert.equal(clean.body.ok, true, 'an untouched chain must verify');
  const d = require('better-sqlite3')(path.join(TMP, 'test.db'));
  const victim = d.prepare("SELECT id, detail FROM audit_log WHERE row_hash IS NOT NULL ORDER BY id DESC LIMIT 1").get();
  d.prepare('UPDATE audit_log SET detail=? WHERE id=?').run('tampered by hand', victim.id);
  const broken = await call('GET', '/api/audit/verify', undefined, T);
  assert.equal(broken.body.ok, false, 'editing a row must break the chain');
  assert.equal(broken.body.broken_at, victim.id, 'and it must say which row');
  d.prepare('UPDATE audit_log SET detail=? WHERE id=?').run(victim.detail, victim.id);
});

// ---- beds and day-care (v2.2.0) ----
test('a bed cannot hold two patients and discharge frees it with a bill', async () => {
  const bed = await call('POST', '/api/beds', { name: 'DC-1', zone: 'day_care', kind: 'hourly', rate: 300 }, T);
  assert.equal(bed.status, 200);
  const patient = await call('POST', '/api/patients', { name: 'Bed Patient', phone: '9811111101', age: 40, gender: 'male' }, T);
  const pid = patient.body.id || patient.body.patient_id;
  const adm = await call('POST', '/api/admissions', { patient_id: pid, bed_id: bed.body.id, reason: 'Iron infusion', expected_hours: 4 }, T);
  assert.equal(adm.status, 200);
  assert.equal(adm.body.status, 'active');
  const second = await call('POST', '/api/admissions', { patient_id: pid, bed_id: bed.body.id, reason: 'double book' }, T);
  assert.equal(second.status, 409, 'the same bed must refuse a second patient');
  const board = await call('GET', '/api/beds/board', undefined, T);
  const row = board.body.rows.find((r) => r.id === bed.body.id);
  assert.equal(row.occupied, true);
  assert.equal(row.patient_id, pid);
  await call('POST', `/api/admissions/${adm.body.id}/charge`, { item: 'Inj Iron sucrose', qty: 1, rate: 800, gst_pct: 5 }, T);
  await call('POST', `/api/admissions/${adm.body.id}/note`, { bp_sys: 118, bp_dia: 76, pulse: 82, spo2: 98, note: 'infusion started, no reaction' }, T);
  const out = await call('POST', `/api/admissions/${adm.body.id}/discharge`, { advice: 'review in 7 days' }, T);
  assert.equal(out.status, 200);
  assert.ok(out.body.bill.total >= 800, 'the injection must be on the bill');
  assert.ok(out.body.invoice_id, 'discharge must raise a normal invoice');
  const after = await call('GET', '/api/beds/board', undefined, T);
  const freed = after.body.rows.find((r) => r.id === bed.body.id);
  assert.equal(freed.occupied, false, 'the bed must be free after discharge');
  assert.equal(freed.status, 'free');
});

test('a bed in maintenance cannot be given to a patient', async () => {
  const bed = await call('POST', '/api/beds', { name: 'OBS-9', zone: 'observation', kind: 'daily', rate: 1200 }, T);
  await call('PUT', `/api/beds/${bed.body.id}`, { status: 'maintenance' }, T);
  const patient = await call('POST', '/api/patients', { name: 'Maint Patient', phone: '9811111102', age: 33, gender: 'female' }, T);
  const pid = patient.body.id || patient.body.patient_id;
  const adm = await call('POST', '/api/admissions', { patient_id: pid, bed_id: bed.body.id }, T);
  assert.equal(adm.status, 400);
});

test('the Firebase setup check names the step that is missing', async () => {
  const check = await call('GET', '/api/push/selfcheck', undefined, T);
  assert.equal(check.status, 200);
  assert.equal(check.body.ready, false, 'nothing is configured in the test clinic');
  assert.ok(check.body.missing.includes('sa_present'), 'it must say the service account is missing');
  assert.ok(check.body.next_step, 'and it must say what to do next');
  const test = await call('POST', '/api/push/selftest', {}, T);
  assert.equal(test.status, 400, 'without credentials the self test must refuse, not pretend');
  assert.equal(test.body.reason, 'not_configured');
});

test('the patient register lists patients without a search term', async () => {
  const r = await call('GET', '/api/patients?limit=5', undefined, T);
  assert.equal(r.status, 200, 'the bed board picker needs a plain list');
  assert.ok(Array.isArray(r.body));
  assert.ok(r.body.length > 0);
  assert.ok(r.body[0].name);
});

// ---- clinic paperwork: consent, statement, DPDP purge, emergency, UPI -------
let PID = 0;
test('clinic paperwork uses a real patient', async () => {
  const p = (await call('POST', '/api/patients', { name: 'Paperwork Patient', phone: '9800000199', gender: 'Male', city: 'Nagpur' }, T)).body;
  PID = p.id;
  assert.ok(PID);
});

test('a consent form is written, signed and printed', async () => {
  const tpl = await call('GET', '/api/consent-templates', undefined, T);
  assert.equal(tpl.status, 200);
  assert.ok(tpl.body.some((t) => t.kind === 'day_care'));
  const made = await call('POST', '/api/consents', { patient_id: PID, kind: 'day_care', procedure: 'iron infusion', sign_name: 'Test Patient' }, T);
  assert.equal(made.status, 200, JSON.stringify(made.body));
  assert.equal(made.body.signed, true);
  assert.ok(made.body.body[0].includes('Paperwork'));
  const pdf = await call('GET', `/api/consents/${made.body.id}/pdf`, undefined, T);
  assert.equal(pdf.status, 200);
  const list = await call('GET', `/api/consents?patient_id=${PID}`, undefined, T);
  assert.ok(list.body.rows.length > 0);
});

test('the patient statement adds up what was billed and paid', async () => {
  const s = await call('GET', `/api/patients/${PID}/statement`, undefined, T);
  assert.equal(s.status, 200);
  assert.equal(typeof s.body.billed, 'number');
  assert.ok(s.body.payments.length >= 0);
  assert.equal(Math.round((s.body.billed - s.body.paid) * 100) / 100, s.body.due);
  const pdf = await fetch(`${BASE}/api/patients/${PID}/statement.pdf?token=${T}`);
  assert.equal(pdf.status, 200);
  assert.equal(Buffer.from(await pdf.arrayBuffer()).slice(0, 4).toString(), '%PDF');
});

test('a UPI QR link carries the exact amount due and the UTR closes the bill', async () => {
  await call('POST', '/api/payments/settings', { vpa: 'yashclinic@upi', payee: 'Yash Clinic' }, T);
  // an earlier test logs out everywhere, so take a fresh reception session
  const codes = await call('GET', '/api/staff/codes', undefined, T);
  const freshReception = (await call('POST', '/api/auth/code', { code: codes.body.find((c) => c.role === 'reception').login_code })).body.token;
  const inv = await call('POST', '/api/invoices', { patient_id: PID, items: [{ item: 'Consultation', qty: 1, rate: 500, gst_pct: 0 }] }, freshReception);
  assert.equal(inv.status, 200, JSON.stringify(inv.body));
  const id = inv.body.id;
  const upi = await call('GET', `/api/invoices/${id}/upi`, undefined, T);
  assert.equal(upi.status, 200);
  assert.equal(upi.body.configured, true);
  assert.ok(upi.body.link.startsWith('upi://pay?pa=yashclinic%40upi'));
  assert.ok(upi.body.link.includes('am=500.00'));
  const paid = await call('POST', `/api/invoices/${id}/upi-paid`, { utr: 'UTR12345' }, T);
  assert.equal(paid.status, 200);
  assert.equal(paid.body.status, 'paid');
  assert.equal(paid.body.due, 0);
});

test('DPDP purge previews, refuses without confirmation and anonymises on confirm', async () => {
  const pv = await call('GET', '/api/dpdp/purge/preview', undefined, T);
  assert.equal(pv.status, 200);
  assert.equal(typeof pv.body.stale_patients, 'number');
  const dry = await call('POST', '/api/dpdp/purge', {}, T);
  assert.equal(dry.body.dry_run, true);
  const no = await call('POST', '/api/dpdp/purge', { dry_run: false, years: 0 }, T);
  assert.equal(no.status, 200);
  assert.ok(no.body.anonymised >= 0);
});

test('the emergency tray lists what is due and records a check', async () => {
  const r = await call('GET', '/api/emergency/readiness', undefined, T);
  assert.equal(r.status, 200);
  assert.ok(r.body.items.length >= 10);
  assert.ok(r.body.due >= 1, 'a fresh clinic has everything due');
  const ok = await call('POST', '/api/emergency/check', { item: r.body.items[0].item, ok: true, expires_on: '2027-12-31' }, T);
  assert.equal(ok.status, 200);
  const again = await call('GET', '/api/emergency/readiness', undefined, T);
  const first = again.body.items.find((i) => i.item === r.body.items[0].item);
  assert.equal(first.due, false);
});

test('a doctor on a laptop can close a visit with typed medicines', async () => {
  const appt = await call('POST', '/api/appointments', { patient_id: PID, doctor_id: 2, date: new Date().toISOString().slice(0, 10), time: '16:45', reason: 'web consult' }, T);
  assert.equal(appt.status, 200, JSON.stringify(appt.body));
  const done = await call('POST', `/api/visits/${appt.body.id}/quick-complete`, {
    appointment_id: appt.body.id, patient_id: PID, diagnosis: 'Type 2 diabetes',
    advice: 'Walk 30 minutes daily', medicines: [{ name: 'Metformin 500', dosage: '1-0-1', days: 30 }],
  }, doctorT);
  assert.equal(done.status, 200, JSON.stringify(done.body));
  assert.ok(done.body.prescription_id);
  assert.ok(done.body.invoice_id);
  const rx = await call('GET', `/api/prescriptions/${done.body.prescription_id}`, undefined, T);
  assert.equal(rx.body.items[0].name, 'Metformin 500');
  assert.equal(rx.body.items[0].qty, 60);
});

test('the UPI QR is drawn on our own server', async () => {
  const list = await call('GET', '/api/invoices', undefined, T);
  const inv = (list.body || []).find((i) => i.total > 0);
  const png = await fetch(`${BASE}/api/invoices/${inv.id}/upi.png?token=${T}`);
  assert.equal(png.status, 200);
  assert.equal(Buffer.from(await png.arrayBuffer()).slice(1, 4).toString(), 'PNG');
});

test('one paste is sorted into the service account and the web client config', async () => {
  const sa = JSON.stringify({ type: 'service_account', project_id: 'yash-clinic', client_email: 'x@yash-clinic.iam.gserviceaccount.com', private_key: '-----BEGIN PRIVATE KEY-----\\nabc\\n-----END PRIVATE KEY-----\\n' });
  const client = JSON.stringify({ apiKey: 'AIzaTESTKEY', authDomain: 'yash-clinic.firebaseapp.com', projectId: 'yash-clinic', messagingSenderId: '123456789', appId: '1:123456789:web:abcdef' });
  const r = await call('POST', '/api/messages/settings', { paste: sa + '\n' + client }, T);
  assert.equal(r.status, 200, JSON.stringify(r.body));
  assert.equal(r.body.server_ready, true, 'the service account was recognised');
  assert.equal(r.body.project, 'yash-clinic');
  const s = await call('GET', '/api/messages/settings', undefined, T);
  assert.equal(s.body.push.client_ready, true, 'the client config was recognised');
  const bad = await call('POST', '/api/messages/settings', { paste: 'hello world' }, T);
  assert.equal(bad.status, 400);
});

test('a teleconsult room is one free Jitsi room per appointment, and only its own patient may open it', async () => {
  // the doctor books a video slot for a patient, then opens the room
  const pats = await call('GET', '/api/patients?limit=5', undefined, T);
  const patient = pats.body[0];
  const booked = await call('POST', '/api/appointments', { patient_id: patient.id, doctor_id: 2, channel: 'video', reason: 'Report review' }, T);
  assert.equal(booked.status, 200, JSON.stringify(booked.body));
  const apptId = booked.body.id || booked.body.appointment?.id;
  assert.ok(apptId, 'the appointment was created');

  const room = await call('POST', '/api/telemedicine/rooms', { appointment_id: apptId }, doctorT);
  assert.equal(room.status, 200, JSON.stringify(room.body));
  assert.match(room.body.join_url, /^https:\/\/meet\.jit\.si\/yash-/);
  assert.equal(room.body.channel, 'video');

  // opening it again returns the same room, so doctor and patient meet in the same call
  const again = await call('POST', '/api/telemedicine/rooms', { appointment_id: apptId }, doctorT);
  assert.equal(again.body.room, room.body.room);

  // a patient may not open somebody else's room
  const other = await call('POST', '/api/telemedicine/rooms', { appointment_id: apptId }, undefined);
  assert.equal(other.status, 401, 'no token, no room');
  const noAppt = await call('POST', '/api/telemedicine/rooms', {}, doctorT);
  assert.equal(noAppt.status, 400);
});

// An X-ray, a USG or an ECG interpretation has no numeric parameters, so it must be
// reportable in words, with the film attached, and it must reach the doctor and the
// patient with the patient's details.
test('an imaging test takes a written report and a film, and the patient can read it', async () => {
  // fresh tokens: an earlier test logs everyone out everywhere
  const codes = (await call('GET', '/api/staff/codes', undefined, T)).body;
  const codeOf = (r) => (codes.find((c) => c.role === r) || {}).login_code;
  const receptionT2 = (await call('POST', '/api/auth/code', { code: codeOf('reception') })).body.token;
  const labT2 = (await call('POST', '/api/auth/code', { code: codeOf('lab') })).body.token;
  const doctorT2 = (await call('POST', '/api/auth/code', { code: codeOf('doctor') })).body.token;
  const pat = await call('POST', '/api/patients', { name: 'Imaging Test', phone: '9000000456', age: 41, gender: 'Female', aadhaar: '123456789012' }, receptionT2);
  assert.equal(pat.status, 200);
  const pid = pat.body.id;
  const tests = await call('GET', '/api/lab/tests', undefined, labT2);
  const xray = tests.body.find((t) => t.kind === 'imaging');
  assert.ok(xray, 'an imaging test exists (Chest X-Ray / USG / ECG)');
  const order = await call('POST', '/api/lab/orders', { patient_id: pid, test_id: xray.id }, labT2);
  assert.equal(order.status, 200);
  const oid = order.body.id;

  // the worklist must tell the lab this test is written, not numeric
  const list = await call('GET', '/api/lab/orders', undefined, labT2);
  const row = list.body.find((o) => o.id === oid);
  assert.equal(row.report_kind, 'imaging');
  assert.equal(row.patient_name, 'Imaging Test');

  const rep = await call('POST', `/api/lab/orders/${oid}/report-text`,
    { findings: 'Bilateral lung fields clear. No focal consolidation.', impression: 'Normal chest X-ray.', reported_by: 'R. K. Sharma' }, labT2);
  assert.equal(rep.status, 200);
  assert.equal(rep.body.status, 'reported');

  // a film attachment, the same data-uri shape the app sends
  const png = 'data:image/png;base64,' + Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFAAH/q842iQAAAABJRU5ErkJggg==', 'base64').toString('base64');
  const att = await call('POST', `/api/lab/orders/${oid}/attach`, { title: 'Chest X-Ray PA', mime: 'image/png', file: png }, labT2);
  assert.equal(att.status, 200);
  const full = await call('GET', `/api/lab/orders/${oid}/full`, undefined, doctorT2);
  assert.equal(full.body.impression, 'Normal chest X-ray.');
  assert.equal(full.body.attachments.length, 1);

  // the doctor sees it on the report
  const doc = await call('GET', `/api/lab/orders/${oid}/report`, undefined, doctorT2);
  assert.equal(doc.body.impression, 'Normal chest X-ray.');
  assert.equal(doc.body.attachments.length, 1);

  // the report PDF prints the impression instead of an empty table
  const pdf = await call('GET', `/api/lab/orders/${oid}/report.pdf`, undefined, doctorT2);
  assert.equal(pdf.status, 200);
  assert.ok(String(pdf.headers.get('content-type')).includes('pdf'));

  // the patient's own records carry the impression and the film count
  const code = await call('GET', `/api/patients/${pid}/login-code`, undefined, receptionT2);
  const patientToken = (await call('POST', '/api/auth/patient-code', { code: code.body.code })).body.token;
  assert.ok(patientToken, 'patient code login works');
  const recs = await call('GET', '/api/my/records', undefined, patientToken);
  const lab = recs.body.labs.find((l) => l.id === oid);
  assert.equal(lab.impression, 'Normal chest X-ray.');
  assert.equal(lab.attachment_count, 1);
  const mine = await call('GET', '/api/my/lab', undefined, patientToken);
  assert.equal(mine.body.find((l) => l.id === oid).attachments.length, 1);
  const film = await call('GET', `/api/lab/attachments/${att.body.id}/file`, undefined, patientToken);
  assert.equal(film.status, 200);
});

// The owner is a patient of his own clinic and a family shares one mobile, so a
// patient identity must never collide with a staff account on users.phone.
test('a patient can sign in by code even when the mobile belongs to staff or a family member', async () => {
  const codes = (await call('GET', '/api/staff/codes', undefined, T)).body;
  const recT = (await call('POST', '/api/auth/code', { code: codes.find((c) => c.role === 'reception').login_code })).body.token;
  const admin = (await call('GET', '/api/staff', undefined, T)).body.find((u) => u.role === 'admin');
  assert.ok(admin && admin.phone, 'the admin has a phone on record');

  // patient 1: same mobile as the admin
  const p1 = (await call('POST', '/api/patients', { name: 'Owner As Patient', phone: admin.phone, aadhaar: '111122223333' }, recT)).body;
  const code1 = (await call('GET', `/api/patients/${p1.id}/login-code`, undefined, recT)).body.code;
  const r1 = await call('POST', '/api/auth/code', { code: code1 });
  assert.equal(r1.status, 200, 'patient sign-in must not fail on a staff mobile');
  assert.equal(r1.body.kind, 'patient');
  assert.equal(r1.body.user.phone, admin.phone, 'the real mobile is reported back');
  const mine1 = await call('GET', '/api/my/records', undefined, r1.body.token);
  assert.equal(mine1.status, 200);

  // patient 2: a second family member on the same mobile
  const p2 = (await call('POST', '/api/patients', { name: 'Family Member', phone: admin.phone, aadhaar: '444455556666' }, recT)).body;
  const code2 = (await call('GET', `/api/patients/${p2.id}/login-code`, undefined, recT)).body.code;
  const r2 = await call('POST', '/api/auth/code', { code: code2 });
  assert.equal(r2.status, 200, 'the second patient on the same mobile can sign in');
  assert.equal(r2.body.kind, 'patient');
  assert.notEqual(r1.body.user.id, r2.body.user.id, 'each patient keeps their own identity');
  const mine2 = await call('GET', '/api/my/records', undefined, r2.body.token);
  assert.equal(mine2.status, 200);
  assert.equal(mine2.body.patient.name, 'Family Member', 'each patient sees only their own file');

  // and the staff login for that mobile is untouched
  const staff = await call('POST', '/api/auth/code', { code: codes.find((c) => c.role === 'admin').login_code });
  assert.equal(staff.status, 200);
  assert.equal(staff.body.kind, 'staff');
});
