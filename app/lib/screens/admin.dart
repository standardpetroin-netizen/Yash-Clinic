import 'package:url_launcher/url_launcher.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import '../i18n.dart';
import '../core.dart';
import '../design.dart';
import 'live.dart';
import 'hardware.dart';
import 'liveflow.dart';
import 'reception.dart';

// ======================= Admin dashboard =======================
class AdminDashboard extends StatefulWidget {
  const AdminDashboard({super.key});
  @override
  State<AdminDashboard> createState() => _AdminDashboardState();
}

class _AdminDashboardState extends State<AdminDashboard> {
  int tab = 0;
  @override
  Widget build(BuildContext context) => Loader<Map>(load: () async => {
        'd': await Api.get('/api/dashboard'),
        'b': await Api.get('/api/branches'),
        'cam': await Api.get('/api/cctv/health'),
        'audit': await Api.get('/api/audit'),
        'pay': await Api.get('/api/doctor-payouts'),
        'appts': await Api.get('/api/appointments', {'date': todayStr()}),
        'an': await Api.get('/api/admin/analytics'),
      }, builder: (c, m, reload) {
        final d = m['d'] as Map;
        final week = (d['week_revenue'] as List);
        final alerts = d['license_alerts'] as List;
        final cam = m['cam'] as Map;
        final audit = m['audit'] as List;
        final pay = m['pay'] as List;
        final appts = m['appts'] as List;
        final branches = m['b'] as List;
        final an = (m['an'] as Map?) ?? {};
        final anTotals = Map.from((an['totals'] as Map?) ?? {});
        final revSeries = [for (final v in (an['revenue_series'] as List? ?? [])) (v as num).toDouble()];
        final revLabels = [for (final v in (an['revenue_labels'] as List? ?? [])) '$v'];
        final apptSeries = [for (final v in (an['appt_series'] as List? ?? [])) (v as num).toDouble()];
        final ageMix = List.from(an['age_mix'] ?? []);
        final docLoad = List.from(an['doctors'] ?? []);

        // The API only returns days that had money; pad to a full week so the chart reads as a week.
        final byDay = {for (final w in week) w['d'].toString(): (w['s'] as num).toDouble()};
        final days = <String>[];
        final rev = <double>[];
        final now = DateTime.now();
        for (var back = 6; back >= 0; back--) {
          final d = now.subtract(Duration(days: back));
          final key = '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
          days.add(key);
          rev.add(byDay[key] ?? 0);
        }
        final waiting = d['waiting'] as int;
        final seen = d['completed'] as int;
        final booked = d['patients_today'] as int;
        final done = booked == 0 ? 0.0 : (seen / booked).clamp(0.0, 1.0);
        final offline = (d['devices_offline'] as int) + (cam['offline'] as List).length;

        return PageScroll(children: [
          PageHead(
            crumb: 'Operations',
            title: I18n.t('Clinic overview'),
            sub: '${_todayLabel()} • ${I18n.t('everything that happened today, in one place')}',
            actions: [
              OutlinedButton.icon(onPressed: reload, icon: const Icon(Icons.refresh_rounded, size: 18), label: Text(I18n.t('Refresh'))),
              FilledButton.icon(onPressed: () => Navigator.push(c, MaterialPageRoute(builder: (_) => const LiveFlowScreen())), icon: const Icon(Icons.play_circle_outline_rounded, size: 18), label: Text(I18n.t('Live flow'))),
            ],
          ),
          const SizedBox(height: 16),
          PhotoBanner(
            asset: 'assets/images/app-banner.jpg',
            chip: I18n.t('FULL TRANSPARENCY').toUpperCase(),
            title: I18n.t('Every machine in this clinic is on the record'),
            sub: I18n.t('Readings, screenshots and prescriptions stay attached to the patient they belong to. Nothing is retyped, nothing is lost.'),
            action: I18n.t('Open the live wall'),
            onAction: () => Navigator.push(c, MaterialPageRoute(builder: (_) => const DeviceFleetScreen())),
          ),
          const SizedBox(height: 16),
          LiveWall(compact: true, maxTiles: 4),
          const SizedBox(height: 16),

          // Reference-style KPI strip: small label, big number, tinted icon, status bar.
          LayoutBuilder(builder: (c, box) {
            final w = box.maxWidth;
            final cols = w > 1080 ? 4 : w > 620 ? 2 : 2;
            final tiles = [
              KpiCard(label: I18n.t('Total patients'), value: '${anTotals['total_patients'] ?? 0}', icon: Icons.groups_2_outlined, tint: T.brand,
                  caption: I18n.t('Registered so far'), progress: .82),
              KpiCard(label: I18n.t('Active doctors'), value: '${anTotals['active_doctors'] ?? 0}', icon: Icons.medical_services_outlined, tint: T.green,
                  caption: '${docLoad.where((d) => (d['waiting'] as num? ?? 0) > 0).length} ${I18n.t('with patients waiting')}', progress: .65),
              KpiCard(label: I18n.t('Appointments today'), value: '${anTotals['appointments_today'] ?? booked}', icon: Icons.event_available_outlined, tint: T.violet,
                  caption: '$seen ${I18n.t('seen')} • $waiting ${I18n.t('waiting')}', progress: done == 0 ? .12 : done, progressColor: T.violet),
              KpiCard(label: I18n.t('Revenue this month'), value: inr(anTotals['monthly_revenue'] ?? 0), icon: Icons.account_balance_wallet_outlined, tint: T.amber,
                  caption: '${I18n.t('Today')} ${inr(anTotals['revenue_today'] ?? 0)}', progress: .58, progressColor: T.amber),
            ];
            return GridView.count(
              crossAxisCount: cols, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
              crossAxisSpacing: 12, mainAxisSpacing: 12, childAspectRatio: cols == 4 ? 1.02 : 1.22,
              children: tiles,
            );
          }),
          const SizedBox(height: 14),
          LayoutBuilder(builder: (c, box) {
            final wide = box.maxWidth > 860;
            final rev = TrendCard(title: I18n.t('Revenue trend'), sub: I18n.t('Collected, last 30 days'), values: revSeries, labels: revLabels,
                color: T.brand, format: (v) => v >= 1000 ? '${(v / 1000).round()}k' : v.toStringAsFixed(0));
            final foot = TrendCard(title: I18n.t('Appointment trends'), sub: I18n.t('Patients booked, last 14 days'), values: apptSeries,
                labels: [for (var i = 0; i < apptSeries.length; i++) '${i + 1}'], color: T.violet);
            if (!wide) return Column(children: [rev, const SizedBox(height: 12), foot]);
            return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: rev), const SizedBox(width: 12), Expanded(child: foot),
            ]);
          }),
          const SizedBox(height: 14),
          LayoutBuilder(builder: (c, box) {
            final wide = box.maxWidth > 860;
            final dem = Surface(
              title: I18n.t('Patient demographics'),
              sub: I18n.t('Age mix of everyone registered'),
              child: ageMix.isEmpty
                  ? const Blank(title: 'No patient ages yet', icon: Icons.insights_rounded)
                  : BarsMini(values: [for (final a in ageMix) (a['count'] as num).toDouble()], labels: [for (final a in ageMix) '${a['label']}'], height: 168),
            );
            final sched = Surface(
              title: I18n.t('Doctors schedule'),
              sub: I18n.t('Today, live'),
              action: Tag('${docLoad.length}', color: T.brand, icon: Icons.person_outline_rounded),
              child: Column(children: [
                for (final d in docLoad.take(4))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Row(children: [
                      Avatar(d['name'].toString(), size: 38),
                      const SizedBox(width: 10),
                      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(d['name'].toString(), style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: T.ink), maxLines: 1, overflow: TextOverflow.ellipsis),
                        Text('${d['specialty'] ?? 'Consultant'} • ₹${d['fee'] ?? 0}', style: const TextStyle(fontSize: 10.5, color: T.muted)),
                        const SizedBox(height: 5),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: (d['today'] as num? ?? 0) == 0 ? 0 : ((d['seen'] as num? ?? 0) / (d['today'] as num)).clamp(0.0, 1.0),
                            minHeight: 4, backgroundColor: T.line2, valueColor: const AlwaysStoppedAnimation(T.brand),
                          ),
                        ),
                      ])),
                      const SizedBox(width: 10),
                      Column(children: [
                        Text('${d['today'] ?? 0}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: T.ink)),
                        Text('${d['waiting'] ?? 0} ${I18n.t('waiting')}', style: const TextStyle(fontSize: 9, color: T.faint, fontWeight: FontWeight.w600)),
                      ]),
                    ]),
                  ),
                if (docLoad.isEmpty) const Blank(title: 'No doctors on duty', icon: Icons.person_off_outlined),
              ]),
            );
            if (!wide) return Column(children: [dem, const SizedBox(height: 12), sched]);
            return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: dem), const SizedBox(width: 12), Expanded(child: sched),
            ]);
          }),
          const SizedBox(height: 16),

          if (offline > 0) ...[
            const SizedBox(height: 14),
            Banner2(
              title: I18n.t('Some machines are silent'),
              text: '${d['devices_offline']} ${I18n.t('devices')} • ${(cam['offline'] as List).length} ${I18n.t('cameras')} ${I18n.t('offline')}',
              icon: Icons.sensors_off_rounded, color: T.red,
              action: TextButton(onPressed: () => Navigator.push(c, MaterialPageRoute(builder: (_) => const DevicesScreen())), child: Text(I18n.t('Open devices'))),
            ),
          ],
          if (alerts.isNotEmpty) ...[
            const SizedBox(height: 10),
            Banner2(
              title: I18n.t('License renewal alerts'),
              text: alerts.map((a) => '${a['name']} — ${a['license_expiry']}').join('   •   '),
              icon: Icons.verified_user_outlined, color: T.amber,
            ),
          ],

          const SizedBox(height: 14),
          Surface(
            title: I18n.t('Today at a glance'),
            sub: I18n.t('Queue, lab, pharmacy and machines right now'),
            child: LayoutBuilder(builder: (c, box) {
              final wide = box.maxWidth > 640;
              final rings = Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                Donut(value: done, centre: '${(done * 100).round()}%', label: I18n.t('Seen'), size: 104, color: T.green),
                Donut(value: booked == 0 ? 0 : (waiting / booked).clamp(0.0, 1.0), centre: '$waiting', label: I18n.t('Waiting'), size: 104, color: T.violet),
              ]);
              final meters = Column(children: [
                Meter(label: I18n.t('Lab work done'), value: '${d['pending_lab']} ${I18n.t('pending')}', pct: d['pending_lab'] == 0 ? 1 : (1 - (d['pending_lab'] as int) / (booked == 0 ? 1 : booked)).clamp(0.0, 1.0), color: T.cyan),
                const SizedBox(height: 12),
                Meter(label: I18n.t('Pharmacy queue'), value: '${d['pending_pharmacy']}', pct: d['pending_pharmacy'] == 0 ? 1 : .45, color: T.amber),
                const SizedBox(height: 12),
                Meter(label: I18n.t('Machine uptime'), value: '${(11 - (d['devices_offline'] as int)).clamp(0, 11)}/11', pct: ((11 - (d['devices_offline'] as int)).clamp(0, 11)) / 11, color: T.brand),
              ]);
              if (!wide) return Column(children: [rings, const SizedBox(height: 16), meters]);
              return Row(children: [Expanded(child: rings), const SizedBox(width: 20), Expanded(child: meters)]);
            }),
          ),

          SectionHead(I18n.t('Today'), sub: I18n.t('Appointments booked for today'), action: TextButton(onPressed: () => Navigator.push(c, MaterialPageRoute(builder: (_) => const ReceptionHome())), child: Text(I18n.t('Open queue')))),
          Surface(
            padding: const EdgeInsets.all(8),
            child: appts.isEmpty
                ? Blank(title: I18n.t('No appointments yet'), body: I18n.t('Walk-ins and online bookings show up here.'), icon: Icons.event_available_outlined)
                : Column(children: [
                    for (final a in appts.take(6))
                      RowTile(
                        tint: Colors.transparent,
                        leading: Avatar('${a['patient_name'] ?? 'Patient'}', size: 38, color: _statusColor(a['status'])),
                        title: '${a['patient_name'] ?? 'Patient'}',
                        sub: '${a['uhid'] ?? ''} • ${a['doctor_name'] ?? ''} • ${a['reason'] ?? a['channel'] ?? ''}',
                        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                          Tag(_statusText(a['status']), color: _statusColor(a['status']), dot: true),
                          const SizedBox(width: 8),
                          Text(a['token_no'] != null ? '#${a['token_no']}' : '', style: Tx.h3.copyWith(color: T.brand)),
                        ]),
                      ),
                  ]),
          ),

          LayoutBuilder(builder: (c, box) {
            final wide = box.maxWidth > 900;
            final payouts = Surface(
              title: I18n.t('Doctor payouts'),
              sub: I18n.t('This month'),
              child: pay.isEmpty
                  ? Blank(title: I18n.t('No consultations yet'), icon: Icons.payments_outlined)
                  : Column(children: [
                      for (final p in pay)
                        RowTile(
                          leading: Avatar('${p['name']}', size: 36, color: T.violet),
                          title: '${p['name']}',
                          sub: '${p['model']} • ${p['consultations']} ${I18n.t('consults')} • ${p['lab_referrals']} ${I18n.t('lab referrals')}',
                          trailing: Text(inr(p['payout']), style: Tx.money.copyWith(color: T.ink)),
                        ),
                    ]),
            );
            final trail = Surface(
              title: I18n.t('Audit trail'),
              sub: I18n.t('Who changed what'),
              child: audit.isEmpty
                  ? Blank(title: I18n.t('Nothing recorded yet'), icon: Icons.history_rounded)
                  : Timeline(
                      dense: true,
                      rows: [
                        for (final a in audit.take(6))
                          TimelineRow(
                            title: '${a['user_name'] ?? 'system'} • ${a['action']}',
                            sub: '${a['entity'] ?? ''}',
                            meta: _shortTime(a['created_at']),
                            icon: Icons.history_rounded,
                            color: T.faint,
                          ),
                      ],
                    ),
            );
            if (!wide) return Column(children: [payouts, const SizedBox(height: 14), trail]);
            return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: payouts),
              const SizedBox(width: 14),
              Expanded(child: trail),
            ]);
          }),

          SectionHead(I18n.t('Branches')),
          Surface(
            padding: const EdgeInsets.all(8),
            child: Column(children: [
              for (final b in branches)
                RowTile(
                  leading: const IconChip(Icons.local_hospital_outlined, color: T.brand),
                  title: '${b['name']}',
                  sub: '${b['city']} • ${b['today_patients']} ${I18n.t('patients today')}',
                  trailing: Text(inr(b['today_revenue']), style: Tx.money),
                ),
              RowTile(
                leading: const IconChip(Icons.open_in_new_rounded, color: T.cyan),
                title: I18n.t('Admin console on the web'),
                sub: I18n.t('Open the full console in a browser'),
                trailing: const Icon(Icons.chevron_right_rounded, color: T.faint),
                onTap: () => launchUrl(Uri.parse('${Api.base}/admin'), mode: LaunchMode.externalApplication),
              ),
            ]),
          ),
        ]);
      });

  static String _todayLabel() {
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final n = DateTime.now();
    return '${n.day} ${months[n.month - 1]} ${n.year}';
  }

  static String _shortTime(dynamic v) {
    final s = v?.toString() ?? '';
    return s.length >= 16 ? s.substring(11, 16) : s;
  }

  static Color _statusColor(dynamic s) {
    switch (s) {
      case 'completed':
        return T.green;
      case 'cancelled':
      case 'no_show':
        return T.red;
      case 'triaged':
        return T.cyan;
      case 'in_consult':
      case 'consulting':
        return T.violet;
      case 'waiting':
        return T.amber;
      default:
        return T.brand;
    }
  }

  static String _statusText(dynamic s) => '${s ?? 'booked'}'.replaceAll('_', ' ');
}

// ======================= HR =======================
class HrScreen extends StatefulWidget {
  const HrScreen({super.key});
  @override
  State<HrScreen> createState() => _HrScreenState();
}

class _HrScreenState extends State<HrScreen> with SingleTickerProviderStateMixin {
  late TabController tab;
  @override
  void initState() { super.initState(); tab = TabController(length: 5, vsync: this); }
  @override
  void dispose() { tab.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => Column(children: [
        Container(color: Colors.white, child: TabBar(controller: tab, isScrollable: true, labelColor: kBrand, indicatorColor: kBrand, tabs: const [Tab(text: 'Staff'), Tab(text: 'Attendance'), Tab(text: 'Roster & Leave'), Tab(text: 'Payroll'), Tab(text: 'Tasks')])),
        Expanded(child: TabBarView(controller: tab, children: const [_StaffTab(), _AttendanceTab(), _RosterTab(), _PayrollTab(), _TasksTab()])),
      ]);
}

class _StaffTab extends StatelessWidget {
  const _StaffTab();
  Future<void> _add(BuildContext context, VoidCallback reload) async {
    final name = TextEditingController(), phone = TextEditingController(), reg = TextEditingController(), salary = TextEditingController(), lic = TextEditingController(), pin = TextEditingController(); String role = 'nurse';
    final ok = await sheet<bool>(context, (c) => StatefulBuilder(builder: (c, set) => Padding(padding: const EdgeInsets.all(18), child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Text('Naya staff member', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)), const SizedBox(height: 12),
      TextField(controller: name, decoration: const InputDecoration(labelText: 'Naam')), const SizedBox(height: 10), TextField(controller: phone, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Mobile (login ID)')), const SizedBox(height: 10),
      DropdownButtonFormField<String>(initialValue: role, decoration: const InputDecoration(labelText: 'Role'), items: [for (final r in const ['doctor', 'nurse', 'reception', 'pharmacy', 'lab', 'support']) DropdownMenuItem(value: r, child: Text(r))], onChanged: (v) => set(() => role = v!)), const SizedBox(height: 10),
      TextField(controller: reg, decoration: const InputDecoration(labelText: 'Council / license no.')), const SizedBox(height: 10), TextField(controller: lic, decoration: const InputDecoration(labelText: 'License expiry (YYYY-MM-DD)')), const SizedBox(height: 10), TextField(controller: salary, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Monthly salary ₹')), const SizedBox(height: 10), TextField(controller: pin, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: 'Biometric terminal PIN', helperText: I18n.t('The same number enrolled on the fingerprint or face terminal'))), const SizedBox(height: 14),
      FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(I18n.t('Add (default password: welcome123)'))),
    ])))));
    if (ok == true) { try { await Api.post('/api/staff', {'name': name.text, 'phone': phone.text, 'role': role, 'reg_no': reg.text, 'license_expiry': lic.text.isEmpty ? null : lic.text, 'salary': int.tryParse(salary.text) ?? 0, 'biometric_pin': pin.text.isEmpty ? null : pin.text}); reload(); } on ApiError catch (e) { if (context.mounted) toast(context, e.message, error: true); } }
  }
  @override
  Widget build(BuildContext context) => Loader<List>(load: () async => List.from(await Api.get('/api/staff')), builder: (c, l, r) => Scaffold(backgroundColor: Colors.transparent,
        floatingActionButton: FloatingActionButton.extended(onPressed: () => _add(c, r), backgroundColor: kAccent, foregroundColor: Colors.white, icon: const Icon(Icons.person_add), label: const Text('Staff add')),
        body: ListView(padding: const EdgeInsets.fromLTRB(14, 10, 14, 90), children: [for (final s in l) Card(child: ListTile(
          leading: CircleAvatar(backgroundColor: kBrand.withValues(alpha: .12), child: Text(s['name'][0], style: const TextStyle(color: kBrand, fontWeight: FontWeight.w800))),
          title: Text(s['name'], style: const TextStyle(fontWeight: FontWeight.w700)), subtitle: Text('${s['role']}${s['specialty'] != null ? ' • ${s['specialty']}' : ''}${s['biometric_pin'] != null ? ' • PIN ${s['biometric_pin']}' : ''}${s['reg_no'] != null ? '\nReg: ${s['reg_no']}' : ''}'), isThreeLine: s['reg_no'] != null,
          trailing: s['license_alert'] != null ? Pill('license ${s['license_alert']}', color: s['license_alert'] == 'expired' ? const Color(0xFFB3261E) : kAccent) : Text(s['salary'] > 0 ? inr(s['salary']) : '', style: const TextStyle(fontWeight: FontWeight.w700)),
        ))]),
      ));
}

class _AttendanceTab extends StatelessWidget {
  const _AttendanceTab();
  @override
  Widget build(BuildContext context) => Loader<List>(load: () async => List.from(await Api.get('/api/attendance', {'date': todayStr()})), builder: (c, l, r) => ListView(padding: const EdgeInsets.all(14), children: [
        Text(I18n.t('Attendance today (biometric + geo-fenced app)'), style: TextStyle(fontWeight: FontWeight.w800)),
        if (l.isEmpty) Padding(padding: EdgeInsets.all(40), child: Empty(I18n.t('Nobody has punched in yet today'), icon: Icons.fingerprint)),
        for (final a in l) Card(child: ListTile(leading: Icon(a['source'] == 'biometric' ? Icons.fingerprint : Icons.location_on, color: kBrand), title: Text(a['name'], style: const TextStyle(fontWeight: FontWeight.w700)), subtitle: Text('${a['role']} • via ${a['source']}'), trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [Text('In ${a['check_in']}'), Text(a['check_out'] != null ? 'Out ${a['check_out']}' : 'on duty', style: const TextStyle(color: kMuted, fontSize: 12))]))),
      ]));
}

class _RosterTab extends StatelessWidget {
  const _RosterTab();
  @override
  Widget build(BuildContext context) => Loader<Map>(load: () async => {'r': await Api.get('/api/roster'), 'l': await Api.get('/api/leaves'), 's': await Api.get('/api/staff')}, builder: (c, m, reload) {
        final roster = m['r'] as List; final leaves = m['l'] as List; final byDate = <String, List>{}; for (final x in roster) { byDate.putIfAbsent(x['date'], () => []).add(x); }
        return ListView(padding: const EdgeInsets.all(14), children: [
          Section('Leave requests', [
            if (leaves.isEmpty) Text(I18n.t('Nothing here yet'), style: TextStyle(color: kMuted)),
            for (final l in leaves) Card(child: ListTile(title: Text('${l['name']}: ${l['from_date']} → ${l['to_date']}'), subtitle: Text(l['reason'] ?? ''), trailing: l['status'] == 'pending' ? Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(icon: const Icon(Icons.check_circle, color: Color(0xFF1E8E3E)), onPressed: () async { await Api.post('/api/leaves/${l['id']}/decide', {'status': 'approved'}); reload(); }),
              IconButton(icon: const Icon(Icons.cancel, color: Color(0xFFB3261E)), onPressed: () async { await Api.post('/api/leaves/${l['id']}/decide', {'status': 'rejected'}); reload(); }),
            ]) : Pill(l['status']))),
          ]),
          Section(I18n.t('Duty roster this week'), [for (final e in byDate.entries) Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(e.key, style: const TextStyle(fontWeight: FontWeight.w800)), const SizedBox(height: 6), Wrap(spacing: 6, runSpacing: 6, children: [for (final s in e.value) Chip(avatar: Icon(s['shift'] == 'morning' ? Icons.wb_sunny : Icons.nights_stay, size: 15), label: Text('${s['name'].toString().split(' ').first} • ${s['shift']}', style: const TextStyle(fontSize: 12)), visualDensity: VisualDensity.compact)])])))]),
        ]);
      });
}

class _PayrollTab extends StatelessWidget {
  const _PayrollTab();
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(18),
        child: Surface(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const IconChip(Icons.payments_outlined, color: T.brand, size: 52),
            const SizedBox(height: 12),
            Text(I18n.t('Payroll has its own workspace'), style: Tx.h1),
            const SizedBox(height: 4),
            Text(I18n.t('Salary structure, PF, ESI, tax, loans, payslips and bank files are in the Payroll section.'), style: Tx.small, textAlign: TextAlign.center),
          ]),
        ),
      );
}

class _TasksTab extends StatelessWidget {
  const _TasksTab();
  @override
  Widget build(BuildContext context) => Loader<List>(load: () async => List.from(await Api.get('/api/tasks')), builder: (c, l, r) => ListView(padding: const EdgeInsets.all(14), children: [
        const Text('Daily operational checklists', style: TextStyle(fontWeight: FontWeight.w800)),
        for (final t in l) Card(child: ListTile(leading: Icon(t['done'] == 1 ? Icons.check_circle : Icons.radio_button_unchecked, color: t['done'] == 1 ? const Color(0xFF1E8E3E) : kMuted), title: Text(t['title']), subtitle: Text('${t['category']} • ${t['assignee'] ?? '-'}${t['value'] != null ? ' • ${t['value']}' : ''}'))),
      ]));
}

// ======================= Devices (IoMT) =======================
class DevicesScreen extends StatelessWidget {
  const DevicesScreen({super.key});
  static const icons = {'ecg': Icons.monitor_heart, 'vitals': Icons.bloodtype, 'poc': Icons.air, 'lab': Icons.biotech, 'imaging': Icons.image_search, 'biometric': Icons.fingerprint, 'dental': Icons.medical_services, 'cctv': Icons.videocam, 'desk': Icons.print, 'display': Icons.tv};
  @override
  Widget build(BuildContext context) => Loader<List>(load: () async => List.from(await Api.get('/api/devices')), builder: (c, l, reload) {
        final on = l.where((d) => d['status'] == 'online').length;
        return ListView(padding: const EdgeInsets.all(14), children: [
          Row(children: [Expanded(child: StatCard('Online', '$on / ${l.length}', Icons.sensors, color: const Color(0xFF1E8E3E))), const SizedBox(width: 10), Expanded(child: StatCard('Offline', '${l.length - on}', Icons.sensors_off, color: const Color(0xFFB3261E)))]),
          const SizedBox(height: 10),
          FilledButton.icon(onPressed: () => sheet(c, (x) => const AddHardwareSheet(), full: true).then((_) => reload()), icon: const Icon(Icons.add), label: Text(I18n.t('Add hardware'))),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: OutlinedButton.icon(
              onPressed: () async => launchUrl(Uri.parse('${Api.base}/downloads/Yash-Clinic-Hardware-Guide.pdf'), mode: LaunchMode.externalApplication),
              icon: const Icon(Icons.menu_book),
              label: Text(I18n.t('Connection guide')),
            )),
            const SizedBox(width: 8),
            Expanded(child: OutlinedButton.icon(
              onPressed: () async => launchUrl(Uri.parse('${Api.base}/downloads/Yash-Clinic-Hardware-Prices.pdf'), mode: LaunchMode.externalApplication),
              icon: const Icon(Icons.receipt_long),
              label: Text(I18n.t('Price list')),
            )),
          ]),
          const SizedBox(height: 4),
          Card(color: const Color(0xFFEAF2FF), child: const Padding(padding: EdgeInsets.all(12), child: Text('Ye sab devices clinic ke Edge Agent se jude hote hain (USB / BLE / HL7 / ASTM / DICOM / ADMS). Edge Agent sirf outbound HTTPS se cloud se baat karta hai: koi inbound port khulta nahi.', style: TextStyle(fontSize: 12.5, height: 1.4)))),
          for (final d in l) Card(child: ListTile(
            leading: CircleAvatar(backgroundColor: statusColor(d['status']).withValues(alpha: .12), child: Icon(icons[d['category']] ?? Icons.devices, color: statusColor(d['status']))),
            title: Text(d['name'], style: const TextStyle(fontWeight: FontWeight.w700)), subtitle: Text('${d['model']}\n${d['protocol']} • ${d['location']}'), isThreeLine: true,
            trailing: Column(mainAxisAlignment: MainAxisAlignment.center, children: [Pill(d['status']), if (d['stale'] == true && d['status'] == 'online') const Text('stale', style: TextStyle(fontSize: 10, color: kAccent))]),
            onTap: () => sheet(c, (x) => DeviceDetail(d: Map.from(d))),
          )),
        ]);
      });
}

class DeviceDetail extends StatelessWidget {
  final Map d; const DeviceDetail({super.key, required this.d});
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.all(18), child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(d['name'], style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)), const SizedBox(height: 8),
        kv('Model', d['model']), kv('Protocol', d['protocol']), kv('Host', d['host'] != null ? '${d['host']}:${d['port'] ?? ''}' : 'Edge Agent (USB/BLE)'), kv('Location', d['location']), kv('Last seen', d['last_seen']),
        if (Api.role == 'admin') ...[kv('Device token', d['token']), const SizedBox(height: 10), FilledButton.icon(onPressed: () async { try { final r = await Api.post('/api/devices/${d['id']}/test'); if (context.mounted) toast(context, r['ok'] == true ? 'Connected${r['latency_ms'] != null ? ' (${r['latency_ms']} ms)' : ''}' : (r['message'] ?? 'Connect nahi hua'), error: r['ok'] != true); } on ApiError catch (e) { if (context.mounted) toast(context, e.message, error: true); } }, icon: const Icon(Icons.network_check), label: const Text('Connection test'))],
        const SizedBox(height: 8), const Text('Recent events', style: TextStyle(fontWeight: FontWeight.w800)),
        FutureBuilder(future: Api.get('/api/devices/${d['id']}/events'), builder: (c, s) => !s.hasData ? const Padding(padding: EdgeInsets.all(10), child: LinearProgressIndicator()) : Column(children: [for (final e in (s.data as List).take(6)) ListTile(dense: true, contentPadding: EdgeInsets.zero, leading: const Icon(Icons.bolt, size: 18), title: Text('${e['kind']} → ${e['linked_to'] ?? ''}'), subtitle: Text(e['created_at']))])),
      ])));
}

// ======================= CCTV =======================
class CctvScreen extends StatefulWidget {
  const CctvScreen({super.key});
  @override
  State<CctvScreen> createState() => _CctvScreenState();
}

class _CctvScreenState extends State<CctvScreen> {
  final key = GlobalKey<LoaderState<Map>>();
  Future<Map> _load() async {
    final cams = await Api.get('/api/cctv/cameras'); final admin = Api.role == 'admin';
    return {'cams': cams, if (admin) 'health': await Api.get('/api/cctv/health'), if (admin) 'foot': await Api.get('/api/cctv/footfall'), if (admin) 'bm': await Api.get('/api/cctv/bookmarks'), if (admin) 'audit': await Api.get('/api/cctv/audit')};
  }
  Future<void> _open(Map c) async {
    try {
      final r = await Api.post('/api/cctv/cameras/${c['id']}/view');
      if (!mounted) return;
      showDialog(context: context, builder: (ctx) => Dialog(child: Padding(padding: const EdgeInsets.all(16), child: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(height: 190, decoration: BoxDecoration(color: Colors.black, borderRadius: BorderRadius.circular(12)), alignment: Alignment.center, child: Column(mainAxisSize: MainAxisSize.min, children: [const Icon(Icons.videocam, color: Colors.white54, size: 44), const SizedBox(height: 6), Text(c['name'], style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)), const Text('● LIVE (WebRTC relay)', style: TextStyle(color: Color(0xFF43E0A0), fontSize: 12))])),
        const SizedBox(height: 10), Text(r['note'] ?? '', style: const TextStyle(fontSize: 12, color: kMuted)), Text('Relay: ${r['webrtc_whep']}', style: const TextStyle(fontSize: 11, fontFamily: 'monospace')),
        const SizedBox(height: 6), Text(I18n.t('This view is recorded in the audit log.'), style: TextStyle(fontSize: 12)),
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
      ]))));
      key.currentState?.reload();
    } on ApiError catch (e) { if (mounted) toast(context, e.message, error: true); }
  }
  @override
  Widget build(BuildContext context) => Loader<Map>(key: key, load: _load, builder: (c, m, r) {
        final cams = m['cams'] as List; final foot = m['foot'] as Map?; final bm = m['bm'] as List?; final audit = m['audit'] as List?; final health = m['health'] as Map?;
        return ListView(padding: const EdgeInsets.all(14), children: [
          if (health != null) Row(children: [Expanded(child: StatCard('Cameras online', '${health['online']} / ${health['total']}', Icons.videocam, color: const Color(0xFF1E8E3E))), const SizedBox(width: 10), Expanded(child: StatCard('NVR disk', '${(health['nvr'] as List).first['disk_used_pct']}%', Icons.storage, color: kAccent))]),
          GridView.count(crossAxisCount: 2, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), crossAxisSpacing: 10, mainAxisSpacing: 10, childAspectRatio: 1.25, children: [
            for (final cam in cams) InkWell(onTap: cam['masked'] == true || cam['status'] == 'offline' ? () => toast(context, cam['masked'] == true ? I18n.t('Privacy zone: this camera feed is masked') : I18n.t('The camera is offline'), error: true) : () => _open(Map.from(cam)), borderRadius: BorderRadius.circular(16), child: Container(
              decoration: BoxDecoration(color: const Color(0xFF0A2350), borderRadius: BorderRadius.circular(16)), padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [Icon(cam['masked'] == true ? Icons.visibility_off : Icons.videocam, color: Colors.white54, size: 18), const Spacer(), Container(width: 9, height: 9, decoration: BoxDecoration(shape: BoxShape.circle, color: cam['status'] == 'offline' ? const Color(0xFFB3261E) : cam['masked'] == true ? kAccent : const Color(0xFF43E0A0)))]),
                const Spacer(), Text(cam['name'], style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)), Text('${cam['zone']} • ${cam['brand']}', style: const TextStyle(color: Colors.white54, fontSize: 11)),
                Text(cam['masked'] == true ? 'PRIVACY MASK' : cam['status'].toString().toUpperCase(), style: TextStyle(color: cam['status'] == 'offline' ? const Color(0xFFFF8A80) : const Color(0xFF9DC0FF), fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 1)),
              ]))),
          ]),
          if (foot != null) Section('Waiting room footfall (AI analytics)', [Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Peak: ${foot['peak_hour']} • Avg dwell ${foot['avg_dwell_min']} min • Abhi ~${foot['occupancy_now']} log', style: const TextStyle(fontWeight: FontWeight.w700)), const SizedBox(height: 12),
            SizedBox(height: 120, child: BarChart(BarChartData(gridData: const FlGridData(show: false), borderData: FlBorderData(show: false), titlesData: FlTitlesData(topTitles: const AxisTitles(), rightTitles: const AxisTitles(), leftTitles: const AxisTitles(), bottomTitles: AxisTitles(sideTitles: SideTitles(showTitles: true, getTitlesWidget: (v, _) => Text((foot['rows'] as List)[v.toInt()]['hour'].toString().substring(0, 2), style: const TextStyle(fontSize: 9))))), barGroups: [for (var i = 0; i < (foot['rows'] as List).length; i++) BarChartGroupData(x: i, barRods: [BarChartRodData(toY: ((foot['rows'] as List)[i]['count'] as num).toDouble(), color: kBrand, width: 12, borderRadius: BorderRadius.circular(4))])]))),
          ])))]),
          if (bm != null && bm.isNotEmpty) Section('Event-linked video bookmarks', [for (final b in bm.take(5)) Card(child: ListTile(dense: true, leading: const Icon(Icons.bookmark, color: kAccent), title: Text(b['event']), subtitle: Text('${b['camera_name']} • ${b['created_at']}')))]),
          if (audit != null) Section('Kisne footage dekhi (audit log)', [if (audit.isEmpty) Text(I18n.t('Nothing here yet'), style: TextStyle(color: kMuted)), for (final a in audit.take(6)) ListTile(dense: true, contentPadding: EdgeInsets.zero, leading: const Icon(Icons.shield_outlined, size: 18), title: Text('${a['user_name']} ne ${a['action']} kiya: ${a['camera_name']}'), subtitle: Text(a['created_at']))]),
        ]);
      });
}
