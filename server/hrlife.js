'use strict';
/**
 * Staff life journey: from joining to exit, for every role from housekeeping to consultant.
 *
 * The payroll engine answers "how much"; this module answers "who is this person, how has
 * their time here gone, and is anything wrong right now". It keeps a dated timeline per
 * person (joining, probation, confirmation, promotion, revision, training, appraisal,
 * warning, appreciation, transfer, exit), performance reviews, training records and a
 * warnings register that the engine fills in on its own from biometric attendance, leave,
 * licences and payroll data. Every warning is deduplicated per month so the inbox stays
 * readable and an admin can acknowledge it once.
 */

const MONTHLY_KINDS = new Set(['late', 'low_attendance', 'absent_streak', 'overtime', 'leave_over', 'missing_kyc', 'appraisal_due', 'pattern', 'not_punched']);

module.exports = function mountHrLife({ app, db, auth, audit, notify, today, J }) {
  db.exec(`
CREATE TABLE IF NOT EXISTS hr_life_events (
  id INTEGER PRIMARY KEY AUTOINCREMENT, user_id INTEGER, kind TEXT, title TEXT, detail TEXT, on_date TEXT,
  by_user INTEGER, created_at TEXT DEFAULT CURRENT_TIMESTAMP
);
CREATE TABLE IF NOT EXISTS hr_appraisals (
  id INTEGER PRIMARY KEY AUTOINCREMENT, user_id INTEGER, period TEXT, score REAL, rating TEXT, strengths TEXT, gaps TEXT,
  goals TEXT, reviewer TEXT, on_date TEXT, created_at TEXT DEFAULT CURRENT_TIMESTAMP
);
CREATE TABLE IF NOT EXISTS hr_trainings (
  id INTEGER PRIMARY KEY AUTOINCREMENT, user_id INTEGER, title TEXT, provider TEXT, hours REAL, completed_on TEXT,
  valid_till TEXT, certificate TEXT, created_at TEXT DEFAULT CURRENT_TIMESTAMP
);
CREATE TABLE IF NOT EXISTS hr_warnings (
  id INTEGER PRIMARY KEY AUTOINCREMENT, user_id INTEGER, kind TEXT, severity TEXT DEFAULT 'warning', title TEXT, detail TEXT,
  auto INTEGER DEFAULT 0, status TEXT DEFAULT 'open', raised_on TEXT, ack_on TEXT, ack_by INTEGER, by_user INTEGER,
  dedupe TEXT UNIQUE, created_at TEXT DEFAULT CURRENT_TIMESTAMP
);
`);
  const month = () => today().slice(0, 7);
  const getPolicy = () => { const r = db.prepare("SELECT value FROM settings WHERE key='hr_policy'").get(); let p = {}; try { p = r ? JSON.parse(r.value) : {}; } catch { p = {}; } return { late_per_deduction_days: 3, shift_start: '10:00', ot_after_minutes: 540, ...p }; };
  const staff = () => db.prepare("SELECT * FROM users WHERE role!='patient' ORDER BY CASE role WHEN 'admin' THEN 1 WHEN 'doctor' THEN 2 ELSE 3 END, name").all();
  const struct = (id) => db.prepare('SELECT * FROM salary_structure WHERE user_id=?').get(id) || {};
  const holidaySet = () => new Set(db.prepare('SELECT date FROM holidays').all().map((h) => h.date));
  const leaveOn = (uid, date) => db.prepare("SELECT * FROM leaves WHERE user_id=? AND status='approved' AND ? BETWEEN from_date AND to_date").get(uid, date);
  const isWeekOff = (date) => new Date(date + 'T00:00:00').getDay() === 0; // Sundays closed
  const yearsBetween = (a, b) => (b - a) / (365.25 * 86400000);

  // ---------------- alerts: the engine's opinion of every person, right now ----------------
  function alertsFor(u, pol, hol, m) {
    const out = [];
    const now = today();
    const push = (kind, severity, title, detail) => out.push({ user_id: u.id, name: u.name, role: u.role, kind, severity, title, detail, dedupe: `${u.id}|${kind}|${MONTHLY_KINDS.has(kind) ? m : now}` });
    const att = db.prepare('SELECT * FROM attendance WHERE user_id=? AND substr(date,1,7)=? ORDER BY date').all(u.id, m);
    const byDate = new Map(att.map((a) => [a.date, a]));
    const leaves = db.prepare("SELECT * FROM leaves WHERE user_id=? AND status='approved' AND (substr(from_date,1,7)=? OR substr(to_date,1,7)=?)").all(u.id, m, m);

    const lv = leaveOn(u.id, now);
    if (lv) push('on_leave', 'info', 'On leave today', `${lv.type || 'leave'} leave until ${lv.to_date}${lv.reason ? ' — ' + lv.reason : ''}`);

    // consecutive missing working days (week offs, holidays and approved leave are not absences)
    let streak = 0; const d = new Date(now + 'T00:00:00');
    for (let i = 0; i < 10; i++) {
      const key = d.toISOString().slice(0, 10);
      if (isWeekOff(key) || hol.has(key) || leaveOn(u.id, key)) { if (i > 0) break; d.setDate(d.getDate() - 1); continue; }
      const row = byDate.get(key);
      if (!row) { if (key === now) { d.setDate(d.getDate() - 1); continue; } streak++; d.setDate(d.getDate() - 1); }
      else break;
    }
    if (streak >= 2) push('absent_streak', 'critical', `Absent ${streak} days in a row`, `No punch on the biometric for ${streak} working days. Call before it becomes a habit.`);

    const lateMarks = att.filter((a) => (a.late_min || 0) > (pol.late_grace_min || 15)).length;
    if (lateMarks >= (pol.late_per_deduction_days || 3)) push('late', 'warning', `${lateMarks} late marks this month`, `Salary policy cuts one day for every ${pol.late_per_deduction_days || 3} late marks.`);

    const present = att.length;
    const elapsed = workingDaysElapsed(m, hol);
    if (elapsed >= 5 && present / elapsed < 0.8) push('low_attendance', 'warning', `Attendance ${Math.round((present / elapsed) * 100)}%`, `Present ${present} of ${elapsed} working days so far this month.`);

    if (!byDate.has(now) && !lv && !isWeekOff(now) && !hol.has(now) && new Date().getHours() >= 12) push('not_punched', 'info', 'No punch today', 'Biometric has no check-in for today.');

    const ot = att.reduce((s, a) => s + (a.overtime_min || 0), 0) / 60;
    if (ot > 20) push('overtime', 'info', `${Math.round(ot)} hours overtime`, 'Heavy overtime. Check workload before it becomes fatigue and errors.');

    if (u.license_expiry) {
      const days = Math.round((new Date(u.license_expiry) - new Date(now)) / 86400000);
      if (days < 0) push('licence', 'critical', 'Licence expired', `${u.reg_no || 'Registration'} expired on ${u.license_expiry}. Cannot practise until renewed.`);
      else if (days <= 45) push('licence', 'warning', `Licence expires in ${days} days`, `Renew ${u.reg_no || 'registration'} before ${u.license_expiry}.`);
    }

    const ss = struct(u.id);
    if (!ss.bank_account || !ss.pan) push('missing_kyc', 'warning', 'Payroll details incomplete', `Missing ${!ss.bank_account ? 'bank account' : ''}${!ss.bank_account && !ss.pan ? ' and ' : ''}${!ss.pan ? 'PAN' : ''}. Salary cannot be transferred cleanly.`);

    const bal = db.prepare('SELECT SUM(allotted) a, SUM(used) u FROM leave_balance WHERE user_id=? AND year=?').get(u.id, Number(now.slice(0, 4))) || {};
    if ((bal.u || 0) > (bal.a || 0)) push('leave_over', 'info', 'Leave balance negative', `Used ${bal.u} of ${bal.a} days this year. Extra leave is unpaid.`);

    if (ss.employment === 'probation' && ss.joined_on) {
      const due = new Date(new Date(ss.joined_on).getTime() + 90 * 86400000);
      const left = Math.round((due - new Date(now)) / 86400000);
      const done = db.prepare("SELECT 1 FROM hr_life_events WHERE user_id=? AND kind IN ('confirmed','probation_extended')").get(u.id);
      if (!done && left <= 30) push('probation_due', 'info', left >= 0 ? `Probation ends in ${left} days` : 'Probation overdue', 'Decide confirmation or extension.');
    }

    const lastAppraisal = db.prepare('SELECT on_date FROM hr_appraisals WHERE user_id=? ORDER BY on_date DESC LIMIT 1').get(u.id);
    if (!lastAppraisal || (new Date(now) - new Date(lastAppraisal.on_date)) / 86400000 > 365) push('appraisal_due', 'info', 'Appraisal due', lastAppraisal ? `Last review ${lastAppraisal.on_date}.` : 'No appraisal on record yet.');

    const open = db.prepare("SELECT COUNT(*) c FROM hr_warnings WHERE user_id=? AND status='open' AND severity!='info'").get(u.id).c;
    if (open >= 3) push('pattern', 'warning', `${open} open warnings`, 'A pattern, not a bad day. Have a documented conversation.');
    return out;
  }

  function workingDaysElapsed(m, hol) {
    const now = today();
    const start = new Date(m + '-01T00:00:00');
    const end = m === now.slice(0, 7) ? new Date(now + 'T00:00:00') : new Date(new Date(start.getFullYear(), start.getMonth() + 1, 0));
    let n = 0;
    for (const d = new Date(start); d <= end; d.setDate(d.getDate() + 1)) {
      const k = d.toISOString().slice(0, 10);
      if (!isWeekOff(k) && !hol.has(k)) n++;
    }
    return Math.max(1, n);
  }

  function computeAll() {
    const pol = getPolicy(); const hol = holidaySet(); const m = month();
    // If the biometric has not pushed anything for three days the clinic is not syncing,
    // not the whole team absent. Stay quiet instead of raising 9 false alarms.
    const since = new Date(Date.now() - 3 * 86400000).toISOString().slice(0, 10);
    const syncing = db.prepare('SELECT COUNT(*) c FROM attendance WHERE date>=?').get(since).c > 0;
    const attendanceKinds = new Set(['absent_streak', 'low_attendance', 'not_punched', 'late', 'overtime']);
    const list = staff().flatMap((u) => alertsFor(u, pol, hol, m));
    return syncing ? list : list.filter((a) => !attendanceKinds.has(a.kind));
  }

  /** Persist alerts so they can be acknowledged and counted. Safe to call repeatedly. */
  function syncWarnings() {
    const list = computeAll();
    const ins = db.prepare("INSERT OR IGNORE INTO hr_warnings(user_id,kind,severity,title,detail,auto,status,raised_on,dedupe) VALUES(?,?,?,?,?,1,'open',?,?)");
    let created = 0;
    list.forEach((a) => { created += ins.run(a.user_id, a.kind, a.severity, a.title, a.detail, today(), a.dedupe).changes; });
    // an alert that no longer applies should not stay open
    const live = new Set(list.map((a) => a.dedupe));
    db.prepare("SELECT id,dedupe FROM hr_warnings WHERE auto=1 AND status='open'").all().forEach((w) => {
      if (!live.has(w.dedupe) && !w.dedupe.includes('|on_leave|') && !w.dedupe.includes('|licence|') && !w.dedupe.includes('|probation_due|')) db.prepare("UPDATE hr_warnings SET status='cleared' WHERE id=?").run(w.id);
    });
    return { checked: list.length, created };
  }

  // ---------------- people ----------------
  app.get('/api/hr/people', auth(['admin']), (req, res) => {
    const m = req.query.month || month(); const hol = holidaySet(); const pol = getPolicy();
    const elapsed = workingDaysElapsed(m, hol);
    const out = staff().map((u) => {
      const ss = struct(u.id);
      const att = db.prepare('SELECT * FROM attendance WHERE user_id=? AND substr(date,1,7)=?').all(u.id, m);
      const late = att.filter((a) => (a.late_min || 0) > (pol.late_grace_min || 15)).length;
      const ot = att.reduce((s, a) => s + (a.overtime_min || 0), 0);
      const warns = db.prepare("SELECT severity, COUNT(*) c FROM hr_warnings WHERE user_id=? AND status='open' GROUP BY severity").all(u.id);
      const sev = Object.fromEntries(warns.map((w) => [w.severity, w.c]));
      const lastAp = db.prepare('SELECT score,rating,on_date FROM hr_appraisals WHERE user_id=? ORDER BY on_date DESC LIMIT 1').get(u.id);
      const joined = ss.joined_on;
      return {
        id: u.id, name: u.name, role: u.role, phone: u.phone, designation: ss.designation, department: ss.department,
        employment: ss.employment || 'permanent', joined_on: joined, tenure_years: joined ? +yearsBetween(new Date(joined), new Date()).toFixed(1) : null,
        gross: ss.gross || u.salary || 0, active: u.active, on_leave_today: !!leaveOn(u.id, today()),
        attendance: { present: att.length, working_days: elapsed, pct: Math.round((att.length / elapsed) * 100), late_marks: late, overtime_min: ot },
        warnings: { critical: sev.critical || 0, warning: sev.warning || 0, info: sev.info || 0, total: (sev.critical || 0) + (sev.warning || 0) + (sev.info || 0) },
        last_appraisal: lastAp || null,
      };
    });
    res.json({ month: m, people: out, warnings: db.prepare("SELECT severity, COUNT(*) c FROM hr_warnings WHERE status='open' GROUP BY severity").all() });
  });

  app.get('/api/hr/people/:uid', auth(['admin']), (req, res) => {
    const u = db.prepare("SELECT * FROM users WHERE id=?").get(Number(req.params.uid));
    if (!u) return res.status(404).json({ error: 'Staff not found' });
    const ss = struct(u.id); const m = req.query.month || month(); const hol = holidaySet();
    const months = [];
    for (let i = 5; i >= 0; i--) { const d = new Date(); d.setDate(1); d.setMonth(d.getMonth() - i); months.push(d.toISOString().slice(0, 7)); }
    const trend = months.map((mm) => {
      const att = db.prepare('SELECT * FROM attendance WHERE user_id=? AND substr(date,1,7)=?').all(u.id, mm);
      const ps = db.prepare('SELECT net, gross, paid FROM payslips WHERE user_id=? AND month=?').get(u.id, mm);
      return { month: mm, present: att.length, late: att.filter((a) => (a.late_min || 0) > 15).length, overtime_h: Math.round(att.reduce((s, a) => s + (a.overtime_min || 0), 0) / 60), net: ps ? ps.net : 0, paid: ps ? !!ps.paid : false };
    });
    const att = db.prepare('SELECT * FROM attendance WHERE user_id=? AND substr(date,1,7)=? ORDER BY date').all(u.id, m);
    const elapsed = workingDaysElapsed(m, hol);
    const leaves = db.prepare('SELECT * FROM leaves WHERE user_id=? ORDER BY from_date DESC LIMIT 20').all(u.id);
    const lb = db.prepare('SELECT type, allotted, used FROM leave_balance WHERE user_id=? AND year=?').all(u.id, Number(today().slice(0, 4)));
    const events = db.prepare('SELECT * FROM hr_life_events WHERE user_id=? ORDER BY on_date DESC, id DESC').all(u.id);
    const appraisals = db.prepare('SELECT * FROM hr_appraisals WHERE user_id=? ORDER BY on_date DESC').all(u.id);
    const trainings = db.prepare('SELECT * FROM hr_trainings WHERE user_id=? ORDER BY completed_on DESC').all(u.id);
    const warnings = db.prepare('SELECT * FROM hr_warnings WHERE user_id=? ORDER BY (status=\'open\') DESC, raised_on DESC LIMIT 40').all(u.id);
    const documents = db.prepare('SELECT * FROM hr_documents WHERE user_id=? ORDER BY (expiry IS NULL), expiry').all(u.id);
    const payslips = db.prepare('SELECT month, gross, net, paid, paid_on FROM payslips WHERE user_id=? ORDER BY month DESC LIMIT 12').all(u.id);
    const advances = db.prepare("SELECT kind, amount, balance, emi, reason, status FROM advances WHERE user_id=? ORDER BY id DESC").all(u.id);
    const timeline = [
      ...events.map((e) => ({ date: e.on_date, kind: e.kind, title: e.title, detail: e.detail, source: 'life' })),
      ...warnings.map((w) => ({ date: w.raised_on, kind: 'warning_' + w.kind, title: w.title, detail: w.detail, source: 'warning', severity: w.severity })),
      ...appraisals.map((a) => ({ date: a.on_date, kind: 'appraisal', title: `Appraisal ${a.period || ''} — ${a.rating || ''} ${a.score != null ? '(' + a.score + '/5)' : ''}`, detail: a.strengths, source: 'appraisal' })),
      ...trainings.map((t) => ({ date: t.completed_on, kind: 'training', title: t.title, detail: `${t.provider || ''} ${t.hours ? '• ' + t.hours + 'h' : ''}`, source: 'training' })),
      ...payslips.map((p) => ({ date: p.month + '-01', kind: 'payroll', title: `Salary ${p.month} — ₹${Math.round(p.net || 0)}`, detail: p.paid ? 'Paid' : 'Pending', source: 'payroll' })),
      ...leaves.map((l) => ({ date: l.from_date, kind: 'leave', title: `${l.type || 'leave'} leave ${l.from_date} to ${l.to_date}`, detail: `${l.status}${l.reason ? ' — ' + l.reason : ''}`, source: 'leave' })),
    ].filter((x) => x.date).sort((a, b) => (a.date < b.date ? 1 : -1));

    res.json({
      profile: { ...u, structure: ss, tenure_years: ss.joined_on ? +yearsBetween(new Date(ss.joined_on), new Date()).toFixed(1) : null },
      month: m, kpis: { present: att.length, working_days: elapsed, pct: Math.round((att.length / elapsed) * 100), late_marks: att.filter((a) => (a.late_min || 0) > 15).length, overtime_h: Math.round(att.reduce((s, a) => s + (a.overtime_min || 0), 0) / 60), open_warnings: warnings.filter((w) => w.status === 'open').length, leave_used: lb.reduce((s, x) => s + (x.used || 0), 0), leave_allotted: lb.reduce((s, x) => s + (x.allotted || 0), 0) },
      trend, leaves, leave_balance: lb, events, appraisals, trainings, warnings, documents, payslips, advances, timeline,
      charts: {
        attendance: trend.map((t) => ({ label: t.month.slice(5), value: t.present })),
        pay: trend.map((t) => ({ label: t.month.slice(5), value: t.net })),
        leave: lb.map((x) => ({ label: x.type, value: x.used })),
        punctuality: [{ label: 'On time', value: Math.max(0, att.length - att.filter((a) => (a.late_min || 0) > 15).length) }, { label: 'Late', value: att.filter((a) => (a.late_min || 0) > 15).length }],
      },
    });
  });

  app.post('/api/hr/people/:uid/event', auth(['admin']), (req, res) => {
    const uid = Number(req.params.uid); const u = db.prepare('SELECT * FROM users WHERE id=?').get(uid);
    if (!u) return res.status(404).json({ error: 'Staff not found' });
    const { kind = 'note', title, detail, on_date = today(), gross } = req.body || {};
    if (!title) return res.status(400).json({ error: 'Title required' });
    db.prepare('INSERT INTO hr_life_events(user_id,kind,title,detail,on_date,by_user) VALUES(?,?,?,?,?,?)').run(uid, kind, title, detail || null, on_date, req.user.id);
    // some events change the employment record itself
    if (kind === 'confirmed') db.prepare("UPDATE salary_structure SET employment='permanent' WHERE user_id=?").run(uid);
    if (kind === 'probation_extended') db.prepare("UPDATE salary_structure SET employment='probation' WHERE user_id=?").run(uid);
    if (kind === 'promoted' && detail) db.prepare('UPDATE salary_structure SET designation=? WHERE user_id=?').run(String(detail).slice(0, 80), uid);
    if (kind === 'salary_revised' && Number(gross) > 0) db.prepare('UPDATE salary_structure SET gross=?, updated_at=? WHERE user_id=?').run(Number(gross), new Date().toISOString(), uid);
    if (kind === 'exit') {
      db.prepare('UPDATE users SET active=0 WHERE id=?').run(uid);
      const last = db.prepare("SELECT * FROM settlements WHERE user_id=? AND status='draft'").get(uid);
      if (!last) db.prepare('INSERT INTO settlements(user_id,last_day,reason,status) VALUES(?,?,?,?)').run(uid, on_date, detail || 'Exit', 'draft');
    }
    audit(req.user.id, 'hr_life_event', 'user', uid, `${kind}: ${title}`);
    res.json({ ok: true });
  });

  app.get('/api/hr/appraisals', auth(['admin']), (req, res) => res.json(db.prepare('SELECT a.*, u.name, u.role FROM hr_appraisals a JOIN users u ON u.id=a.user_id ORDER BY a.on_date DESC').all()));
  app.post('/api/hr/appraisals', auth(['admin']), (req, res) => {
    const { user_id, period, score, rating, strengths, gaps, goals, reviewer, on_date = today() } = req.body || {};
    if (!user_id) return res.status(400).json({ error: 'Staff required' });
    const r = db.prepare('INSERT INTO hr_appraisals(user_id,period,score,rating,strengths,gaps,goals,reviewer,on_date) VALUES(?,?,?,?,?,?,?,?,?)').run(Number(user_id), period || String(new Date().getFullYear()), score == null ? null : Number(score), rating || null, strengths || null, gaps || null, goals || null, reviewer || null, on_date);
    db.prepare('INSERT INTO hr_life_events(user_id,kind,title,detail,on_date,by_user) VALUES(?,?,?,?,?,?)').run(Number(user_id), 'appraisal', `Appraisal ${period || ''}`.trim(), `${rating || ''}${score != null ? ' • ' + score + '/5' : ''}${goals ? ' • goals: ' + goals : ''}`, on_date, req.user.id);
    audit(req.user.id, 'hr_appraisal', 'user', Number(user_id), `${period} ${score}`);
    res.json({ id: r.lastInsertRowid });
  });

  app.get('/api/hr/trainings', auth(['admin']), (req, res) => res.json(db.prepare('SELECT t.*, u.name FROM hr_trainings t JOIN users u ON u.id=t.user_id ORDER BY t.completed_on DESC').all()));
  app.post('/api/hr/trainings', auth(['admin']), (req, res) => {
    const { user_id, title, provider, hours, completed_on = today(), valid_till, certificate } = req.body || {};
    if (!user_id || !title) return res.status(400).json({ error: 'Staff and title required' });
    const r = db.prepare('INSERT INTO hr_trainings(user_id,title,provider,hours,completed_on,valid_till,certificate) VALUES(?,?,?,?,?,?,?)').run(Number(user_id), title, provider || null, hours == null ? null : Number(hours), completed_on, valid_till || null, certificate || null);
    db.prepare('INSERT INTO hr_life_events(user_id,kind,title,detail,on_date,by_user) VALUES(?,?,?,?,?,?)').run(Number(user_id), 'training', title, `${provider || ''}${hours ? ' • ' + hours + 'h' : ''}`.trim(), completed_on, req.user.id);
    res.json({ id: r.lastInsertRowid });
  });

  // ---------------- warnings ----------------
  app.get('/api/hr/warnings', auth(['admin']), (req, res) => {
    syncWarnings();
    const status = req.query.status || 'open';
    const rows = db.prepare(`SELECT w.*, u.name, u.role FROM hr_warnings w JOIN users u ON u.id=w.user_id ${status === 'all' ? '' : 'WHERE w.status=?'} ORDER BY CASE w.severity WHEN 'critical' THEN 0 WHEN 'warning' THEN 1 ELSE 2 END, w.raised_on DESC`).all(...(status === 'all' ? [] : [status]));
    res.json({ status, warnings: rows, counts: db.prepare("SELECT severity, COUNT(*) c FROM hr_warnings WHERE status='open' GROUP BY severity").all() });
  });
  app.post('/api/hr/warnings', auth(['admin']), (req, res) => {
    const { user_id, kind = 'manual', severity = 'warning', title, detail } = req.body || {};
    if (!user_id || !title) return res.status(400).json({ error: 'Staff and title required' });
    const r = db.prepare("INSERT INTO hr_warnings(user_id,kind,severity,title,detail,auto,status,raised_on,by_user) VALUES(?,?,?,?,?,0,'open',?,?)").run(Number(user_id), kind, severity, title, detail || null, today(), req.user.id);
    audit(req.user.id, 'hr_warning', 'user', Number(user_id), title);
    res.json({ id: r.lastInsertRowid });
  });
  app.post('/api/hr/warnings/:id/ack', auth(['admin']), (req, res) => {
    db.prepare("UPDATE hr_warnings SET status='acknowledged', ack_on=?, ack_by=? WHERE id=?").run(today(), req.user.id, Number(req.params.id));
    res.json({ ok: true });
  });

  app.get('/api/hr/watchlist', auth(['admin']), (req, res) => {
    const list = computeAll().sort((a, b) => ({ critical: 0, warning: 1, info: 2 })[a.severity] - ({ critical: 0, warning: 1, info: 2 })[b.severity]);
    const byKind = {}; list.forEach((a) => { byKind[a.kind] = (byKind[a.kind] || 0) + 1; });
    res.json({ alerts: list, by_kind: byKind, severity: { critical: list.filter((a) => a.severity === 'critical').length, warning: list.filter((a) => a.severity === 'warning').length, info: list.filter((a) => a.severity === 'info').length } });
  });

  return { syncWarnings, computeAll };
};
