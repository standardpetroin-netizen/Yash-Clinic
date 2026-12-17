'use strict';
/**
 * Yash Clinic HR + Payroll engine.
 *
 * Mounted from index.js as require('./hr')({ app, db, auth, audit, notify, today, J, parse }).
 * Everything an Indian OPD clinic needs to run salaries without a spreadsheet:
 *   salary structure (basic/HRA/allowances), PF, ESI, professional tax (MP), TDS (new regime),
 *   leave balances and encashment, public holidays, attendance regularisation, overtime,
 *   advances and loan EMIs, bonus/incentive/arrears, doctor revenue share, payroll runs with a
 *   draft -> approved -> paid lifecycle, payslips (JSON + printable HTML), bank transfer file,
 *   PF/ESI challan sheets, Tally voucher export, full and final settlement, and an HR dashboard.
 */

const DEFAULT_POLICY = {
  working_days_basis: 'calendar', // calendar | fixed26
  pf_enabled: true, pf_rate: 12, pf_wage_cap: 15000, employer_pf_rate: 12, // employer 3.67 EPF + 8.33 EPS
  esi_enabled: true, esi_wage_limit: 21000, esi_emp_rate: 0.75, esi_er_rate: 3.25,
  pt_enabled: true, // Madhya Pradesh monthly professional tax slabs
  pt_slabs: [{ upto: 18750, tax: 0 }, { upto: 25000, tax: 125 }, { upto: 33333, tax: 167 }, { upto: 1e12, tax: 208 }],
  ot_multiplier: 1.5, ot_after_minutes: 540, // paid overtime after 9 hours
  late_grace_min: 15, late_per_deduction_days: 3, // every 3 late marks = 1 day cut
  shift_start: '10:00',
  tds_enabled: true, std_deduction: 75000, rebate_limit: 1200000, cess: 4,
  tds_slabs: [{ upto: 400000, rate: 0 }, { upto: 800000, rate: 5 }, { upto: 1200000, rate: 10 }, { upto: 1600000, rate: 15 }, { upto: 2000000, rate: 20 }, { upto: 2400000, rate: 25 }, { upto: 1e12, rate: 30 }],
  bonus_pct: 8.33, bonus_wage_cap: 7000, // statutory bonus
  gratuity_years: 5,
  leave_types: { casual: 12, sick: 8, earned: 15 },
  hra_pct_of_basic: 40, basic_pct_of_gross: 50,
  // ---- automation (the engine runs itself unless an admin turns it off) ----
  auto_enabled: true,          // create last month's draft payroll on its own
  auto_run_day: 1,             // day of the month the draft appears
  auto_approve: false,         // true = approve it too, no human step
  auto_notify: true,           // tell staff when the salary is paid
  auto_leave_accrual: true,    // add earned leave every month
  leave_accrual_per_month: 1.25
};

module.exports = function mountHr({ app, db, auth, audit, notify, today, J, parse }) {
  db.exec(`
CREATE TABLE IF NOT EXISTS salary_structure (
  user_id INTEGER PRIMARY KEY, gross REAL DEFAULT 0, basic REAL DEFAULT 0, hra REAL DEFAULT 0, conveyance REAL DEFAULT 0,
  medical REAL DEFAULT 0, special REAL DEFAULT 0, other REAL DEFAULT 0, pf_applicable INTEGER DEFAULT 1, esi_applicable INTEGER DEFAULT 1,
  pt_applicable INTEGER DEFAULT 1, tds_applicable INTEGER DEFAULT 1, pf_on_actual INTEGER DEFAULT 0, tax_declared_80c REAL DEFAULT 0,
  bank_name TEXT, bank_account TEXT, bank_ifsc TEXT, pan TEXT, uan TEXT, esi_no TEXT, aadhaar_last4 TEXT,
  joined_on TEXT, employment TEXT DEFAULT 'permanent', designation TEXT, department TEXT, updated_at TEXT
);
CREATE TABLE IF NOT EXISTS leave_balance (
  id INTEGER PRIMARY KEY AUTOINCREMENT, user_id INTEGER, year INTEGER, type TEXT, allotted REAL DEFAULT 0, used REAL DEFAULT 0,
  UNIQUE(user_id, year, type)
);
CREATE TABLE IF NOT EXISTS holidays (id INTEGER PRIMARY KEY AUTOINCREMENT, date TEXT UNIQUE, name TEXT, paid INTEGER DEFAULT 1);
CREATE TABLE IF NOT EXISTS regularizations (
  id INTEGER PRIMARY KEY AUTOINCREMENT, user_id INTEGER, date TEXT, check_in TEXT, check_out TEXT, reason TEXT,
  status TEXT DEFAULT 'pending', decided_by INTEGER, created_at TEXT DEFAULT CURRENT_TIMESTAMP
);
CREATE TABLE IF NOT EXISTS advances (
  id INTEGER PRIMARY KEY AUTOINCREMENT, user_id INTEGER, kind TEXT DEFAULT 'advance', amount REAL, emi REAL, balance REAL,
  reason TEXT, status TEXT DEFAULT 'active', given_on TEXT, created_at TEXT DEFAULT CURRENT_TIMESTAMP
);
CREATE TABLE IF NOT EXISTS pay_adjustments (
  id INTEGER PRIMARY KEY AUTOINCREMENT, user_id INTEGER, month TEXT, kind TEXT, label TEXT, amount REAL,
  created_by INTEGER, created_at TEXT DEFAULT CURRENT_TIMESTAMP
);
CREATE TABLE IF NOT EXISTS payroll_runs (
  id INTEGER PRIMARY KEY AUTOINCREMENT, month TEXT UNIQUE, status TEXT DEFAULT 'draft', total_gross REAL DEFAULT 0,
  total_net REAL DEFAULT 0, total_employer REAL DEFAULT 0, staff_count INTEGER DEFAULT 0, created_by INTEGER,
  approved_by INTEGER, approved_at TEXT, paid_at TEXT, created_at TEXT DEFAULT CURRENT_TIMESTAMP
);
CREATE TABLE IF NOT EXISTS payslips (
  id INTEGER PRIMARY KEY AUTOINCREMENT, run_id INTEGER, user_id INTEGER, month TEXT, gross REAL, net REAL, details TEXT,
  paid INTEGER DEFAULT 0, paid_on TEXT, utr TEXT, UNIQUE(run_id, user_id)
);
CREATE TABLE IF NOT EXISTS settlements (
  id INTEGER PRIMARY KEY AUTOINCREMENT, user_id INTEGER, last_day TEXT, reason TEXT, details TEXT, net REAL,
  status TEXT DEFAULT 'draft', created_at TEXT DEFAULT CURRENT_TIMESTAMP
);
CREATE TABLE IF NOT EXISTS hr_documents (
  id INTEGER PRIMARY KEY AUTOINCREMENT, user_id INTEGER, title TEXT, kind TEXT, expiry TEXT, note TEXT, created_at TEXT DEFAULT CURRENT_TIMESTAMP
);
`);
  const cols = (t) => db.prepare(`PRAGMA table_info(${t})`).all().map((c) => c.name);
  if (!cols('attendance').includes('late_min')) db.exec('ALTER TABLE attendance ADD COLUMN late_min INTEGER DEFAULT 0');
  if (!cols('attendance').includes('status')) db.exec("ALTER TABLE attendance ADD COLUMN status TEXT DEFAULT 'present'");
  if (!cols('leaves').includes('type')) db.exec("ALTER TABLE leaves ADD COLUMN type TEXT DEFAULT 'casual'");
  if (!cols('leaves').includes('days')) db.exec('ALTER TABLE leaves ADD COLUMN days REAL');

  // ---------- policy ----------
  const getPolicy = () => { const r = db.prepare("SELECT value FROM settings WHERE key='hr_policy'").get(); return { ...DEFAULT_POLICY, ...(r ? parse(r.value, {}) : {}) }; };
  const setPolicy = (p) => db.prepare("INSERT OR REPLACE INTO settings(key,value) VALUES('hr_policy',?)").run(J(p));

  // ---------- seed once ----------
  const seeded = db.prepare("SELECT value FROM settings WHERE key='hr_seeded'").get();
  if (!seeded) {
    const y = new Date().getFullYear();
    const hol = [[`${y}-01-26`, 'Republic Day'], [`${y}-03-04`, 'Holi'], [`${y}-08-15`, 'Independence Day'], [`${y}-10-02`, 'Gandhi Jayanti'], [`${y}-11-08`, 'Diwali'], [`${y}-12-25`, 'Christmas'],
      [`${y + 1}-01-01`, "New Year's Day"], [`${y + 1}-01-26`, 'Republic Day']];
    const ih = db.prepare('INSERT OR IGNORE INTO holidays(date,name) VALUES(?,?)'); hol.forEach(([d, n]) => ih.run(d, n));
    const people = db.prepare("SELECT * FROM users WHERE role!='patient'").all();
    const ss = db.prepare(`INSERT OR IGNORE INTO salary_structure(user_id,gross,basic,hra,conveyance,medical,special,pf_applicable,esi_applicable,pt_applicable,tds_applicable,bank_name,bank_account,bank_ifsc,pan,uan,joined_on,designation,department,updated_at)
      VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`);
    const dept = { doctor: 'Clinical', nurse: 'Clinical', pharmacy: 'Pharmacy', lab: 'Diagnostics', reception: 'Front desk', support: 'Housekeeping', admin: 'Management' };
    const title = { doctor: 'Consultant', nurse: 'Staff Nurse', pharmacy: 'Pharmacist', lab: 'Lab Technician', reception: 'Front Desk Executive', support: 'Housekeeping Attendant', admin: 'Clinic Administrator' };
    people.forEach((u, i) => {
      const g = u.salary || 0; const basic = Math.round(g * 0.5); const hra = Math.round(basic * 0.4); const conv = g ? 1600 : 0; const med = g ? 1250 : 0;
      const special = Math.max(0, g - basic - hra - conv - med);
      ss.run(u.id, g, basic, hra, conv, med, special, g > 0 ? 1 : 0, g > 0 && g <= 21000 ? 1 : 0, 1, g > 0 ? 1 : 0, 'State Bank of India', '3012345' + String(67000 + i), 'SBIN0000' + String(400 + i).padStart(3, '0'),
        'ABCPY' + (1000 + i) + 'K', '1012' + String(34567800 + i), '2025-04-01', title[u.role] || 'Staff', dept[u.role] || 'General', new Date().toISOString());
    });
    const lb = db.prepare('INSERT OR IGNORE INTO leave_balance(user_id,year,type,allotted,used) VALUES(?,?,?,?,0)');
    const pol = getPolicy();
    people.forEach((u) => Object.entries(pol.leave_types).forEach(([t, n]) => lb.run(u.id, y, t, n)));
    const doc = db.prepare('INSERT INTO hr_documents(user_id,title,kind,expiry,note) VALUES(?,?,?,?,?)');
    people.filter((u) => u.license_expiry).forEach((u) => doc.run(u.id, (u.role === 'doctor' ? 'Medical council registration' : 'Professional licence') + ' ' + (u.reg_no || ''), 'licence', u.license_expiry, 'Auto-added from the staff profile'));
    const adv = db.prepare('INSERT INTO advances(user_id,kind,amount,emi,balance,reason,given_on) VALUES(?,?,?,?,?,?,?)');
    const lab = people.find((u) => u.role === 'lab'); if (lab) adv.run(lab.id, 'loan', 12000, 2000, 8000, 'Festival loan', `${y}-09-20`);
    setPolicy(DEFAULT_POLICY);
    db.prepare("INSERT OR REPLACE INTO settings(key,value) VALUES('hr_seeded','1')").run();
  }

  // ---------- helpers ----------
  const R = (n) => Math.round(Number(n) || 0);
  const monthDays = (m) => { const [y, mo] = m.split('-').map(Number); return new Date(y, mo, 0).getDate(); };
  const fyOf = (m) => { const [y, mo] = m.split('-').map(Number); return mo >= 4 ? y : y - 1; };
  const eachDay = (a, b) => { const out = []; for (let d = new Date(a + 'T00:00:00Z'); d <= new Date(b + 'T00:00:00Z'); d = new Date(d.getTime() + 86400000)) out.push(d.toISOString().slice(0, 10)); return out; };
  const isSunday = (d) => new Date(d + 'T00:00:00Z').getUTCDay() === 0;
  const mins = (t) => { if (!t) return null; const [h, m] = t.split(':').map(Number); return h * 60 + m; };
  const ptFor = (gross, pol) => { if (!pol.pt_enabled) return 0; const s = pol.pt_slabs.find((x) => gross <= x.upto); return s ? s.tax : 0; };
  const inWords = (n) => {
    const a = ['', 'One', 'Two', 'Three', 'Four', 'Five', 'Six', 'Seven', 'Eight', 'Nine', 'Ten', 'Eleven', 'Twelve', 'Thirteen', 'Fourteen', 'Fifteen', 'Sixteen', 'Seventeen', 'Eighteen', 'Nineteen'];
    const b = ['', '', 'Twenty', 'Thirty', 'Forty', 'Fifty', 'Sixty', 'Seventy', 'Eighty', 'Ninety'];
    const two = (x) => (x < 20 ? a[x] : b[Math.floor(x / 10)] + (x % 10 ? ' ' + a[x % 10] : ''));
    const three = (x) => (x >= 100 ? a[Math.floor(x / 100)] + ' Hundred' + (x % 100 ? ' ' + two(x % 100) : '') : two(x));
    n = Math.max(0, Math.round(n)); if (n === 0) return 'Zero Rupees Only';
    const cr = Math.floor(n / 1e7), lk = Math.floor((n % 1e7) / 1e5), th = Math.floor((n % 1e5) / 1e3), rest = n % 1e3; const parts = [];
    if (cr) parts.push(three(cr) + ' Crore'); if (lk) parts.push(three(lk) + ' Lakh'); if (th) parts.push(three(th) + ' Thousand'); if (rest) parts.push(three(rest));
    return parts.join(' ') + ' Rupees Only';
  };

  function tdsMonthly(annualTaxable, pol) {
    let tax = 0, prev = 0;
    for (const s of pol.tds_slabs) { const slice = Math.max(0, Math.min(annualTaxable, s.upto) - prev); tax += slice * s.rate / 100; prev = s.upto; if (annualTaxable <= s.upto) break; }
    if (annualTaxable <= pol.rebate_limit) tax = 0;
    tax = tax * (1 + pol.cess / 100);
    return tax / 12;
  }

  /** Attendance summary for one person and month, including holidays, Sundays, leave and lates. */
  function attendanceFor(uid, month, pol) {
    const total = monthDays(month); const first = month + '-01', last = month + '-' + String(total).padStart(2, '0');
    const att = db.prepare('SELECT * FROM attendance WHERE user_id=? AND date BETWEEN ? AND ?').all(uid, first, last);
    const byDate = Object.fromEntries(att.map((a) => [a.date, a]));
    const hol = new Set(db.prepare('SELECT date FROM holidays WHERE date BETWEEN ? AND ? AND paid=1').all(first, last).map((h) => h.date));
    const leaves = db.prepare("SELECT * FROM leaves WHERE user_id=? AND status='approved' AND to_date>=? AND from_date<=?").all(uid, first, last);
    const leaveDays = {}; leaves.forEach((l) => eachDay(l.from_date < first ? first : l.from_date, l.to_date > last ? last : l.to_date).forEach((d) => { leaveDays[d] = l.type || 'casual'; }));
    const rostered = new Set(db.prepare('SELECT date FROM roster WHERE user_id=? AND date BETWEEN ? AND ?').all(uid, first, last).map((r) => r.date));
    const isCurrent = month === today().slice(0, 7); const cutoff = isCurrent ? today() : last;
    let present = 0, paidLeave = 0, unpaidLeave = 0, weekoff = 0, holiday = 0, absent = 0, late = 0, otMin = 0;
    for (const d of eachDay(first, last)) {
      const a = byDate[d]; const future = d > cutoff;
      if (a) { present++; late += a.late_min > pol.late_grace_min ? 1 : 0; otMin += a.overtime_min || 0; continue; }
      if (leaveDaysHas(leaveDays, d)) { if (leaveDays[d] === 'unpaid') unpaidLeave++; else paidLeave++; continue; }
      if (hol.has(d)) { holiday++; continue; }
      if (isSunday(d) && !rostered.has(d)) { weekoff++; continue; }
      if (future) continue;
      absent++;
    }
    // No punches at all this month (biometric not yet synced / month not started): do not cut pay, flag it.
    const noData = att.length === 0 && Object.keys(leaveDays).length === 0;
    if (noData) { return { total_days: total, present: 0, paid_leave: 0, unpaid_leave: 0, weekoff, holiday, absent: 0, late_marks: 0, late_cut_days: 0, overtime_min: 0, no_attendance_data: true }; }
    const lateCut = pol.late_per_deduction_days ? Math.floor(late / pol.late_per_deduction_days) : 0;
    return { total_days: total, present, paid_leave: paidLeave, unpaid_leave: unpaidLeave, weekoff, holiday, absent, late_marks: late, late_cut_days: lateCut, overtime_min: otMin };
  }
  const leaveDaysHas = (m, d) => Object.prototype.hasOwnProperty.call(m, d);

  /** Full payslip computation for one person. */
  function computePayslip(u, ss, month, pol, opts = {}) {
    const a = attendanceFor(u.id, month, pol);
    const days = pol.working_days_basis === 'fixed26' ? 26 : a.total_days;
    const lop = Math.min(days, a.absent + a.unpaid_leave + a.late_cut_days);
    const payable = days - lop; const ratio = days ? payable / days : 1;
    const earn = (x) => R((x || 0) * ratio);
    const e = { basic: earn(ss.basic), hra: earn(ss.hra), conveyance: earn(ss.conveyance), medical: earn(ss.medical), special: earn(ss.special), other: earn(ss.other) };
    // overtime: hourly = (gross / days / 9h)
    const hourly = (ss.gross || 0) / (a.total_days || 30) / 9;
    const overtime = R((a.overtime_min / 60) * hourly * pol.ot_multiplier);
    // doctor revenue share
    let revenueShare = 0; let share = null;
    if (u.role === 'doctor') {
      const inv = db.prepare("SELECT COALESCE(SUM(total),0) s, COUNT(*) c FROM invoices WHERE doctor_id=? AND kind='opd' AND substr(created_at,1,7)=?").get(u.id, month);
      const labRef = db.prepare("SELECT COALESCE(SUM(t.price),0) s, COUNT(*) c FROM lab_orders o LEFT JOIN lab_tests t ON t.id=o.test_id WHERE o.doctor_id=? AND substr(o.created_at,1,7)=?").get(u.id, month);
      if (u.commission_type === 'percent') revenueShare = inv.s * u.commission_value / 100;
      else if (u.commission_type === 'per_patient') revenueShare = inv.c * u.commission_value;
      share = { model: u.commission_type, rate: u.commission_value, consultations: inv.c, consult_revenue: R(inv.s), lab_referrals: labRef.c, lab_revenue: R(labRef.s) };
    }
    const adj = db.prepare('SELECT * FROM pay_adjustments WHERE user_id=? AND month=?').all(u.id, month);
    const bonusAdj = adj.filter((x) => x.kind === 'bonus' || x.kind === 'incentive' || x.kind === 'arrears' || x.kind === 'reimbursement');
    const dedAdj = adj.filter((x) => x.kind === 'penalty' || x.kind === 'other_deduction');
    const extraEarn = bonusAdj.reduce((s, x) => s + x.amount, 0);
    let gross = R(Object.values(e).reduce((s, x) => s + x, 0) + overtime + revenueShare + extraEarn);
    // manual override: an admin can pin this person's gross for the month (rare, but payroll must allow it)
    const override = adj.find((x) => x.kind === 'gross_override');
    let overrideNote = null;
    if (override && Number(override.amount) > 0) {
      overrideNote = { amount: R(override.amount), reason: override.label || 'Manual gross fixed by admin', auto_gross: gross };
      e.other = R((e.other || 0) + (R(override.amount) - gross));
      gross = R(override.amount);
    }
    // statutory
    const pfWage = ss.pf_on_actual ? e.basic : Math.min(e.basic, pol.pf_wage_cap);
    const pf = pol.pf_enabled && ss.pf_applicable ? R(pfWage * pol.pf_rate / 100) : 0;
    const employerPf = pol.pf_enabled && ss.pf_applicable ? R(pfWage * pol.employer_pf_rate / 100) : 0;
    const esiWage = R(Object.values(e).reduce((s, x) => s + x, 0) + overtime);
    const esiOn = pol.esi_enabled && ss.esi_applicable && (ss.gross || 0) <= pol.esi_wage_limit;
    const esi = esiOn ? Math.ceil(esiWage * pol.esi_emp_rate / 100) : 0;
    const employerEsi = esiOn ? Math.ceil(esiWage * pol.esi_er_rate / 100) : 0;
    const pt = ss.pt_applicable ? ptFor(gross, pol) : 0;
    // TDS projected on annual taxable income
    let tds = 0;
    if (pol.tds_enabled && ss.tds_applicable) {
      const annualGross = (ss.gross || 0) * 12 + (u.role === 'doctor' ? revenueShare * 12 : 0);
      const taxable = Math.max(0, annualGross - pol.std_deduction - pf * 12 - pt * 12);
      tds = R(tdsMonthly(taxable, pol));
    }
    // advances and loan EMIs
    const emis = db.prepare("SELECT * FROM advances WHERE user_id=? AND status='active' AND balance>0").all(u.id).map((x) => ({ id: x.id, kind: x.kind, reason: x.reason, amount: Math.min(x.emi || x.balance, x.balance) }));
    const emiTotal = emis.reduce((s, x) => s + x.amount, 0);
    const otherDed = dedAdj.reduce((s, x) => s + x.amount, 0);
    const deductions = pf + esi + pt + tds + emiTotal + otherDed;
    const net = Math.max(0, gross - deductions);
    return {
      user_id: u.id, name: u.name, role: u.role, designation: ss.designation, department: ss.department, month,
      attendance: { ...a, days_in_month: days, loss_of_pay_days: lop, payable_days: payable, warning: a.no_attendance_data ? 'No attendance recorded this month. Paid in full until punches are synced.' : null },
      earnings: { ...e, overtime: overtime, revenue_share: R(revenueShare), adjustments: bonusAdj.map((x) => ({ label: x.label, kind: x.kind, amount: x.amount })) },
      deductions: { pf, esi, professional_tax: pt, tds, loan_emi: emiTotal, loan_items: emis, other: dedAdj.map((x) => ({ label: x.label, amount: x.amount })) },
      employer: { pf: employerPf, esi: employerEsi, total: employerPf + employerEsi },
      share, gross, total_deductions: R(deductions), net: R(net), net_in_words: inWords(net), override: overrideNote,
      ctc_month: R(gross + employerPf + employerEsi),
      bank: { name: ss.bank_name, account: ss.bank_account, ifsc: ss.bank_ifsc }, pan: ss.pan, uan: ss.uan, esi_no: ss.esi_no
    };
  }

  const activeStaff = () => db.prepare("SELECT * FROM users WHERE role!='patient' AND active=1 ORDER BY role,name").all();
  const structureOf = (uid) => db.prepare('SELECT * FROM salary_structure WHERE user_id=?').get(uid) || { user_id: uid, gross: 0, basic: 0, hra: 0, conveyance: 0, medical: 0, special: 0, other: 0, pf_applicable: 0, esi_applicable: 0, pt_applicable: 0, tds_applicable: 0 };

  function buildRun(month) {
    const pol = getPolicy();
    return activeStaff().map((u) => computePayslip(u, structureOf(u.id), month, pol));
  }
  const totals = (rows) => ({
    gross: rows.reduce((s, r) => s + r.gross, 0), net: rows.reduce((s, r) => s + r.net, 0), deductions: rows.reduce((s, r) => s + r.total_deductions, 0),
    employer: rows.reduce((s, r) => s + r.employer.total, 0), pf: rows.reduce((s, r) => s + r.deductions.pf + r.employer.pf, 0),
    esi: rows.reduce((s, r) => s + r.deductions.esi + r.employer.esi, 0), pt: rows.reduce((s, r) => s + r.deductions.professional_tax, 0), tds: rows.reduce((s, r) => s + r.deductions.tds, 0),
    loans: rows.reduce((s, r) => s + r.deductions.loan_emi, 0), ot: rows.reduce((s, r) => s + r.earnings.overtime, 0), share: rows.reduce((s, r) => s + r.earnings.revenue_share, 0)
  });

  // ---------- policy ----------
  app.get('/api/hr/policy', auth(['admin']), (req, res) => res.json(getPolicy()));
  app.put('/api/hr/policy', auth(['admin']), (req, res) => { const p = { ...getPolicy(), ...req.body }; setPolicy(p); audit(req.user.id, 'update', 'hr_policy', 0, 'HR policy changed'); res.json(p); });

  // ---------- salary structure ----------
  app.get('/api/hr/structure', auth(['admin']), (req, res) => {
    const rows = activeStaff().map((u) => ({ ...structureOf(u.id), user_id: u.id, name: u.name, role: u.role, commission_type: u.commission_type, commission_value: u.commission_value }));
    res.json(rows);
  });
  app.put('/api/hr/structure/:uid', auth(['admin']), (req, res) => {
    const uid = Number(req.params.uid); const b = req.body || {}; const cur = structureOf(uid);
    const pol = getPolicy();
    let { gross, basic, hra, conveyance, medical, special, other } = { ...cur, ...b };
    gross = Number(gross) || 0;
    if (b.auto !== false && b.gross !== undefined && b.basic === undefined) { // auto split a gross figure
      basic = R(gross * pol.basic_pct_of_gross / 100); hra = R(basic * pol.hra_pct_of_basic / 100); conveyance = gross ? 1600 : 0; medical = gross ? 1250 : 0; special = Math.max(0, gross - basic - hra - conveyance - medical); other = 0;
    } else { gross = R(Number(basic) + Number(hra) + Number(conveyance) + Number(medical) + Number(special) + Number(other)); }
    const flags = ['pf_applicable', 'esi_applicable', 'pt_applicable', 'tds_applicable', 'pf_on_actual'].reduce((o, k) => ({ ...o, [k]: b[k] !== undefined ? (b[k] ? 1 : 0) : cur[k] || 0 }), {});
    const f = (k) => (b[k] !== undefined ? b[k] : cur[k] || null);
    db.prepare(`INSERT OR REPLACE INTO salary_structure(user_id,gross,basic,hra,conveyance,medical,special,other,pf_applicable,esi_applicable,pt_applicable,tds_applicable,pf_on_actual,tax_declared_80c,bank_name,bank_account,bank_ifsc,pan,uan,esi_no,aadhaar_last4,joined_on,employment,designation,department,updated_at)
      VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`).run(uid, gross, basic, hra, conveyance, medical, special, other, flags.pf_applicable, flags.esi_applicable, flags.pt_applicable, flags.tds_applicable, flags.pf_on_actual,
      f('tax_declared_80c') || 0, f('bank_name'), f('bank_account'), f('bank_ifsc'), f('pan'), f('uan'), f('esi_no'), f('aadhaar_last4'), f('joined_on'), f('employment') || 'permanent', f('designation'), f('department'), new Date().toISOString());
    db.prepare('UPDATE users SET salary=? WHERE id=?').run(gross, uid);
    if (b.commission_type) db.prepare('UPDATE users SET commission_type=?, commission_value=? WHERE id=?').run(b.commission_type, Number(b.commission_value) || 0, uid);
    audit(req.user.id, 'update', 'salary_structure', uid, 'gross ' + gross);
    res.json(structureOf(uid));
  });

  // ---------- leave balances, holidays, regularisation ----------
  function ensureBalances(uid, year) { const pol = getPolicy(); const ins = db.prepare('INSERT OR IGNORE INTO leave_balance(user_id,year,type,allotted,used) VALUES(?,?,?,?,0)'); Object.entries(pol.leave_types).forEach(([t, n]) => ins.run(uid, year, t, n)); }
  function recomputeUsed(uid, year) {
    const rows = db.prepare("SELECT * FROM leaves WHERE user_id=? AND status='approved' AND substr(from_date,1,4)=?").all(uid, String(year)); const used = {};
    rows.forEach((l) => { const d = l.days || eachDay(l.from_date, l.to_date).length; used[l.type || 'casual'] = (used[l.type || 'casual'] || 0) + d; });
    db.prepare('UPDATE leave_balance SET used=0 WHERE user_id=? AND year=?').run(uid, year);
    Object.entries(used).forEach(([t, n]) => db.prepare('UPDATE leave_balance SET used=? WHERE user_id=? AND year=? AND type=?').run(n, uid, year, t));
  }
  app.get('/api/hr/leave-balance', auth(), (req, res) => {
    const year = Number(req.query.year) || new Date().getFullYear(); const own = req.user.role !== 'admin';
    const ids = own ? [req.user.id] : activeStaff().map((u) => u.id);
    const out = ids.map((id) => { ensureBalances(id, year); recomputeUsed(id, year); const u = db.prepare('SELECT name,role FROM users WHERE id=?').get(id); return { user_id: id, name: u.name, role: u.role, balances: db.prepare('SELECT type,allotted,used FROM leave_balance WHERE user_id=? AND year=?').all(id, year).map((b) => ({ ...b, left: b.allotted - b.used })) }; });
    res.json(own ? out[0] : out);
  });
  app.post('/api/hr/leave-apply', auth(), (req, res) => {
    const b = req.body || {}; const days = Number(b.days) || eachDay(b.from_date, b.to_date).length;
    const year = Number(String(b.from_date).slice(0, 4)); ensureBalances(req.user.id, year); recomputeUsed(req.user.id, year);
    const type = b.type || 'casual'; const bal = db.prepare('SELECT * FROM leave_balance WHERE user_id=? AND year=? AND type=?').get(req.user.id, year, type);
    const over = type !== 'unpaid' && bal && days > bal.allotted - bal.used;
    const r = db.prepare('INSERT INTO leaves(user_id,from_date,to_date,reason,type,days) VALUES(?,?,?,?,?,?)').run(req.user.id, b.from_date, b.to_date, b.reason || '', over ? 'unpaid' : type, days);
    res.json({ id: r.lastInsertRowid, converted_to_unpaid: !!over, days });
  });
  app.get('/api/hr/holidays', auth(), (req, res) => res.json(db.prepare('SELECT * FROM holidays ORDER BY date').all()));
  app.post('/api/hr/holidays', auth(['admin']), (req, res) => { const { date, name, paid } = req.body; db.prepare('INSERT OR REPLACE INTO holidays(date,name,paid) VALUES(?,?,?)').run(date, name, paid === false ? 0 : 1); res.json({ ok: true }); });
  app.delete('/api/hr/holidays/:id', auth(['admin']), (req, res) => { db.prepare('DELETE FROM holidays WHERE id=?').run(req.params.id); res.json({ ok: true }); });

  app.get('/api/hr/regularizations', auth(), (req, res) => {
    const own = req.user.role !== 'admin';
    res.json(db.prepare(`SELECT r.*, u.name FROM regularizations r JOIN users u ON u.id=r.user_id ${own ? 'WHERE r.user_id=' + req.user.id : ''} ORDER BY r.id DESC LIMIT 100`).all());
  });
  app.post('/api/hr/regularizations', auth(), (req, res) => { const b = req.body; const r = db.prepare('INSERT INTO regularizations(user_id,date,check_in,check_out,reason) VALUES(?,?,?,?,?)').run(req.user.id, b.date, b.check_in, b.check_out, b.reason || ''); res.json({ id: r.lastInsertRowid }); });
  app.post('/api/hr/regularizations/:id/decide', auth(['admin']), (req, res) => {
    const r = db.prepare('SELECT * FROM regularizations WHERE id=?').get(req.params.id); if (!r) return res.status(404).json({ error: 'Not found' });
    const ok = req.body.status === 'approved';
    db.prepare('UPDATE regularizations SET status=?, decided_by=? WHERE id=?').run(ok ? 'approved' : 'rejected', req.user.id, r.id);
    if (ok) {
      const ex = db.prepare('SELECT * FROM attendance WHERE user_id=? AND date=?').get(r.user_id, r.date);
      const ot = r.check_in && r.check_out ? Math.max(0, mins(r.check_out) - mins(r.check_in) - 540) : 0;
      if (ex) db.prepare('UPDATE attendance SET check_in=?, check_out=?, overtime_min=?, source=? WHERE id=?').run(r.check_in, r.check_out, ot, 'regularized', ex.id);
      else db.prepare('INSERT INTO attendance(user_id,date,check_in,check_out,source,overtime_min) VALUES(?,?,?,?,?,?)').run(r.user_id, r.date, r.check_in, r.check_out, 'regularized', ot);
    }
    audit(req.user.id, 'decide', 'regularization', r.id, req.body.status); res.json({ ok: true });
  });

  // ---------- advances, loans, adjustments ----------
  app.get('/api/hr/advances', auth(['admin']), (req, res) => res.json(db.prepare('SELECT a.*, u.name FROM advances a JOIN users u ON u.id=a.user_id ORDER BY a.status, a.id DESC').all()));
  app.post('/api/hr/advances', auth(['admin']), (req, res) => {
    const b = req.body; const amt = Number(b.amount) || 0; const emi = Number(b.emi) || amt;
    const r = db.prepare('INSERT INTO advances(user_id,kind,amount,emi,balance,reason,given_on) VALUES(?,?,?,?,?,?,?)').run(b.user_id, b.kind || 'advance', amt, emi, amt, b.reason || '', today());
    audit(req.user.id, 'create', 'advance', r.lastInsertRowid, `${b.kind || 'advance'} ${amt}`); res.json({ id: r.lastInsertRowid });
  });
  app.post('/api/hr/advances/:id/close', auth(['admin']), (req, res) => { db.prepare("UPDATE advances SET status='closed', balance=0 WHERE id=?").run(req.params.id); res.json({ ok: true }); });
  app.get('/api/hr/adjustments', auth(['admin']), (req, res) => res.json(db.prepare('SELECT p.*, u.name FROM pay_adjustments p JOIN users u ON u.id=p.user_id WHERE p.month=? ORDER BY p.id DESC').all(req.query.month || today().slice(0, 7))));
  app.post('/api/hr/adjustments', auth(['admin']), (req, res) => {
    const b = req.body; const run = db.prepare("SELECT * FROM payroll_runs WHERE month=? AND status!='draft'").get(b.month || today().slice(0, 7));
    if (run) return res.status(409).json({ error: 'This month is already approved. Reopen it first.' });
    const r = db.prepare('INSERT INTO pay_adjustments(user_id,month,kind,label,amount,created_by) VALUES(?,?,?,?,?,?)').run(b.user_id, b.month || today().slice(0, 7), b.kind, b.label || b.kind, Number(b.amount) || 0, req.user.id);
    audit(req.user.id, 'create', 'pay_adjustment', r.lastInsertRowid, `${b.kind} ${b.amount}`); res.json({ id: r.lastInsertRowid });
  });
  app.delete('/api/hr/adjustments/:id', auth(['admin']), (req, res) => { db.prepare('DELETE FROM pay_adjustments WHERE id=?').run(req.params.id); res.json({ ok: true }); });

  // ---------- payroll preview / runs ----------
  app.get('/api/hr/payroll/preview', auth(['admin']), (req, res) => {
    const month = req.query.month || today().slice(0, 7); const rows = buildRun(month); const run = db.prepare('SELECT * FROM payroll_runs WHERE month=?').get(month);
    res.json({ month, status: run ? run.status : 'preview', run_id: run ? run.id : null, rows, totals: totals(rows), policy: getPolicy() });
  });
  app.get('/api/hr/payroll/runs', auth(['admin']), (req, res) => res.json(db.prepare('SELECT * FROM payroll_runs ORDER BY month DESC').all()));
  app.post('/api/hr/payroll/run', auth(['admin']), (req, res) => {
    const month = req.body.month || today().slice(0, 7); const ex = db.prepare('SELECT * FROM payroll_runs WHERE month=?').get(month);
    if (ex && ex.status !== 'draft') return res.status(409).json({ error: `Payroll for ${month} is already ${ex.status}.` });
    const rows = buildRun(month); const t = totals(rows);
    let runId; if (ex) { runId = ex.id; db.prepare('DELETE FROM payslips WHERE run_id=?').run(runId); db.prepare('UPDATE payroll_runs SET total_gross=?, total_net=?, total_employer=?, staff_count=? WHERE id=?').run(t.gross, t.net, t.employer, rows.length, runId); }
    else runId = db.prepare('INSERT INTO payroll_runs(month,total_gross,total_net,total_employer,staff_count,created_by) VALUES(?,?,?,?,?,?)').run(month, t.gross, t.net, t.employer, rows.length, req.user.id).lastInsertRowid;
    const ins = db.prepare('INSERT INTO payslips(run_id,user_id,month,gross,net,details) VALUES(?,?,?,?,?,?)'); rows.forEach((r) => ins.run(runId, r.user_id, month, r.gross, r.net, J(r)));
    audit(req.user.id, 'create', 'payroll_run', runId, month); res.json({ run_id: runId, month, status: 'draft', totals: t });
  });
  app.post('/api/hr/payroll/:id/approve', auth(['admin']), (req, res) => {
    const run = db.prepare('SELECT * FROM payroll_runs WHERE id=?').get(req.params.id); if (!run) return res.status(404).json({ error: 'Run not found' });
    if (run.status !== 'draft') return res.status(409).json({ error: 'Only a draft can be approved.' });
    db.prepare("UPDATE payroll_runs SET status='approved', approved_by=?, approved_at=? WHERE id=?").run(req.user.id, new Date().toISOString(), run.id);
    // lock in loan recoveries
    db.prepare('SELECT * FROM payslips WHERE run_id=?').all(run.id).forEach((p) => { const d = parse(p.details, {}); (d.deductions.loan_items || []).forEach((x) => { db.prepare('UPDATE advances SET balance=MAX(0,balance-?) WHERE id=?').run(x.amount, x.id); db.prepare("UPDATE advances SET status='closed' WHERE id=? AND balance<=0").run(x.id); }); });
    audit(req.user.id, 'approve', 'payroll_run', run.id, run.month); res.json({ ok: true, status: 'approved' });
  });
  app.post('/api/hr/payroll/:id/reopen', auth(['admin']), (req, res) => {
    const run = db.prepare('SELECT * FROM payroll_runs WHERE id=?').get(req.params.id); if (!run) return res.status(404).json({ error: 'Run not found' });
    if (run.status === 'paid') return res.status(409).json({ error: 'A paid payroll cannot be reopened.' });
    if (run.status === 'approved') db.prepare('SELECT * FROM payslips WHERE run_id=?').all(run.id).forEach((p) => { const d = parse(p.details, {}); (d.deductions.loan_items || []).forEach((x) => db.prepare("UPDATE advances SET balance=balance+?, status='active' WHERE id=?").run(x.amount, x.id)); });
    db.prepare("UPDATE payroll_runs SET status='draft', approved_by=NULL, approved_at=NULL WHERE id=?").run(run.id); audit(req.user.id, 'reopen', 'payroll_run', run.id, run.month); res.json({ ok: true });
  });
  app.post('/api/hr/payroll/:id/pay', auth(['admin']), (req, res) => {
    const run = db.prepare('SELECT * FROM payroll_runs WHERE id=?').get(req.params.id); if (!run) return res.status(404).json({ error: 'Run not found' });
    if (run.status !== 'approved') return res.status(409).json({ error: 'Approve the payroll before marking it paid.' });
    const on = today(); db.prepare("UPDATE payslips SET paid=1, paid_on=?, utr=COALESCE(utr,?) WHERE run_id=?").run(on, 'NEFT' + run.month.replace('-', '') + Math.floor(Math.random() * 1e6), run.id);
    db.prepare("UPDATE payroll_runs SET status='paid', paid_at=? WHERE id=?").run(new Date().toISOString(), run.id);
    db.prepare('SELECT p.*, u.phone FROM payslips p JOIN users u ON u.id=p.user_id WHERE p.run_id=?').all(run.id).forEach((p) => { if (p.phone) notify(p.phone, `Yash Clinic: your salary of Rs ${p.net} for ${run.month} has been paid. Payslip is in the app under Me.`, null, 'sms'); });
    audit(req.user.id, 'pay', 'payroll_run', run.id, run.month); res.json({ ok: true, status: 'paid' });
  });

  // ---------- payslips ----------
  app.get('/api/hr/payslips', auth(), (req, res) => {
    const own = req.user.role !== 'admin'; const uid = own ? req.user.id : Number(req.query.user_id) || null;
    const rows = db.prepare(`SELECT p.id,p.run_id,p.user_id,p.month,p.gross,p.net,p.paid,p.paid_on,r.status run_status, u.name FROM payslips p JOIN payroll_runs r ON r.id=p.run_id JOIN users u ON u.id=p.user_id ${uid ? 'WHERE p.user_id=' + uid : ''} ${own ? "AND r.status IN ('approved','paid')" : ''} ORDER BY p.month DESC, u.name`).all();
    res.json(rows);
  });
  const slipOf = (id, user) => { const p = db.prepare('SELECT * FROM payslips WHERE id=?').get(id); if (!p) return null; if (user.role !== 'admin' && p.user_id !== user.id) return 'forbidden'; return { ...p, d: parse(p.details, {}) }; };
  app.get('/api/hr/payslips/:id', auth(), (req, res) => { const s = slipOf(req.params.id, req.user); if (!s) return res.status(404).json({ error: 'Not found' }); if (s === 'forbidden') return res.status(403).json({ error: 'Not your payslip' }); res.json({ ...s.d, paid: s.paid, paid_on: s.paid_on, utr: s.utr, id: s.id }); });
  app.get('/api/hr/payslips/:id/print', auth(), (req, res) => {
    const s = slipOf(req.params.id, req.user); if (!s) return res.status(404).send('Not found'); if (s === 'forbidden') return res.status(403).send('Not your payslip');
    const d = s.d; const c = db.prepare('SELECT * FROM clinics WHERE id=1').get() || { name: 'Yash Clinic', address: '' }; const m = (n) => '&#8377; ' + Number(n || 0).toLocaleString('en-IN');
    const earn = [['Basic', d.earnings.basic], ['House rent allowance', d.earnings.hra], ['Conveyance', d.earnings.conveyance], ['Medical allowance', d.earnings.medical], ['Special allowance', d.earnings.special], ['Other', d.earnings.other], ['Overtime', d.earnings.overtime], ['Revenue share', d.earnings.revenue_share], ...(d.earnings.adjustments || []).map((x) => [x.label, x.amount])].filter((x) => x[1]);
    const ded = [['Provident fund', d.deductions.pf], ['ESI', d.deductions.esi], ['Professional tax', d.deductions.professional_tax], ['Income tax (TDS)', d.deductions.tds], ['Loan / advance recovery', d.deductions.loan_emi], ...(d.deductions.other || []).map((x) => [x.label, x.amount])].filter((x) => x[1]);
    const rowsHtml = (a) => a.map((x) => `<tr><td>${x[0]}</td><td class="r">${m(x[1])}</td></tr>`).join('');
    res.type('html').send(`<!doctype html><meta charset="utf-8"><title>Payslip ${d.name} ${d.month}</title><style>
body{font-family:Inter,Arial,sans-serif;color:#0b1b3a;margin:0;background:#f4f7fd}.page{max-width:820px;margin:20px auto;background:#fff;border:1px solid #dfe8f6;border-radius:14px;overflow:hidden}
.head{background:linear-gradient(135deg,#1463f3,#4f8bff);color:#fff;padding:22px 28px;display:flex;justify-content:space-between;align-items:center}.head h1{margin:0;font-size:22px}.head small{opacity:.85}
.pad{padding:22px 28px}.grid{display:grid;grid-template-columns:repeat(3,1fr);gap:12px;margin-bottom:18px}.k{background:#f4f8ff;border-radius:10px;padding:10px 12px}.k b{display:block;font-size:11px;color:#66789a;text-transform:uppercase;letter-spacing:.6px}.k span{font-weight:700}
table{width:100%;border-collapse:collapse}td,th{padding:8px 10px;border-bottom:1px solid #eef2fa;font-size:13px;text-align:left}th{background:#f4f8ff;color:#66789a;font-size:11px;text-transform:uppercase;letter-spacing:.6px}.r{text-align:right}
.two{display:grid;grid-template-columns:1fr 1fr;gap:18px}.net{margin-top:18px;background:#eaf1ff;border-radius:12px;padding:14px 18px;display:flex;justify-content:space-between;align-items:center}.net b{font-size:24px;color:#0b3fa8}
.foot{padding:14px 28px;color:#66789a;font-size:11px;border-top:1px solid #eef2fa}@media print{body{background:#fff}.page{border:0;margin:0}}</style>
<div class="page"><div class="head"><div><h1>${c.name}</h1><small>${c.address || ''}</small></div><div style="text-align:right"><small>PAYSLIP</small><h1>${d.month}</h1></div></div>
<div class="pad"><div class="grid"><div class="k"><b>Employee</b><span>${d.name}</span></div><div class="k"><b>Designation</b><span>${d.designation || d.role}</span></div><div class="k"><b>Department</b><span>${d.department || '-'}</span></div>
<div class="k"><b>PAN</b><span>${d.pan || '-'}</span></div><div class="k"><b>UAN</b><span>${d.uan || '-'}</span></div><div class="k"><b>Bank</b><span>${(d.bank && d.bank.name) || '-'} ${(d.bank && d.bank.account) ? '••••' + String(d.bank.account).slice(-4) : ''}</span></div>
<div class="k"><b>Days in month</b><span>${d.attendance.days_in_month}</span></div><div class="k"><b>Payable days</b><span>${d.attendance.payable_days}</span></div><div class="k"><b>Loss of pay</b><span>${d.attendance.loss_of_pay_days}</span></div></div>
<div class="two"><table><tr><th>Earnings</th><th class="r">Amount</th></tr>${rowsHtml(earn)}<tr><td><b>Gross earnings</b></td><td class="r"><b>${m(d.gross)}</b></td></tr></table>
<table><tr><th>Deductions</th><th class="r">Amount</th></tr>${rowsHtml(ded) || '<tr><td>None</td><td class="r">-</td></tr>'}<tr><td><b>Total deductions</b></td><td class="r"><b>${m(d.total_deductions)}</b></td></tr></table></div>
<div class="net"><div><small>NET PAY</small><div style="font-size:12px;color:#66789a">${d.net_in_words}</div></div><b>${m(d.net)}</b></div>
<p style="font-size:11px;color:#66789a;margin-top:14px">Employer contribution this month: PF ${m(d.employer.pf)} • ESI ${m(d.employer.esi)} • Cost to clinic ${m(d.ctc_month)}</p></div>
<div class="foot">This is a computer generated payslip and needs no signature. ${s.paid ? 'Paid on ' + s.paid_on + (s.utr ? ' • Ref ' + s.utr : '') : 'Payment pending.'}</div></div><script>if(location.search.includes('auto'))print()</script>`);
  });

  // ---------- exports ----------
  const csv = (rows) => rows.map((r) => r.map((x) => { const s = String(x ?? ''); return /[",\n]/.test(s) ? '"' + s.replace(/"/g, '""') + '"' : s; }).join(',')).join('\n');
  const runRows = (runId) => db.prepare('SELECT p.*, u.name FROM payslips p JOIN users u ON u.id=p.user_id WHERE p.run_id=?').all(runId).map((p) => ({ ...p, d: parse(p.details, {}) }));
  app.get('/api/hr/payroll/:id/export/:kind', auth(['admin']), (req, res) => {
    const run = db.prepare('SELECT * FROM payroll_runs WHERE id=?').get(req.params.id); if (!run) return res.status(404).send('Run not found');
    const rows = runRows(run.id); const kind = req.params.kind; let body = '', name = `${kind}-${run.month}`;
    if (kind === 'bank') body = csv([['Beneficiary name', 'Account number', 'IFSC', 'Amount', 'Narration'], ...rows.filter((r) => r.net > 0).map((r) => [r.name, r.d.bank.account, r.d.bank.ifsc, r.net, 'Salary ' + run.month])]);
    else if (kind === 'register') body = csv([['Name', 'Role', 'Payable days', 'Gross', 'PF', 'ESI', 'PT', 'TDS', 'Loan EMI', 'Other deductions', 'Net'], ...rows.map((r) => [r.name, r.d.role, r.d.attendance.payable_days, r.gross, r.d.deductions.pf, r.d.deductions.esi, r.d.deductions.professional_tax, r.d.deductions.tds, r.d.deductions.loan_emi, (r.d.deductions.other || []).reduce((s, x) => s + x.amount, 0), r.net])]);
    else if (kind === 'pf') body = csv([['UAN', 'Name', 'PF wage', 'Employee 12%', 'Employer EPF 3.67%', 'Employer EPS 8.33%'], ...rows.filter((r) => r.d.deductions.pf > 0).map((r) => { const w = Math.round(r.d.deductions.pf / 0.12); return [r.d.uan, r.name, w, r.d.deductions.pf, Math.round(w * 0.0367), r.d.employer.pf - Math.round(w * 0.0367)]; })]);
    else if (kind === 'esi') body = csv([['ESI number', 'Name', 'Days', 'Wages', 'Employee 0.75%', 'Employer 3.25%'], ...rows.filter((r) => r.d.deductions.esi > 0).map((r) => [r.d.esi_no || '-', r.name, r.d.attendance.payable_days, Math.round(r.d.deductions.esi / 0.0075), r.d.deductions.esi, r.d.employer.esi])]);
    else if (kind === 'tally') {
      body = csv([['Voucher date', 'Voucher type', 'Ledger', 'Dr/Cr', 'Amount', 'Narration'],
        [run.month + '-28', 'Journal', 'Salary & Wages', 'Dr', run.total_gross, 'Salary ' + run.month],
        [run.month + '-28', 'Journal', 'Employer PF & ESI contribution', 'Dr', Math.round(run.total_employer), 'Employer contribution ' + run.month],
        [run.month + '-28', 'Journal', 'PF payable', 'Cr', rows.reduce((s, r) => s + r.d.deductions.pf + r.d.employer.pf, 0), 'PF ' + run.month],
        [run.month + '-28', 'Journal', 'ESI payable', 'Cr', rows.reduce((s, r) => s + r.d.deductions.esi + r.d.employer.esi, 0), 'ESI ' + run.month],
        [run.month + '-28', 'Journal', 'Professional tax payable', 'Cr', rows.reduce((s, r) => s + r.d.deductions.professional_tax, 0), 'PT ' + run.month],
        [run.month + '-28', 'Journal', 'TDS on salary payable', 'Cr', rows.reduce((s, r) => s + r.d.deductions.tds, 0), 'TDS ' + run.month],
        [run.month + '-28', 'Journal', 'Staff loans recovered', 'Cr', rows.reduce((s, r) => s + r.d.deductions.loan_emi, 0), 'Recovery ' + run.month],
        [run.month + '-28', 'Journal', 'Salary payable (bank)', 'Cr', run.total_net, 'Net salary ' + run.month]]);
    } else return res.status(400).send('Unknown export');
    res.setHeader('Content-Disposition', `attachment; filename="${name}.csv"`); res.type('text/csv').send(body);
  });

  // ---------- full and final settlement ----------
  app.post('/api/hr/settlement', auth(['admin']), (req, res) => {
    const { user_id, last_day, reason } = req.body; const u = db.prepare('SELECT * FROM users WHERE id=?').get(user_id); if (!u) return res.status(404).json({ error: 'Staff not found' });
    const pol = getPolicy(); const ss = structureOf(u.id); const month = String(last_day).slice(0, 7);
    const pay = computePayslip(u, ss, month, pol);
    const year = Number(month.slice(0, 4)); ensureBalances(u.id, year); recomputeUsed(u.id, year);
    const ear = db.prepare("SELECT allotted-used AS remaining FROM leave_balance WHERE user_id=? AND year=? AND type='earned'").get(u.id, year);
    const perDay = (ss.gross || 0) / 30; const encash = R(Math.max(0, ear ? ear.remaining : 0) * perDay);
    const joined = ss.joined_on ? new Date(ss.joined_on) : new Date(); const yrs = (new Date(last_day) - joined) / (365.25 * 86400000);
    const gratuity = yrs >= pol.gratuity_years ? R((ss.basic || 0) * 15 / 26 * Math.floor(yrs)) : 0;
    const loans = db.prepare("SELECT COALESCE(SUM(balance),0) b FROM advances WHERE user_id=? AND status='active'").get(u.id).b;
    const net = R(pay.net + encash + gratuity - Math.max(0, loans - pay.deductions.loan_emi));
    const details = { month_salary: pay.net, leave_encashment: encash, gratuity, loan_outstanding_recovered: Math.max(0, loans - pay.deductions.loan_emi), years_of_service: Math.round(yrs * 10) / 10, notice: 'Settle within 2 working days of the last day.' };
    const r = db.prepare('INSERT INTO settlements(user_id,last_day,reason,details,net) VALUES(?,?,?,?,?)').run(u.id, last_day, reason || 'Resignation', J(details), net);
    audit(req.user.id, 'create', 'settlement', r.lastInsertRowid, u.name); res.json({ id: r.lastInsertRowid, name: u.name, net, net_in_words: inWords(net), ...details });
  });
  app.get('/api/hr/settlements', auth(['admin']), (req, res) => res.json(db.prepare('SELECT s.*, u.name FROM settlements s JOIN users u ON u.id=s.user_id ORDER BY s.id DESC').all().map((s) => ({ ...s, details: parse(s.details, {}) }))));
  app.post('/api/hr/settlements/:id/close', auth(['admin']), (req, res) => {
    const s = db.prepare('SELECT * FROM settlements WHERE id=?').get(req.params.id); if (!s) return res.status(404).json({ error: 'Not found' });
    db.prepare("UPDATE settlements SET status='paid' WHERE id=?").run(s.id); db.prepare('UPDATE users SET active=0 WHERE id=?').run(s.user_id); db.prepare("UPDATE advances SET status='closed', balance=0 WHERE user_id=?").run(s.user_id); res.json({ ok: true });
  });

  // ---------- documents / credential vault ----------
  app.get('/api/hr/documents', auth(['admin']), (req, res) => {
    const soon = new Date(Date.now() + 90 * 86400000).toISOString().slice(0, 10);
    res.json(db.prepare('SELECT d.*, u.name FROM hr_documents d JOIN users u ON u.id=d.user_id ORDER BY d.expiry').all().map((d) => ({ ...d, alert: d.expiry ? (d.expiry < today() ? 'expired' : d.expiry <= soon ? 'expiring' : null) : null })));
  });
  app.post('/api/hr/documents', auth(['admin']), (req, res) => { const b = req.body; const r = db.prepare('INSERT INTO hr_documents(user_id,title,kind,expiry,note) VALUES(?,?,?,?,?)').run(b.user_id, b.title, b.kind || 'document', b.expiry || null, b.note || ''); res.json({ id: r.lastInsertRowid }); });
  app.delete('/api/hr/documents/:id', auth(['admin']), (req, res) => { db.prepare('DELETE FROM hr_documents WHERE id=?').run(req.params.id); res.json({ ok: true }); });

  // ---------- me (self service) ----------
  app.get('/api/hr/me', auth(), (req, res) => {
    const month = today().slice(0, 7); const pol = getPolicy(); const u = db.prepare('SELECT * FROM users WHERE id=?').get(req.user.id); const ss = structureOf(u.id);
    const year = new Date().getFullYear(); ensureBalances(u.id, year); recomputeUsed(u.id, year);
    const slips = db.prepare("SELECT p.id,p.month,p.net,p.paid,p.paid_on FROM payslips p JOIN payroll_runs r ON r.id=p.run_id WHERE p.user_id=? AND r.status IN ('approved','paid') ORDER BY p.month DESC LIMIT 12").all(u.id);
    res.json({
      name: u.name, role: u.role, designation: ss.designation, department: ss.department, joined_on: ss.joined_on, gross: ss.gross,
      this_month: attendanceFor(u.id, month, pol), estimate: ['admin'].includes(u.role) || true ? (({ gross, net, total_deductions }) => ({ gross, net, total_deductions }))(computePayslip(u, ss, month, pol)) : null,
      leave: db.prepare('SELECT type,allotted,used FROM leave_balance WHERE user_id=? AND year=?').all(u.id, year).map((b) => ({ ...b, left: b.allotted - b.used })),
      loans: db.prepare("SELECT id,kind,amount,emi,balance,reason FROM advances WHERE user_id=? AND status='active'").all(u.id), payslips: slips,
      next_holidays: db.prepare('SELECT date,name FROM holidays WHERE date>=? ORDER BY date LIMIT 3').all(today())
    });
  });

  // ---------- manual attendance (admin can fix any day without an employee request) ----------
  app.get('/api/hr/attendance', auth(['admin']), (req, res) => {
    const month = req.query.month || today().slice(0, 7); const days = monthDays(month);
    const first = month + '-01', last = month + '-' + String(days).padStart(2, '0');
    const staff = activeStaff();
    const rows = db.prepare(`SELECT a.*, u.name, u.role FROM attendance a JOIN users u ON u.id=a.user_id WHERE a.date BETWEEN ? AND ? ORDER BY a.date, u.name`).all(first, last);
    const byUser = {}; staff.forEach((u) => { byUser[u.id] = { user_id: u.id, name: u.name, role: u.role, days: {} }; });
    rows.forEach((a) => { if (byUser[a.user_id]) byUser[a.user_id].days[a.date] = { id: a.id, check_in: a.check_in, check_out: a.check_out, source: a.source, late_min: a.late_min || 0, overtime_min: a.overtime_min || 0, geo_ok: a.geo_ok }; });
    const hol = db.prepare('SELECT date,name FROM holidays WHERE date BETWEEN ? AND ?').all(first, last);
    res.json({ month, days, holidays: hol, staff: Object.values(byUser) });
  });
  app.post('/api/hr/attendance', auth(['admin']), (req, res) => {
    const { user_id, date, check_in, check_out, clear } = req.body || {};
    if (!user_id || !date) return res.status(400).json({ error: 'user_id and date are required' });
    const ex = db.prepare('SELECT * FROM attendance WHERE user_id=? AND date=?').get(user_id, date);
    if (clear) { if (ex) db.prepare('DELETE FROM attendance WHERE id=?').run(ex.id); audit(req.user.id, 'delete', 'attendance', user_id, date + ' marked absent manually'); return res.json({ ok: true, cleared: true }); }
    const pol = getPolicy();
    const late = check_in ? Math.max(0, mins(check_in) - mins(pol.shift_start)) : 0;
    let ot = 0; if (check_in && check_out) { const worked = mins(check_out) - mins(check_in); ot = Math.max(0, worked - pol.ot_after_minutes); }
    if (ex) db.prepare("UPDATE attendance SET check_in=?, check_out=?, source='manual', late_min=?, overtime_min=? WHERE id=?").run(check_in || null, check_out || null, late, ot, ex.id);
    else db.prepare("INSERT INTO attendance(user_id,date,check_in,check_out,source,late_min,overtime_min) VALUES(?,?,?,?,'manual',?,?)").run(user_id, date, check_in || null, check_out || null, late, ot);
    audit(req.user.id, 'update', 'attendance', user_id, `${date} ${check_in || '-'}..${check_out || '-'} by admin`);
    res.json({ ok: true, late_min: late, overtime_min: ot });
  });

  // ---------- manual gross override for one person, one month ----------
  app.post('/api/hr/payroll/:id/override', auth(['admin']), (req, res) => {
    const run = db.prepare('SELECT * FROM payroll_runs WHERE id=?').get(req.params.id); if (!run) return res.status(404).json({ error: 'Run not found' });
    if (run.status !== 'draft') return res.status(409).json({ error: 'Override only a draft payroll.' });
    const { user_id, gross, reason } = req.body || {};
    if (!user_id) return res.status(400).json({ error: 'user_id is required' });
    db.prepare("DELETE FROM pay_adjustments WHERE user_id=? AND month=? AND kind='gross_override'").run(user_id, run.month);
    if (Number(gross) > 0) db.prepare("INSERT INTO pay_adjustments(user_id,month,kind,label,amount,created_by) VALUES(?,?,'gross_override',?,?,?)").run(user_id, run.month, reason || 'Gross fixed by admin', R(gross), req.user.id);
    // rebuild the draft so the payslips reflect it
    const rows = buildRun(run.month); const t = totals(rows);
    db.prepare('DELETE FROM payslips WHERE run_id=?').run(run.id); const ins = db.prepare('INSERT INTO payslips(run_id,user_id,month,gross,net,details) VALUES(?,?,?,?,?,?)');
    rows.forEach((r) => ins.run(run.id, r.user_id, run.month, r.gross, r.net, J(r)));
    db.prepare('UPDATE payroll_runs SET total_gross=?, total_net=?, total_employer=?, staff_count=? WHERE id=?').run(t.gross, t.net, t.employer, rows.length, run.id);
    audit(req.user.id, 'update', 'payroll_override', user_id, `${run.month} gross ${gross}`); res.json({ ok: true, totals: t });
  });

  // ---------- automation: the monthly salary engine ----------
  const lastMonthOf = (d) => { const x = new Date(d + 'T00:00:00Z'); x.setUTCDate(1); x.setUTCMonth(x.getUTCMonth() - 1); return x.toISOString().slice(0, 7); };
  function accrueLeave() {
    const pol = getPolicy(); if (!pol.auto_leave_accrual) return 0;
    const month = today().slice(0, 7), year = Number(today().slice(0, 4));
    const key = 'hr_accrual_' + month; if (db.prepare('SELECT 1 FROM settings WHERE key=?').get(key)) return 0;
    let n = 0;
    activeStaff().forEach((u) => {
      db.prepare('INSERT OR IGNORE INTO leave_balance(user_id,year,type,allotted,used) VALUES(?,?,?,?,0)').run(u.id, year, 'earned', pol.leave_types.earned || 15);
      db.prepare("UPDATE leave_balance SET allotted=allotted+? WHERE user_id=? AND year=? AND type='earned'").run(pol.leave_accrual_per_month, u.id, year); n++;
    });
    db.prepare("INSERT OR REPLACE INTO settings(key,value) VALUES(?,?)").run(key, J({ at: nowStamp(), staff: n }));
    return n;
  }
  const nowStamp = () => new Date().toISOString();
  function runAuto(opts = {}) {
    const pol = getPolicy();
    if (!pol.auto_enabled && !opts.force) return { skipped: 'automatic payroll is off' };
    const month = opts.month || lastMonthOf(today());
    const day = Number(today().slice(8, 10));
    if (!opts.force && day < Number(pol.auto_run_day || 1)) return { skipped: `runs on day ${pol.auto_run_day}` };
    const run = db.prepare('SELECT * FROM payroll_runs WHERE month=?').get(month);
    // Never rebuild an existing draft: the tick runs every 30 minutes and would wipe manual
    // attendance fixes and gross overrides an admin made in between.
    if (run) return { skipped: `already ${run.status}`, month, run_id: run.id };
    const rows = buildRun(month); const t = totals(rows);
    if (!rows.some((r) => r.gross > 0)) return { skipped: 'no salary configured', month };
    const runId = db.prepare('INSERT INTO payroll_runs(month,total_gross,total_net,total_employer,staff_count,created_by) VALUES(?,?,?,?,?,NULL)').run(month, t.gross, t.net, t.employer, rows.length).lastInsertRowid;
    const ins = db.prepare('INSERT INTO payslips(run_id,user_id,month,gross,net,details) VALUES(?,?,?,?,?,?)'); rows.forEach((r) => ins.run(runId, r.user_id, month, r.gross, r.net, J(r)));
    audit(null, 'auto_create', 'payroll_run', runId, `automatic payroll for ${month}`);
    let approved = false;
    if (pol.auto_approve) {
      db.prepare("UPDATE payroll_runs SET status='approved', approved_at=? WHERE id=?").run(nowStamp(), runId);
      db.prepare('SELECT * FROM payslips WHERE run_id=?').all(runId).forEach((p) => { const d = parse(p.details, {}); (d.deductions.loan_items || []).forEach((x) => { db.prepare('UPDATE advances SET balance=MAX(0,balance-?) WHERE id=?').run(x.amount, x.id); db.prepare("UPDATE advances SET status='closed' WHERE id=? AND balance<=0").run(x.id); }); });
      audit(null, 'auto_approve', 'payroll_run', runId, month); approved = true;
    }
    const admins = db.prepare("SELECT phone FROM users WHERE role='admin' AND phone IS NOT NULL").all();
    if (pol.auto_notify) admins.forEach((a) => notify(a.phone, `Yash Clinic: payroll for ${month} is ready (${rows.length} staff, net Rs ${t.net}).${approved ? ' Approved automatically.' : ' Review and approve in Payroll.'}`, null, 'sms'));
    return { created: true, month, run_id: runId, totals: t, approved };
  }
  function automationState() {
    const pol = getPolicy(); const month = lastMonthOf(today());
    const run = db.prepare('SELECT * FROM payroll_runs WHERE month=?').get(month);
    const day = Number(today().slice(8, 10));
    const next = new Date(today() + 'T00:00:00Z'); next.setUTCMonth(next.getUTCMonth() + 1); next.setUTCDate(Number(pol.auto_run_day || 1));
    return {
      policy: { auto_enabled: pol.auto_enabled, auto_run_day: pol.auto_run_day, auto_approve: pol.auto_approve, auto_notify: pol.auto_notify, auto_leave_accrual: pol.auto_leave_accrual, leave_accrual_per_month: pol.leave_accrual_per_month },
      due_month: month, due_run: run ? { id: run.id, status: run.status, total_net: run.total_net } : null,
      due_now: pol.auto_enabled && day >= Number(pol.auto_run_day || 1) && (!run || run.status === 'draft'),
      next_run_on: next.toISOString().slice(0, 10),
      biometric: db.prepare("SELECT COUNT(*) c, MAX(date) last FROM attendance WHERE source='biometric'").get(),
      attendance_sources: db.prepare("SELECT source, COUNT(*) c FROM attendance WHERE date>=? GROUP BY source").all(today().slice(0, 8) + '01')
    };
  }
  app.get('/api/hr/automation', auth(['admin']), (req, res) => res.json(automationState()));
  app.post('/api/hr/automation', auth(['admin']), (req, res) => {
    const b = req.body || {};
    if (b.run_now) { const r = runAuto({ force: true, month: b.month }); audit(req.user.id, 'run', 'payroll_auto', 0, J(r)); return res.json({ result: r, state: automationState() }); }
    const pol = { ...getPolicy() }; ['auto_enabled', 'auto_run_day', 'auto_approve', 'auto_notify', 'auto_leave_accrual', 'leave_accrual_per_month'].forEach((k) => { if (b[k] !== undefined) pol[k] = b[k]; });
    setPolicy(pol); audit(req.user.id, 'update', 'hr_policy', 0, 'Automation settings changed'); res.json(automationState());
  });
  // the clock: every 30 minutes, and once shortly after boot
  // staff life journey + the automatic warning engine
  let life = { syncWarnings: () => ({}) };
  try { life = require('./hrlife')({ app, db, auth, audit, notify, today, J }) || life; } catch (e) { console.error('[hr] life module failed', e.message); }
  const tick = () => { try { accrueLeave(); runAuto(); life.syncWarnings(); } catch (e) { console.error('[hr] auto tick failed', e.message); } };
  setTimeout(tick, 8000).unref();
  setInterval(tick, 30 * 60 * 1000).unref();

  // ---------- dashboard ----------
  app.get('/api/hr/dashboard', auth(['admin']), (req, res) => {
    const month = req.query.month || today().slice(0, 7); const pol = getPolicy(); const rows = buildRun(month); const t = totals(rows);
    const staff = activeStaff(); const soon = new Date(Date.now() + 90 * 86400000).toISOString().slice(0, 10);
    const presentToday = db.prepare('SELECT COUNT(*) c FROM attendance WHERE date=?').get(today()).c;
    const onLeave = db.prepare("SELECT COUNT(*) c FROM leaves WHERE status='approved' AND ? BETWEEN from_date AND to_date").get(today()).c;
    const byRole = {}; rows.forEach((r) => { byRole[r.role] = (byRole[r.role] || 0) + r.gross; });
    const history = db.prepare('SELECT month,total_gross,total_net,staff_count,status FROM payroll_runs ORDER BY month DESC LIMIT 6').all().reverse();
    // employee-side only, so the slices add up to what is actually deducted from salaries
    const dedSplit = [
      { key: 'pf', label: 'PF', value: rows.reduce((s, r) => s + r.deductions.pf, 0) },
      { key: 'esi', label: 'ESI', value: rows.reduce((s, r) => s + r.deductions.esi, 0) },
      { key: 'pt', label: 'Professional tax', value: rows.reduce((s, r) => s + r.deductions.professional_tax, 0) },
      { key: 'tds', label: 'TDS', value: rows.reduce((s, r) => s + r.deductions.tds, 0) },
      { key: 'loans', label: 'Loans & advances', value: rows.reduce((s, r) => s + r.deductions.loan_emi, 0) },
      { key: 'other', label: 'Other deductions', value: rows.reduce((s, r) => s + r.deductions.other.reduce((a, x) => a + x.amount, 0), 0) }
    ];
    const earnSplit = [
      { key: 'basic', label: 'Basic', value: rows.reduce((s, r) => s + r.earnings.basic, 0) },
      { key: 'hra', label: 'HRA', value: rows.reduce((s, r) => s + r.earnings.hra, 0) },
      { key: 'allow', label: 'Allowances', value: rows.reduce((s, r) => s + r.earnings.conveyance + r.earnings.medical + r.earnings.special + r.earnings.other, 0) },
      { key: 'ot', label: 'Overtime', value: t.ot }, { key: 'share', label: 'Doctor share', value: t.share }
    ];
    const attendanceMix = rows.reduce((acc, r) => { const a = r.attendance; acc.present += a.present; acc.paid_leave += a.paid_leave; acc.absent += a.absent; acc.weekoff += a.weekoff + a.holiday; return acc; }, { present: 0, paid_leave: 0, absent: 0, weekoff: 0 });
    res.json({
      month, headcount: staff.length, present_today: presentToday, on_leave_today: onLeave, totals: t, by_role: byRole, history,
      charts: { earnings: earnSplit, deductions: dedSplit, attendance: attendanceMix, roles: Object.entries(byRole).map(([k, v]) => ({ label: k, value: v })) },
      automation: automationState(),
      pending: { leaves: db.prepare("SELECT COUNT(*) c FROM leaves WHERE status='pending'").get().c, regularizations: db.prepare("SELECT COUNT(*) c FROM regularizations WHERE status='pending'").get().c },
      licence_alerts: db.prepare('SELECT d.title, d.expiry, u.name FROM hr_documents d JOIN users u ON u.id=d.user_id WHERE d.expiry IS NOT NULL AND d.expiry<=? ORDER BY d.expiry').all(soon),
      loans_outstanding: db.prepare("SELECT COALESCE(SUM(balance),0) b FROM advances WHERE status='active'").get().b,
      compliance: [
        { key: 'pf', label: 'PF challan', due: `${nextMonth(month)}-15`, amount: t.pf }, { key: 'esi', label: 'ESI challan', due: `${nextMonth(month)}-15`, amount: t.esi },
        { key: 'pt', label: 'Professional tax', due: `${nextMonth(month)}-10`, amount: t.pt }, { key: 'tds', label: 'TDS deposit', due: `${nextMonth(month)}-07`, amount: t.tds }
      ], policy: pol
    });
  });
  function nextMonth(m) { const [y, mo] = m.split('-').map(Number); const d = new Date(Date.UTC(y, mo, 1)); return d.toISOString().slice(0, 7); }

  // keep the old endpoint alive for the original screens, but feed it from the new engine
  app.get('/api/payroll', auth(['admin']), (req, res) => {
    const month = req.query.month || today().slice(0, 7); const rows = buildRun(month);
    res.json({ month, total: rows.reduce((s, r) => s + r.net, 0), rows: rows.map((r) => ({ user_id: r.user_id, name: r.name, role: r.role, base: r.earnings.basic + r.earnings.hra + r.earnings.conveyance + r.earnings.medical + r.earnings.special, present_days: r.attendance.present, absent_days: r.attendance.absent, deductions: r.total_deductions, incentive: r.earnings.revenue_share, overtime: r.earnings.overtime, net: r.net })) });
  });
};
