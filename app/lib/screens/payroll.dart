import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../core.dart';
import '../design.dart';
import '../i18n.dart';

/// HR and Payroll workspace for the admin: dashboard, monthly payroll run with approval and
/// payment, salary structure, advances and loans, leave and holidays, documents.
class PayrollScreen extends StatefulWidget {
  const PayrollScreen({super.key});
  @override
  State<PayrollScreen> createState() => _PayrollScreenState();
}

String _month(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}';
String _monthName(String m) {
  const n = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final p = m.split('-');
  return '${n[int.parse(p[1]) - 1]} ${p[0]}';
}

Future<void> _open(String path, {Map<String, String>? q}) async {
  final u = Uri.parse(Api.base + path).replace(queryParameters: {...?q, 'token': Api.token ?? ''});
  await launchUrl(u, mode: LaunchMode.externalApplication);
}

class _PayrollScreenState extends State<PayrollScreen> {
  int tab = 0;
  String month = _month(DateTime.now());
  int tick = 0;
  int? person;
  void refresh() => setState(() => tick++);

  void _shift(int d) {
    final p = month.split('-').map(int.parse).toList();
    final n = DateTime(p[0], p[1] + d, 1);
    setState(() { month = _month(n); tick++; });
  }

  @override
  Widget build(BuildContext context) {
    final tabs = [I18n.t('Overview'), I18n.t('Payroll run'), I18n.t('Salary structure'), I18n.t('Advances & loans'), I18n.t('Leave & holidays'), I18n.t('Attendance'), I18n.t('Documents'), I18n.t('People'), I18n.t('Policy')];
    return PageScroll(maxWidth: 1180, children: [
      PageHead(
        crumb: I18n.t('People'),
        title: I18n.t('HR & Payroll'),
        sub: I18n.t('Salaries, statutory deductions, leave, loans and compliance in one place'),
        actions: [
          Container(
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(30), border: Border.all(color: T.line)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(visualDensity: VisualDensity.compact, onPressed: () => _shift(-1), icon: const Icon(Icons.chevron_left_rounded)),
              Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: Text(_monthName(month), style: Tx.h3)),
              IconButton(visualDensity: VisualDensity.compact, onPressed: () => _shift(1), icon: const Icon(Icons.chevron_right_rounded)),
            ]),
          ),
        ],
      ),
      SegTabs(items: tabs, index: tab, onChanged: (i) => setState(() { tab = i; person = null; })),
      const SizedBox(height: 16),
      if (person != null)
        _Journey(uid: person!, onBack: () => setState(() => person = null), onChanged: refresh)
      else
      KeyedSubtree(
        key: ValueKey('$tab-$month-$tick'),
        child: switch (tab) {
          0 => _Overview(month: month, onGo: (i) => setState(() => tab = i)),
          1 => _Run(month: month, onChanged: refresh),
          2 => _Structure(onChanged: refresh),
          3 => _Advances(month: month, onChanged: refresh),
          4 => _LeaveHolidays(onChanged: refresh),
          5 => _Attendance(month: month, onChanged: refresh),
          6 => _Documents(onChanged: refresh),
          7 => _People(onOpen: (id) => setState(() => person = id)),
          _ => _Policy(onChanged: refresh),
        },
      ),
    ]);
  }
}

// ---------------------------------------------------------------- overview
class _Overview extends StatelessWidget {
  final String month;
  final ValueChanged<int> onGo;
  const _Overview({required this.month, required this.onGo});
  @override
  Widget build(BuildContext context) => Loader<Map>(
        load: () async => Map.from(await Api.get('/api/hr/dashboard', {'month': month})),
        builder: (c, d, reload) {
          final t = Map.from(d['totals']);
          final byRole = Map<String, dynamic>.from(d['by_role'] ?? {});
          final hist = List.from(d['history'] ?? []);
          final comp = List.from(d['compliance'] ?? []);
          final alerts = List.from(d['licence_alerts'] ?? []);
          final pend = Map.from(d['pending'] ?? {});
          final charts = Map.from(d['charts'] ?? {});
          final att = Map.from(charts['attendance'] ?? {});
          final colors = [T.brand, T.green, T.violet, T.amber, T.cyan, T.red, T.ink2];
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Container(
              decoration: BoxDecoration(gradient: T.gradDeep, borderRadius: BorderRadius.circular(T.rXl), boxShadow: T.lift),
              padding: const EdgeInsets.all(22),
              child: LayoutBuilder(builder: (c, box) {
                final wide = box.maxWidth > 720;
                final big = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${I18n.t('NET SALARY')} • ${_monthName(month)}'.toUpperCase(), style: Tx.label.copyWith(color: Colors.white.withValues(alpha: .7))),
                  const SizedBox(height: 6),
                  Text(inr(t['net']), style: const TextStyle(color: Colors.white, fontSize: 38, fontWeight: FontWeight.w900, letterSpacing: -1.4, height: 1.05)),
                  const SizedBox(height: 6),
                  Text('${I18n.t('Gross')} ${inr(t['gross'])}  •  ${I18n.t('Deductions')} ${inr(t['deductions'])}  •  ${I18n.t('Employer cost')} ${inr(t['employer'])}', style: TextStyle(color: Colors.white.withValues(alpha: .78), fontSize: 12.5)),
                ]);
                final tiles = Wrap(spacing: 10, runSpacing: 10, children: [
                  _glass(I18n.t('Staff'), '${d['headcount']}', Icons.groups_rounded),
                  _glass(I18n.t('In today'), '${d['present_today']}', Icons.how_to_reg_rounded),
                  _glass(I18n.t('On leave'), '${d['on_leave_today']}', Icons.beach_access_rounded),
                ]);
                return wide ? Row(children: [Expanded(child: big), tiles]) : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [big, const SizedBox(height: 16), tiles]);
              }),
            ),
            if ((pend['leaves'] ?? 0) > 0 || (pend['regularizations'] ?? 0) > 0) ...[
              const SizedBox(height: 14),
              Banner2(icon: Icons.pending_actions_rounded, title: I18n.t('Waiting for your decision'), text: '${pend['leaves']} ${I18n.t('leave requests')} • ${pend['regularizations']} ${I18n.t('attendance corrections')}'),
            ],
            SectionHead(I18n.t('Where the money goes'), sub: I18n.t('Statutory and other deductions for the month')),
            LayoutBuilder(builder: (c, box) {
              final cols = box.maxWidth > 900 ? 4 : box.maxWidth > 560 ? 2 : 1;
              final w = (box.maxWidth - (cols - 1) * 12) / cols;
              Widget tile(String l, num v, IconData i, Color col, String s) => SizedBox(width: w, child: StatTile(label: l, value: inr(v), icon: i, color: col, sub: s));
              return Wrap(spacing: 12, runSpacing: 12, children: [
                tile(I18n.t('Provident fund'), t['pf'], Icons.savings_outlined, T.brand, I18n.t('employee + employer')),
                tile(I18n.t('ESI'), t['esi'], Icons.health_and_safety_outlined, T.green, I18n.t('employee + employer')),
                tile(I18n.t('Professional tax'), t['pt'], Icons.account_balance_outlined, T.amber, I18n.t('Madhya Pradesh slabs')),
                tile(I18n.t('Income tax (TDS)'), t['tds'], Icons.receipt_long_outlined, T.violet, I18n.t('new regime, projected')),
              ]);
            }),
            const SizedBox(height: 4),
            if (d['automation'] != null) ...[
              const SizedBox(height: 4),
              _AutomationCard(state: Map.from(d['automation']), onChanged: reload),
            ],
            SectionHead(I18n.t('Where the money goes'), sub: I18n.t('Colour shows each part of the salary')),
            LayoutBuilder(builder: (c, box) {
              final wide = box.maxWidth > 860;
              final earn = List.from(charts['earnings'] ?? []);
              final ded = List.from(charts['deductions'] ?? []);
              PieSlice mk(dynamic x, int i) => PieSlice('${x['label']}', (x['value'] as num).toDouble(), colors[i % colors.length]);
              final earnCard = Surface(
                title: I18n.t('Salary mix'),
                sub: I18n.t('Earnings before deductions'),
                child: earn.isEmpty ? Blank(title: I18n.t('No payroll data'), icon: Icons.pie_chart_outline_rounded)
                    : Pie(slices: [for (var i = 0; i < earn.length; i++) mk(earn[i], i)], centre: inr(t['gross']), sub: I18n.t('gross'), format: (v) => inr(v)),
              );
              final dedCard = Surface(
                title: I18n.t('Deduction split'),
                sub: I18n.t('Where the cuts go'),
                child: ded.isEmpty ? Blank(title: I18n.t('No deductions'), icon: Icons.donut_small_rounded)
                    : Pie(slices: [for (var i = 0; i < ded.length; i++) mk(ded[i], i)], centre: inr(t['deductions']), sub: I18n.t('deducted'), format: (v) => inr(v)),
              );
              return wide ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: earnCard), const SizedBox(width: 14), Expanded(child: dedCard)])
                  : Column(children: [earnCard, const SizedBox(height: 12), dedCard]);
            }),
            const SizedBox(height: 12),
            LayoutBuilder(builder: (c, box) {
              final wide = box.maxWidth > 860;
              final attCard = Surface(
                title: I18n.t('Attendance mix'),
                sub: I18n.t('Days across the whole team'),
                child: Pie(slices: [
                  PieSlice(I18n.t('Present'), (att['present'] ?? 0).toDouble(), T.green),
                  PieSlice(I18n.t('Paid leave'), (att['paid_leave'] ?? 0).toDouble(), T.amber),
                  PieSlice(I18n.t('Absent'), (att['absent'] ?? 0).toDouble(), T.red),
                  PieSlice(I18n.t('Week off'), (att['weekoff'] ?? 0).toDouble(), T.violet),
                ], centre: '${att['present'] ?? 0}', sub: I18n.t('days'), format: (v) => '${v.round()} d'),
              );
              final cost = Surface(
                title: I18n.t('Salary cost by role'),
                sub: I18n.t('Share of gross pay'),
                child: byRole.isEmpty
                    ? Blank(title: I18n.t('No payroll data'), icon: Icons.pie_chart_outline_rounded)
                    : Pie(slices: [for (var i = 0; i < byRole.length; i++) PieSlice(byRole.keys.elementAt(i), (byRole.values.elementAt(i) as num).toDouble(), colors[i % colors.length])],
                        centre: '${byRole.length}', sub: I18n.t('roles'), format: (v) => inr(v)),
              );
              return wide ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: attCard), const SizedBox(width: 14), Expanded(child: cost)])
                  : Column(children: [attCard, const SizedBox(height: 12), cost]);
            }),
            const SizedBox(height: 12),
            Surface(
              title: I18n.t('Last payrolls'),
              sub: I18n.t('Net paid by month'),
              child: hist.isEmpty
                  ? Blank(title: I18n.t('No payroll finished yet'), body: I18n.t('Run your first payroll from the Payroll run tab.'), icon: Icons.bar_chart_rounded)
                  : BarsMini(values: [for (final h in hist) (h['total_net'] as num).toDouble()], labels: [for (final h in hist) _monthName(h['month']).split(' ').first], height: 150),
            ),
            SectionHead(I18n.t('Compliance calendar'), sub: I18n.t('What to deposit and by when')),
            Surface(
              padding: const EdgeInsets.all(8),
              child: Column(children: [
                for (final k in comp)
                  RowTile(
                    leading: const IconChip(Icons.event_available_outlined, color: T.brand, size: 38),
                    title: '${k['label']}',
                    sub: '${I18n.t('Due by')} ${k['due']}',
                    trailing: Text(inr(k['amount']), style: Tx.num.copyWith(fontSize: 16)),
                  ),
              ]),
            ),
            if (alerts.isNotEmpty) ...[
              SectionHead(I18n.t('Licences needing renewal'), action: TextButton(onPressed: () => onGo(5), child: Text(I18n.t('Open documents')))),
              Surface(
                padding: const EdgeInsets.all(8),
                child: Column(children: [
                  for (final a in alerts)
                    RowTile(
                      leading: const IconChip(Icons.badge_outlined, color: T.amber, size: 38),
                      title: '${a['name']}',
                      sub: '${a['title']}',
                      trailing: Tag('${a['expiry']}', color: '${a['expiry']}'.compareTo(todayStr()) < 0 ? T.red : T.amber, dot: true),
                    ),
                ]),
              ),
            ],
          ]);
        },
      );

  Widget _glass(String l, String v, IconData i) => Container(
        width: 108,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: .14), borderRadius: BorderRadius.circular(16)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(i, color: Colors.white, size: 20),
          const SizedBox(height: 8),
          Text(v, style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w900)),
          Text(l, style: TextStyle(color: Colors.white.withValues(alpha: .75), fontSize: 11)),
        ]),
      );
}

// ---------------------------------------------------------------- payroll run
class _Run extends StatelessWidget {
  final String month;
  final VoidCallback onChanged;
  const _Run({required this.month, required this.onChanged});

  Color _st(String s) => s == 'paid' ? T.green : s == 'approved' ? T.brand : s == 'draft' ? T.amber : T.muted;

  @override
  Widget build(BuildContext context) => Loader<Map>(
        load: () async => Map.from(await Api.get('/api/hr/payroll/preview', {'month': month})),
        builder: (c, d, reload) {
          final rows = List.from(d['rows']);
          final t = Map.from(d['totals']);
          final status = '${d['status']}';
          final runId = d['run_id'];
          Future<void> act(Future<dynamic> Function() f, String ok) async {
            try { await f(); if (c.mounted) toast(c, ok); onChanged(); } on ApiError catch (e) { if (c.mounted) toast(c, e.message, error: true); }
          }
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Surface(
              child: Row(children: [
                IconChip(status == 'paid' ? Icons.task_alt_rounded : Icons.payments_outlined, color: _st(status), size: 46),
                const SizedBox(width: 14),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [Text('${_monthName(month)} ${I18n.t('payroll')}', style: Tx.h1), const SizedBox(width: 10), Tag(status == 'preview' ? I18n.t('Not created') : status, color: _st(status), dot: true)]),
                  const SizedBox(height: 3),
                  Text('${rows.length} ${I18n.t('staff')} • ${I18n.t('Net')} ${inr(t['net'])} • ${I18n.t('Employer cost')} ${inr(t['employer'])}', style: Tx.small),
                ])),
              ]),
            ),
            const SizedBox(height: 12),
            Wrap(spacing: 10, runSpacing: 10, children: [
              if (status == 'preview' || status == 'draft')
                FilledButton.icon(onPressed: () => act(() => Api.post('/api/hr/payroll/run', {'month': month}), I18n.t('Payroll calculated and saved as draft')), icon: const Icon(Icons.calculate_outlined, size: 18), label: Text(status == 'draft' ? I18n.t('Recalculate') : I18n.t('Create payroll'))),
              if (status == 'draft') FilledButton.icon(onPressed: () => act(() => Api.post('/api/hr/payroll/$runId/approve'), I18n.t('Payroll approved. Loan balances updated.')), style: FilledButton.styleFrom(backgroundColor: T.green), icon: const Icon(Icons.verified_outlined, size: 18), label: Text(I18n.t('Approve'))),
              if (status == 'approved') FilledButton.icon(onPressed: () => act(() => Api.post('/api/hr/payroll/$runId/pay'), I18n.t('Marked as paid. Staff were notified.')), style: FilledButton.styleFrom(backgroundColor: T.green), icon: const Icon(Icons.account_balance_wallet_outlined, size: 18), label: Text(I18n.t('Mark as paid'))),
              if (status == 'approved' || status == 'draft') if (runId != null) OutlinedButton.icon(onPressed: () => act(() => Api.post('/api/hr/payroll/$runId/reopen'), I18n.t('Reopened as draft')), icon: const Icon(Icons.lock_open_rounded, size: 18), label: Text(I18n.t('Reopen'))),
              if (runId != null) ...[
                OutlinedButton.icon(onPressed: () => _open('/api/hr/payroll/$runId/export/bank'), icon: const Icon(Icons.account_balance_outlined, size: 18), label: Text(I18n.t('Bank file'))),
                OutlinedButton.icon(onPressed: () => _open('/api/hr/payroll/$runId/export/register'), icon: const Icon(Icons.table_chart_outlined, size: 18), label: Text(I18n.t('Salary register'))),
                OutlinedButton.icon(onPressed: () => _open('/api/hr/payroll/$runId/export/pf'), icon: const Icon(Icons.savings_outlined, size: 18), label: const Text('PF')),
                OutlinedButton.icon(onPressed: () => _open('/api/hr/payroll/$runId/export/esi'), icon: const Icon(Icons.health_and_safety_outlined, size: 18), label: const Text('ESI')),
                OutlinedButton.icon(onPressed: () => _open('/api/hr/payroll/$runId/export/tally'), icon: const Icon(Icons.file_download_outlined, size: 18), label: const Text('Tally')),
              ],
            ]),
            if (rows.any((r) => r['attendance']['warning'] != null)) ...[
              const SizedBox(height: 12),
              Banner2(icon: Icons.fingerprint_rounded, title: I18n.t('Attendance missing for some staff'), text: I18n.t('Those people are paid in full until punches are synced. Check the Attendance tab before you approve.')),
            ],
            SectionHead(I18n.t('Payslips'), sub: I18n.t('Tap a person to see the full breakup')),
            for (final r in rows)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Surface(
                  padding: const EdgeInsets.all(14),
                  child: InkWell(
                    onTap: () => sheet(c, (x) => _SlipSheet(slip: Map.from(r), runId: runId), full: true),
                    child: Row(children: [
                      Avatar('${r['name']}', size: 44),
                      const SizedBox(width: 12),
                      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${r['name']}', style: Tx.h2, overflow: TextOverflow.ellipsis),
                        Text('${r['designation'] ?? r['role']} • ${r['attendance']['payable_days']}/${r['attendance']['days_in_month']} ${I18n.t('days')}', style: Tx.tiny),
                        const SizedBox(height: 5),
                        Wrap(spacing: 6, runSpacing: 4, children: [
                          if ((r['earnings']['revenue_share'] as num) > 0) Tag('${I18n.t('Share')} ${inr(r['earnings']['revenue_share'])}', color: T.violet),
                          if ((r['earnings']['overtime'] as num) > 0) Tag('OT ${inr(r['earnings']['overtime'])}', color: T.cyan),
                          if ((r['attendance']['loss_of_pay_days'] as num) > 0) Tag('${r['attendance']['loss_of_pay_days']} ${I18n.t('LOP days')}', color: T.red),
                          if ((r['deductions']['loan_emi'] as num) > 0) Tag('EMI ${inr(r['deductions']['loan_emi'])}', color: T.amber),
                        ]),
                      ])),
                      Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                        Text(inr(r['net']), style: Tx.num.copyWith(fontSize: 19)),
                        Text('${I18n.t('Gross')} ${inr(r['gross'])}', style: Tx.tiny),
                      ]),
                      const SizedBox(width: 6),
                      const Icon(Icons.chevron_right_rounded, color: T.faint),
                    ]),
                  ),
                ),
              ),
          ]);
        },
      );
}

class _SlipSheet extends StatelessWidget {
  final Map slip;
  final dynamic runId;
  const _SlipSheet({required this.slip, required this.runId});

  Widget _line(String l, num v, {bool bold = false, Color? color}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(children: [
          Expanded(child: Text(l, style: bold ? Tx.h3 : Tx.small)),
          Text(inr(v), style: (bold ? Tx.h3 : Tx.small).copyWith(color: color, fontWeight: bold ? FontWeight.w900 : FontWeight.w600)),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final e = Map.from(slip['earnings']);
    final dd = Map.from(slip['deductions']);
    final a = Map.from(slip['attendance']);
    return Column(mainAxisSize: MainAxisSize.min, children: [
      SheetHead(title: '${slip['name']}', sub: '${slip['designation'] ?? ''} • ${_monthName(slip['month'])}'),
      Flexible(
        child: ListView(padding: const EdgeInsets.all(18), shrinkWrap: true, children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(gradient: T.gradDeep, borderRadius: BorderRadius.circular(T.rLg)),
            child: Row(children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(I18n.t('NET PAY'), style: Tx.label.copyWith(color: Colors.white.withValues(alpha: .7))),
                Text(inr(slip['net']), style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w900)),
                Text('${slip['net_in_words']}', style: TextStyle(color: Colors.white.withValues(alpha: .75), fontSize: 11)),
              ])),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text('${a['payable_days']}/${a['days_in_month']}', style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w900)),
                Text(I18n.t('payable days'), style: TextStyle(color: Colors.white.withValues(alpha: .75), fontSize: 11)),
              ]),
            ]),
          ),
          const SizedBox(height: 14),
          Surface(title: I18n.t('Earnings'), child: Column(children: [
            _line(I18n.t('Basic'), e['basic']), _line(I18n.t('House rent allowance'), e['hra']), _line(I18n.t('Conveyance'), e['conveyance']), _line(I18n.t('Medical allowance'), e['medical']), _line(I18n.t('Special allowance'), e['special']),
            if ((e['overtime'] as num) > 0) _line(I18n.t('Overtime'), e['overtime']),
            if ((e['revenue_share'] as num) > 0) _line(I18n.t('Revenue share'), e['revenue_share']),
            for (final x in (e['adjustments'] as List)) _line('${x['label']}', x['amount']),
            const Divider(color: T.line),
            _line(I18n.t('Gross earnings'), slip['gross'], bold: true),
          ])),
          const SizedBox(height: 12),
          Surface(title: I18n.t('Deductions'), child: Column(children: [
            _line(I18n.t('Provident fund'), dd['pf']), _line(I18n.t('ESI'), dd['esi']), _line(I18n.t('Professional tax'), dd['professional_tax']), _line(I18n.t('Income tax (TDS)'), dd['tds']),
            if ((dd['loan_emi'] as num) > 0) _line(I18n.t('Loan / advance recovery'), dd['loan_emi']),
            for (final x in (dd['other'] as List)) _line('${x['label']}', x['amount']),
            const Divider(color: T.line),
            _line(I18n.t('Total deductions'), slip['total_deductions'], bold: true, color: T.red),
          ])),
          if (slip['share'] != null) ...[
            const SizedBox(height: 12),
            Surface(title: I18n.t('Doctor revenue share'), child: Column(children: [
              KV(I18n.t('Model'), '${slip['share']['model']} @ ${slip['share']['rate']}'),
              KV(I18n.t('Consultations'), '${slip['share']['consultations']}'),
              KV(I18n.t('Consultation revenue'), inr(slip['share']['consult_revenue'])),
              KV(I18n.t('Lab referrals'), '${slip['share']['lab_referrals']}'),
            ])),
          ],
          const SizedBox(height: 12),
          Surface(title: I18n.t('Attendance'), child: Column(children: [
            KV(I18n.t('Present'), '${a['present']}'), KV(I18n.t('Paid leave'), '${a['paid_leave']}'), KV(I18n.t('Holidays + weekly off'), '${(a['holiday'] as num) + (a['weekoff'] as num)}'),
            KV(I18n.t('Absent'), '${a['absent']}'), KV(I18n.t('Late marks'), '${a['late_marks']} (${a['late_cut_days']} ${I18n.t('day cut')})'), KV(I18n.t('Overtime'), '${a['overtime_min']} min'),
          ])),
          const SizedBox(height: 12),
          Text('${I18n.t('Employer contribution')}: PF ${inr(slip['employer']['pf'])} • ESI ${inr(slip['employer']['esi'])} • ${I18n.t('Cost to clinic')} ${inr(slip['ctc_month'])}', style: Tx.tiny),
        ]),
      ),
    ]);
  }
}

// ---------------------------------------------------------------- salary structure
class _Structure extends StatelessWidget {
  final VoidCallback onChanged;
  const _Structure({required this.onChanged});

  Future<void> _edit(BuildContext context, Map s) async {
    final gross = TextEditingController(text: '${(s['gross'] as num).round()}');
    final bank = TextEditingController(text: '${s['bank_name'] ?? ''}'), acc = TextEditingController(text: '${s['bank_account'] ?? ''}'), ifsc = TextEditingController(text: '${s['bank_ifsc'] ?? ''}');
    final pan = TextEditingController(text: '${s['pan'] ?? ''}'), uan = TextEditingController(text: '${s['uan'] ?? ''}'), esino = TextEditingController(text: '${s['esi_no'] ?? ''}');
    final cv = TextEditingController(text: '${s['commission_value'] ?? 0}');
    String ctype = '${s['commission_type'] ?? 'fixed'}';
    bool pf = s['pf_applicable'] == 1, esi = s['esi_applicable'] == 1, pt = s['pt_applicable'] == 1, tds = s['tds_applicable'] == 1;
    final isDoc = s['role'] == 'doctor';
    final ok = await sheet<bool>(context, (c) => StatefulBuilder(builder: (c, set) => Column(mainAxisSize: MainAxisSize.min, children: [
      SheetHead(title: '${s['name']}', sub: I18n.t('Salary structure and statutory settings')),
      Flexible(child: ListView(padding: const EdgeInsets.all(18), shrinkWrap: true, children: [
        Field(label: I18n.t('Monthly gross salary'), hint: I18n.t('Basic, HRA and allowances are split automatically'), child: TextField(controller: gross, keyboardType: TextInputType.number)),
        if (isDoc) ...[
          Field(label: I18n.t('Doctor pay model'), child: DropdownButtonFormField<String>(initialValue: ctype, items: [for (final x in const ['fixed', 'percent', 'per_patient']) DropdownMenuItem(value: x, child: Text(x == 'fixed' ? 'Fixed salary' : x == 'percent' ? 'Percent of consultation revenue' : 'Fixed fee per patient'))], onChanged: (v) => set(() => ctype = v!))),
          Field(label: ctype == 'percent' ? I18n.t('Share percent') : I18n.t('Amount per patient'), child: TextField(controller: cv, keyboardType: TextInputType.number)),
        ],
        SwitchListTile(contentPadding: EdgeInsets.zero, title: Text(I18n.t('Provident fund applies')), value: pf, onChanged: (v) => set(() => pf = v)),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: Text(I18n.t('ESI applies (gross up to 21,000)')), value: esi, onChanged: (v) => set(() => esi = v)),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: Text(I18n.t('Professional tax applies')), value: pt, onChanged: (v) => set(() => pt = v)),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: Text(I18n.t('Income tax (TDS) applies')), value: tds, onChanged: (v) => set(() => tds = v)),
        const SizedBox(height: 8),
        Field(label: I18n.t('Bank'), child: TextField(controller: bank)),
        Field(label: I18n.t('Account number'), child: TextField(controller: acc, keyboardType: TextInputType.number)),
        Field(label: 'IFSC', child: TextField(controller: ifsc, textCapitalization: TextCapitalization.characters)),
        Field(label: 'PAN', child: TextField(controller: pan, textCapitalization: TextCapitalization.characters)),
        Field(label: 'UAN (PF)', child: TextField(controller: uan, keyboardType: TextInputType.number)),
        Field(label: I18n.t('ESI number'), child: TextField(controller: esino)),
        const SizedBox(height: 8),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(I18n.t('Save'))),
      ])),
    ])), full: true);
    if (ok == true) {
      try {
        await Api.put('/api/hr/structure/${s['user_id']}', {
          'gross': int.tryParse(gross.text) ?? 0, 'pf_applicable': pf, 'esi_applicable': esi, 'pt_applicable': pt, 'tds_applicable': tds,
          'bank_name': bank.text, 'bank_account': acc.text, 'bank_ifsc': ifsc.text, 'pan': pan.text, 'uan': uan.text, 'esi_no': esino.text,
          if (isDoc) 'commission_type': ctype, if (isDoc) 'commission_value': double.tryParse(cv.text) ?? 0,
        });
        if (context.mounted) toast(context, I18n.t('Saved'));
        onChanged();
      } on ApiError catch (e) { if (context.mounted) toast(context, e.message, error: true); }
    }
  }

  @override
  Widget build(BuildContext context) => Loader<List>(
        load: () async => List.from(await Api.get('/api/hr/structure')),
        builder: (c, l, reload) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final s in l)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Surface(
                padding: const EdgeInsets.all(14),
                child: InkWell(
                  onTap: () => _edit(c, Map.from(s)),
                  child: Row(children: [
                    Avatar('${s['name']}', size: 44),
                    const SizedBox(width: 12),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${s['name']}', style: Tx.h2),
                      Text('${s['designation'] ?? s['role']} • ${s['department'] ?? ''}', style: Tx.tiny),
                      const SizedBox(height: 5),
                      Wrap(spacing: 6, runSpacing: 4, children: [
                        Tag('PF ${s['pf_applicable'] == 1 ? 'on' : 'off'}', color: s['pf_applicable'] == 1 ? T.green : T.muted),
                        Tag('ESI ${s['esi_applicable'] == 1 ? 'on' : 'off'}', color: s['esi_applicable'] == 1 ? T.green : T.muted),
                        Tag('PT ${s['pt_applicable'] == 1 ? 'on' : 'off'}', color: s['pt_applicable'] == 1 ? T.green : T.muted),
                        if (s['role'] == 'doctor') Tag('${s['commission_type']} ${s['commission_value']}', color: T.violet),
                      ]),
                    ])),
                    Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                      Text(s['role'] == 'doctor' && (s['gross'] as num) == 0 ? I18n.t('Revenue share') : inr(s['gross']), style: Tx.num.copyWith(fontSize: 18)),
                      Text(I18n.t('per month'), style: Tx.tiny),
                    ]),
                    const SizedBox(width: 6),
                    const Icon(Icons.edit_outlined, color: T.faint, size: 18),
                  ]),
                ),
              ),
            ),
        ]),
      );
}

// ---------------------------------------------------------------- advances and adjustments
class _Advances extends StatelessWidget {
  final String month;
  final VoidCallback onChanged;
  const _Advances({required this.month, required this.onChanged});

  Future<List> _staff() async => List.from(await Api.get('/api/staff'));

  Future<void> _newAdvance(BuildContext context) async {
    final staff = await _staff();
    final amt = TextEditingController(), emi = TextEditingController(), why = TextEditingController();
    int? uid; String kind = 'advance';
    if (!context.mounted) return;
    final ok = await sheet<bool>(context, (c) => StatefulBuilder(builder: (c, set) => Column(mainAxisSize: MainAxisSize.min, children: [
      SheetHead(title: I18n.t('Give advance or loan'), sub: I18n.t('Recovered from salary every month')),
      Padding(padding: const EdgeInsets.all(18), child: Column(mainAxisSize: MainAxisSize.min, children: [
        Field(label: I18n.t('Staff'), child: DropdownButtonFormField<int>(items: [for (final s in staff) DropdownMenuItem(value: s['id'] as int, child: Text('${s['name']}'))], onChanged: (v) => set(() => uid = v))),
        Field(label: I18n.t('Type'), child: DropdownButtonFormField<String>(initialValue: kind, items: const [DropdownMenuItem(value: 'advance', child: Text('Salary advance')), DropdownMenuItem(value: 'loan', child: Text('Loan in instalments'))], onChanged: (v) => set(() => kind = v!))),
        Field(label: I18n.t('Amount'), child: TextField(controller: amt, keyboardType: TextInputType.number)),
        Field(label: I18n.t('Monthly recovery'), hint: I18n.t('Leave empty to recover in one month'), child: TextField(controller: emi, keyboardType: TextInputType.number)),
        Field(label: I18n.t('Reason'), child: TextField(controller: why)),
        FilledButton(onPressed: uid == null || (int.tryParse(amt.text) ?? 0) <= 0 ? null : () => Navigator.pop(c, true), child: Text(I18n.t('Save'))),
      ])),
    ])));
    if (ok == true) {
      try { await Api.post('/api/hr/advances', {'user_id': uid, 'kind': kind, 'amount': int.parse(amt.text), 'emi': int.tryParse(emi.text), 'reason': why.text}); onChanged(); } on ApiError catch (e) { if (context.mounted) toast(context, e.message, error: true); }
    }
  }

  Future<void> _newAdjustment(BuildContext context) async {
    final staff = await _staff();
    final amt = TextEditingController(), label = TextEditingController();
    int? uid; String kind = 'bonus';
    if (!context.mounted) return;
    final ok = await sheet<bool>(context, (c) => StatefulBuilder(builder: (c, set) => Column(mainAxisSize: MainAxisSize.min, children: [
      SheetHead(title: I18n.t('Bonus or deduction'), sub: '${I18n.t('Added to')} ${_monthName(month)}'),
      Padding(padding: const EdgeInsets.all(18), child: Column(mainAxisSize: MainAxisSize.min, children: [
        Field(label: I18n.t('Staff'), child: DropdownButtonFormField<int>(items: [for (final s in staff) DropdownMenuItem(value: s['id'] as int, child: Text('${s['name']}'))], onChanged: (v) => set(() => uid = v))),
        Field(label: I18n.t('Type'), child: DropdownButtonFormField<String>(initialValue: kind, items: const [
          DropdownMenuItem(value: 'bonus', child: Text('Bonus')), DropdownMenuItem(value: 'incentive', child: Text('Incentive')), DropdownMenuItem(value: 'arrears', child: Text('Arrears')),
          DropdownMenuItem(value: 'reimbursement', child: Text('Reimbursement')), DropdownMenuItem(value: 'penalty', child: Text('Penalty (deduct)')), DropdownMenuItem(value: 'other_deduction', child: Text('Other deduction')),
        ], onChanged: (v) => set(() => kind = v!))),
        Field(label: I18n.t('Label on payslip'), child: TextField(controller: label)),
        Field(label: I18n.t('Amount'), child: TextField(controller: amt, keyboardType: TextInputType.number)),
        FilledButton(onPressed: uid == null || (int.tryParse(amt.text) ?? 0) <= 0 ? null : () => Navigator.pop(c, true), child: Text(I18n.t('Save'))),
      ])),
    ])));
    if (ok == true) {
      try { await Api.post('/api/hr/adjustments', {'user_id': uid, 'month': month, 'kind': kind, 'label': label.text, 'amount': int.parse(amt.text)}); onChanged(); } on ApiError catch (e) { if (context.mounted) toast(context, e.message, error: true); }
    }
  }

  @override
  Widget build(BuildContext context) => Loader<Map>(
        load: () async => {'a': await Api.get('/api/hr/advances'), 'j': await Api.get('/api/hr/adjustments', {'month': month})},
        builder: (c, m, reload) {
          final adv = List.from(m['a']);
          final adj = List.from(m['j']);
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Wrap(spacing: 10, runSpacing: 10, children: [
              FilledButton.icon(onPressed: () => _newAdvance(c), icon: const Icon(Icons.add_card_rounded, size: 18), label: Text(I18n.t('Give advance or loan'))),
              OutlinedButton.icon(onPressed: () => _newAdjustment(c), icon: const Icon(Icons.add_rounded, size: 18), label: Text(I18n.t('Bonus or deduction'))),
            ]),
            SectionHead(I18n.t('Advances and loans')),
            if (adv.isEmpty) Surface(child: Blank(title: I18n.t('No advances'), icon: Icons.credit_score_outlined)) else
              for (final a in adv)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Surface(
                    padding: const EdgeInsets.all(14),
                    child: Row(children: [
                      IconChip(a['kind'] == 'loan' ? Icons.account_balance_outlined : Icons.payments_outlined, color: a['status'] == 'active' ? T.amber : T.green, size: 42),
                      const SizedBox(width: 12),
                      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${a['name']}', style: Tx.h2),
                        Text('${a['kind']} ${inr(a['amount'])} • EMI ${inr(a['emi'])} • ${a['reason'] ?? ''}', style: Tx.tiny),
                        const SizedBox(height: 6),
                        ClipRRect(borderRadius: BorderRadius.circular(6), child: LinearProgressIndicator(value: (a['amount'] as num) == 0 ? 1 : 1 - (a['balance'] as num) / (a['amount'] as num), minHeight: 6, backgroundColor: T.line2, color: T.green)),
                      ])),
                      const SizedBox(width: 12),
                      Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                        Text(inr(a['balance']), style: Tx.num.copyWith(fontSize: 18)),
                        Text(a['status'] == 'active' ? I18n.t('balance') : I18n.t('closed'), style: Tx.tiny),
                      ]),
                      if (a['status'] == 'active') IconButton(tooltip: I18n.t('Close'), onPressed: () async { await Api.post('/api/hr/advances/${a['id']}/close'); onChanged(); }, icon: const Icon(Icons.check_circle_outline_rounded, color: T.green)),
                    ]),
                  ),
                ),
            SectionHead(I18n.t('Bonuses and deductions'), sub: _monthName(month)),
            if (adj.isEmpty) Surface(child: Blank(title: I18n.t('Nothing added for this month'), icon: Icons.card_giftcard_outlined)) else
              Surface(
                padding: const EdgeInsets.all(8),
                child: Column(children: [
                  for (final x in adj)
                    RowTile(
                      leading: IconChip(['penalty', 'other_deduction'].contains(x['kind']) ? Icons.remove_circle_outline_rounded : Icons.add_circle_outline_rounded, color: ['penalty', 'other_deduction'].contains(x['kind']) ? T.red : T.green, size: 38),
                      title: '${x['name']} • ${x['label']}',
                      sub: '${x['kind']}',
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        Text(inr(x['amount']), style: Tx.num.copyWith(fontSize: 16)),
                        IconButton(onPressed: () async { await Api.delete('/api/hr/adjustments/${x['id']}'); onChanged(); }, icon: const Icon(Icons.delete_outline_rounded, color: T.faint, size: 20)),
                      ]),
                    ),
                ]),
              ),
          ]);
        },
      );
}

// ---------------------------------------------------------------- leave and holidays
class _LeaveHolidays extends StatelessWidget {
  final VoidCallback onChanged;
  const _LeaveHolidays({required this.onChanged});

  Future<void> _addHoliday(BuildContext context) async {
    final name = TextEditingController(); DateTime d = DateTime.now();
    final ok = await sheet<bool>(context, (c) => StatefulBuilder(builder: (c, set) => Column(mainAxisSize: MainAxisSize.min, children: [
      SheetHead(title: I18n.t('Add a holiday')),
      Padding(padding: const EdgeInsets.all(18), child: Column(mainAxisSize: MainAxisSize.min, children: [
        Field(label: I18n.t('Name'), child: TextField(controller: name)),
        Field(label: I18n.t('Date'), child: OutlinedButton.icon(onPressed: () async { final p = await showDatePicker(context: c, initialDate: d, firstDate: DateTime(2024), lastDate: DateTime(2035)); if (p != null) set(() => d = p); }, icon: const Icon(Icons.event_rounded, size: 18), label: Text(d.toIso8601String().substring(0, 10)))),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(I18n.t('Save'))),
      ])),
    ])));
    if (ok == true && name.text.isNotEmpty) { await Api.post('/api/hr/holidays', {'date': d.toIso8601String().substring(0, 10), 'name': name.text}); onChanged(); }
  }

  @override
  Widget build(BuildContext context) => Loader<Map>(
        load: () async => {
          'l': await Api.get('/api/leaves'), 'r': await Api.get('/api/hr/regularizations'), 'h': await Api.get('/api/hr/holidays'),
          'b': await Api.get('/api/hr/leave-balance'), 's': await Api.get('/api/staff'),
        },
        builder: (c, m, reload) {
          final leaves = List.from(m['l']).where((x) => x['status'] == 'pending').toList();
          final regs = List.from(m['r']).where((x) => x['status'] == 'pending').toList();
          final hol = List.from(m['h']);
          final bal = List.from(m['b']);
          final staff = List.from(m['s']);
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SectionHead(I18n.t('Leave requests'), sub: I18n.t('Approve or reject. Over-balance leave becomes unpaid.')),
            if (leaves.isEmpty) Surface(child: Blank(title: I18n.t('No pending leave'), icon: Icons.beach_access_outlined)) else
              for (final l in leaves)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Surface(
                    padding: const EdgeInsets.all(14),
                    child: Row(children: [
                      Avatar('${l['name']}', size: 42),
                      const SizedBox(width: 12),
                      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${l['name']}', style: Tx.h2),
                        Text('${l['from_date']} to ${l['to_date']} • ${l['type'] ?? 'casual'}${l['reason'] != null && '${l['reason']}'.isNotEmpty ? ' • ${l['reason']}' : ''}', style: Tx.tiny),
                      ])),
                      IconButton(onPressed: () async { await Api.post('/api/leaves/${l['id']}/decide', {'status': 'rejected'}); onChanged(); }, icon: const Icon(Icons.close_rounded, color: T.red)),
                      FilledButton(onPressed: () async { await Api.post('/api/leaves/${l['id']}/decide', {'status': 'approved'}); onChanged(); }, child: Text(I18n.t('Approve'))),
                    ]),
                  ),
                ),
            SectionHead(I18n.t('Attendance corrections'), sub: I18n.t('Forgot to punch? Staff request, you approve.')),
            if (regs.isEmpty) Surface(child: Blank(title: I18n.t('No corrections waiting'), icon: Icons.edit_calendar_outlined)) else
              for (final r in regs)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Surface(
                    padding: const EdgeInsets.all(14),
                    child: Row(children: [
                      const IconChip(Icons.edit_calendar_outlined, color: T.amber, size: 42),
                      const SizedBox(width: 12),
                      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${r['name']} • ${r['date']}', style: Tx.h2),
                        Text('${r['check_in']} to ${r['check_out']} • ${r['reason'] ?? ''}', style: Tx.tiny),
                      ])),
                      IconButton(onPressed: () async { await Api.post('/api/hr/regularizations/${r['id']}/decide', {'status': 'rejected'}); onChanged(); }, icon: const Icon(Icons.close_rounded, color: T.red)),
                      FilledButton(onPressed: () async { await Api.post('/api/hr/regularizations/${r['id']}/decide', {'status': 'approved'}); onChanged(); }, child: Text(I18n.t('Approve'))),
                    ]),
                  ),
                ),
            SectionHead(I18n.t('Leave balance'), sub: '${DateTime.now().year}'),
            Surface(
              padding: const EdgeInsets.all(8),
              child: Column(children: [
                for (final b in bal)
                  RowTile(
                    leading: Avatar('${b['name']}', size: 36),
                    title: '${b['name']}',
                    trailing: Wrap(spacing: 6, children: [for (final x in (b['balances'] as List)) Tag('${x['type']} ${(x['left'] as num) % 1 == 0 ? (x['left'] as num).toInt() : x['left']}', color: (x['left'] as num) <= 2 ? T.red : T.brand)]),
                  ),
              ]),
            ),
            SectionHead(I18n.t('Holidays'), sub: I18n.t('Paid holidays are not counted as absent'), action: TextButton.icon(onPressed: () => _addHoliday(c), icon: const Icon(Icons.add_rounded, size: 18), label: Text(I18n.t('Add')))),
            Surface(
              padding: const EdgeInsets.all(8),
              child: Column(children: [
                for (final h in hol)
                  RowTile(
                    leading: const IconChip(Icons.celebration_outlined, color: T.violet, size: 36),
                    title: '${h['name']}',
                    sub: '${h['date']}',
                    trailing: IconButton(onPressed: () async { await Api.delete('/api/hr/holidays/${h['id']}'); onChanged(); }, icon: const Icon(Icons.delete_outline_rounded, color: T.faint, size: 20)),
                  ),
              ]),
            ),
            SectionHead(I18n.t('Full and final settlement'), sub: I18n.t('When someone leaves: last salary, leave encashment, gratuity and loan recovery')),
            Surface(
              padding: const EdgeInsets.all(8),
              child: Column(children: [
                for (final s in staff.where((x) => x['role'] != 'admin'))
                  RowTile(
                    leading: Avatar('${s['name']}', size: 36),
                    title: '${s['name']}',
                    sub: '${s['role']}',
                    trailing: TextButton(onPressed: () => _settle(c, Map.from(s)), child: Text(I18n.t('Calculate'))),
                  ),
              ]),
            ),
          ]);
        },
      );

  Future<void> _settle(BuildContext context, Map s) async {
    DateTime d = DateTime.now();
    final p = await showDatePicker(context: context, initialDate: d, firstDate: DateTime(2024), lastDate: DateTime(2035), helpText: '${I18n.t('Last working day')}: ${s['name']}');
    if (p == null || !context.mounted) return;
    try {
      final r = await Api.post('/api/hr/settlement', {'user_id': s['id'], 'last_day': p.toIso8601String().substring(0, 10)});
      if (!context.mounted) return;
      await sheet(context, (c) => Column(mainAxisSize: MainAxisSize.min, children: [
        SheetHead(title: '${I18n.t('Settlement')}: ${s['name']}', sub: '${r['years_of_service']} ${I18n.t('years of service')}'),
        Padding(padding: const EdgeInsets.all(18), child: Column(children: [
          KV(I18n.t('Last month salary'), inr(r['month_salary'])), KV(I18n.t('Leave encashment'), inr(r['leave_encashment'])), KV(I18n.t('Gratuity'), inr(r['gratuity'])), KV(I18n.t('Loan recovered'), inr(r['loan_outstanding_recovered'])),
          const Divider(color: T.line),
          Row(children: [Expanded(child: Text(I18n.t('Total to pay'), style: Tx.h2)), Text(inr(r['net']), style: Tx.num.copyWith(fontSize: 24, color: T.brand))]),
          Align(alignment: Alignment.centerLeft, child: Text('${r['net_in_words']}', style: Tx.tiny)),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: () async { await Api.post('/api/hr/settlements/${r['id']}/close'); if (c.mounted) Navigator.pop(c); if (context.mounted) { toast(context, I18n.t('Settled. The staff login is now closed.')); onChanged(); } },
            icon: const Icon(Icons.task_alt_rounded, size: 18), label: Text(I18n.t('Pay and close staff account')),
          ),
        ])),
      ]));
    } on ApiError catch (e) { if (context.mounted) toast(context, e.message, error: true); }
  }
}

// ---------------------------------------------------------------- documents
class _Documents extends StatelessWidget {
  final VoidCallback onChanged;
  const _Documents({required this.onChanged});

  Future<void> _add(BuildContext context) async {
    final staff = List.from(await Api.get('/api/staff'));
    final title = TextEditingController(), note = TextEditingController(); int? uid; DateTime? exp; String kind = 'licence';
    if (!context.mounted) return;
    final ok = await sheet<bool>(context, (c) => StatefulBuilder(builder: (c, set) => Column(mainAxisSize: MainAxisSize.min, children: [
      SheetHead(title: I18n.t('Add a document'), sub: I18n.t('Licences, certificates, ID proofs')),
      Padding(padding: const EdgeInsets.all(18), child: Column(mainAxisSize: MainAxisSize.min, children: [
        Field(label: I18n.t('Staff'), child: DropdownButtonFormField<int>(items: [for (final s in staff) DropdownMenuItem(value: s['id'] as int, child: Text('${s['name']}'))], onChanged: (v) => set(() => uid = v))),
        Field(label: I18n.t('Type'), child: DropdownButtonFormField<String>(initialValue: kind, items: const [DropdownMenuItem(value: 'licence', child: Text('Licence / registration')), DropdownMenuItem(value: 'certificate', child: Text('Qualification certificate')), DropdownMenuItem(value: 'id', child: Text('ID proof')), DropdownMenuItem(value: 'contract', child: Text('Contract'))], onChanged: (v) => set(() => kind = v!))),
        Field(label: I18n.t('Title'), child: TextField(controller: title)),
        Field(label: I18n.t('Expiry'), child: OutlinedButton.icon(onPressed: () async { final p = await showDatePicker(context: c, initialDate: DateTime.now().add(const Duration(days: 365)), firstDate: DateTime(2024), lastDate: DateTime(2040)); if (p != null) set(() => exp = p); }, icon: const Icon(Icons.event_rounded, size: 18), label: Text(exp == null ? I18n.t('No expiry') : exp!.toIso8601String().substring(0, 10)))),
        FilledButton(onPressed: uid == null || title.text.isEmpty ? null : () => Navigator.pop(c, true), child: Text(I18n.t('Save'))),
      ])),
    ])));
    if (ok == true) { await Api.post('/api/hr/documents', {'user_id': uid, 'title': title.text, 'kind': kind, 'expiry': exp?.toIso8601String().substring(0, 10), 'note': note.text}); onChanged(); }
  }

  @override
  Widget build(BuildContext context) => Loader<List>(
        load: () async => List.from(await Api.get('/api/hr/documents')),
        builder: (c, l, reload) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Align(alignment: Alignment.centerLeft, child: FilledButton.icon(onPressed: () => _add(c), icon: const Icon(Icons.upload_file_rounded, size: 18), label: Text(I18n.t('Add a document')))),
          SectionHead(I18n.t('Credential vault'), sub: I18n.t('Alerts start 90 days before expiry')),
          if (l.isEmpty) Surface(child: Blank(title: I18n.t('No documents'), icon: Icons.folder_open_rounded)) else
            Surface(
              padding: const EdgeInsets.all(8),
              child: Column(children: [
                for (final d in l)
                  RowTile(
                    leading: IconChip(Icons.badge_outlined, color: d['alert'] == 'expired' ? T.red : d['alert'] == 'expiring' ? T.amber : T.brand, size: 38),
                    title: '${d['name']}',
                    sub: '${d['title']}${d['expiry'] != null ? ' • ${I18n.t('expires')} ${d['expiry']}' : ''}',
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      if (d['alert'] != null) Tag('${d['alert']}', color: d['alert'] == 'expired' ? T.red : T.amber, dot: true),
                      IconButton(onPressed: () async { await Api.delete('/api/hr/documents/${d['id']}'); onChanged(); }, icon: const Icon(Icons.delete_outline_rounded, color: T.faint, size: 20)),
                    ]),
                  ),
              ]),
            ),
        ]),
      );
}

// ---------------------------------------------------------------- policy
class _Policy extends StatefulWidget {
  final VoidCallback onChanged;
  const _Policy({required this.onChanged});
  @override
  State<_Policy> createState() => _PolicyState();
}

class _PolicyState extends State<_Policy> {
  Map? p;
  @override
  void initState() { super.initState(); Api.get('/api/hr/policy').then((v) { if (mounted) setState(() => p = Map.from(v)); }); }

  Future<void> _save(Map<String, dynamic> patch) async {
    try { final r = await Api.put('/api/hr/policy', patch); if (mounted) { setState(() => p = Map.from(r)); toast(context, I18n.t('Policy saved. New numbers apply to the next calculation.')); } } on ApiError catch (e) { if (mounted) toast(context, e.message, error: true); }
  }

  Widget _num(String label, String key, {String? hint}) => Field(
        label: label, hint: hint,
        child: TextFormField(initialValue: '${p![key]}', keyboardType: TextInputType.number, onFieldSubmitted: (v) => _save({key: num.tryParse(v) ?? p![key]})),
      );

  @override
  Widget build(BuildContext context) {
    if (p == null) return const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Banner2(icon: Icons.tune_rounded, title: I18n.t('Rates follow current Indian rules'), text: I18n.t('Change a value and press Enter on your keyboard to save it. Ask your CA before changing statutory rates.')),
      const SizedBox(height: 14),
      Surface(title: I18n.t('Provident fund'), child: Column(children: [
        SwitchListTile(contentPadding: EdgeInsets.zero, title: Text(I18n.t('PF enabled')), value: p!['pf_enabled'] == true, onChanged: (v) => _save({'pf_enabled': v})),
        _num(I18n.t('Employee rate %'), 'pf_rate'), _num(I18n.t('Employer rate %'), 'employer_pf_rate'), _num(I18n.t('Wage ceiling'), 'pf_wage_cap', hint: I18n.t('PF is calculated on basic up to this amount')),
      ])),
      const SizedBox(height: 12),
      Surface(title: 'ESI', child: Column(children: [
        SwitchListTile(contentPadding: EdgeInsets.zero, title: Text(I18n.t('ESI enabled')), value: p!['esi_enabled'] == true, onChanged: (v) => _save({'esi_enabled': v})),
        _num(I18n.t('Gross limit'), 'esi_wage_limit'), _num(I18n.t('Employee rate %'), 'esi_emp_rate'), _num(I18n.t('Employer rate %'), 'esi_er_rate'),
      ])),
      const SizedBox(height: 12),
      Surface(title: I18n.t('Attendance rules'), child: Column(children: [
        _num(I18n.t('Overtime multiplier'), 'ot_multiplier'), _num(I18n.t('Overtime starts after (minutes)'), 'ot_after_minutes'),
        _num(I18n.t('Late grace (minutes)'), 'late_grace_min'), _num(I18n.t('Late marks that cut one day'), 'late_per_deduction_days'),
      ])),
      const SizedBox(height: 12),
      Surface(title: I18n.t('Income tax (TDS)'), child: Column(children: [
        SwitchListTile(contentPadding: EdgeInsets.zero, title: Text(I18n.t('TDS enabled')), value: p!['tds_enabled'] == true, onChanged: (v) => _save({'tds_enabled': v})),
        _num(I18n.t('Standard deduction'), 'std_deduction'), _num(I18n.t('Rebate limit'), 'rebate_limit'), _num(I18n.t('Cess %'), 'cess'),
      ])),
      const SizedBox(height: 12),
      Surface(title: I18n.t('Salary split for new staff'), child: Column(children: [
        _num(I18n.t('Basic as % of gross'), 'basic_pct_of_gross'), _num(I18n.t('HRA as % of basic'), 'hra_pct_of_basic'), _num(I18n.t('Gratuity after years'), 'gratuity_years'),
      ])),
    ]);
  }
}

// ================================================================ staff self service
/// What every staff member sees under "My pay": this month's estimate, leave balance,
/// loans, payslips, and forms to apply for leave or correct a missed punch.
class MyPayScreen extends StatefulWidget {
  const MyPayScreen({super.key});
  @override
  State<MyPayScreen> createState() => _MyPayScreenState();
}

class _MyPayScreenState extends State<MyPayScreen> {
  int tick = 0;

  Future<void> _applyLeave(BuildContext context) async {
    DateTime from = DateTime.now(), to = DateTime.now();
    String type = 'casual';
    final why = TextEditingController();
    final ok = await sheet<bool>(context, (c) => StatefulBuilder(builder: (c, set) => Column(mainAxisSize: MainAxisSize.min, children: [
      SheetHead(title: I18n.t('Apply for leave'), sub: I18n.t('Your manager gets it right away')),
      Padding(padding: const EdgeInsets.all(18), child: Column(mainAxisSize: MainAxisSize.min, children: [
        Field(label: I18n.t('Type'), child: DropdownButtonFormField<String>(initialValue: type, items: const [DropdownMenuItem(value: 'casual', child: Text('Casual leave')), DropdownMenuItem(value: 'sick', child: Text('Sick leave')), DropdownMenuItem(value: 'earned', child: Text('Earned leave')), DropdownMenuItem(value: 'unpaid', child: Text('Unpaid leave'))], onChanged: (v) => set(() => type = v!))),
        Row(children: [
          Expanded(child: Field(label: I18n.t('From'), child: OutlinedButton(onPressed: () async { final p = await showDatePicker(context: c, initialDate: from, firstDate: DateTime.now().subtract(const Duration(days: 30)), lastDate: DateTime(2035)); if (p != null) set(() { from = p; if (to.isBefore(p)) to = p; }); }, child: Text(from.toIso8601String().substring(0, 10))))),
          const SizedBox(width: 10),
          Expanded(child: Field(label: I18n.t('To'), child: OutlinedButton(onPressed: () async { final p = await showDatePicker(context: c, initialDate: to, firstDate: from, lastDate: DateTime(2035)); if (p != null) set(() => to = p); }, child: Text(to.toIso8601String().substring(0, 10))))),
        ]),
        Field(label: I18n.t('Reason'), child: TextField(controller: why)),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(I18n.t('Send request'))),
      ])),
    ])));
    if (ok == true) {
      try {
        final r = await Api.post('/api/hr/leave-apply', {'from_date': from.toIso8601String().substring(0, 10), 'to_date': to.toIso8601String().substring(0, 10), 'type': type, 'reason': why.text});
        if (context.mounted) toast(context, r['converted_to_unpaid'] == true ? I18n.t('Not enough balance. Sent as unpaid leave.') : I18n.t('Leave request sent'));
        setState(() => tick++);
      } on ApiError catch (e) { if (context.mounted) toast(context, e.message, error: true); }
    }
  }

  Future<void> _fixPunch(BuildContext context) async {
    DateTime day = DateTime.now().subtract(const Duration(days: 1));
    final inT = TextEditingController(text: '10:00'), outT = TextEditingController(text: '19:00'), why = TextEditingController();
    final ok = await sheet<bool>(context, (c) => StatefulBuilder(builder: (c, set) => Column(mainAxisSize: MainAxisSize.min, children: [
      SheetHead(title: I18n.t('Missed a punch?'), sub: I18n.t('Ask for a correction. It is added after approval.')),
      Padding(padding: const EdgeInsets.all(18), child: Column(mainAxisSize: MainAxisSize.min, children: [
        Field(label: I18n.t('Date'), child: OutlinedButton(onPressed: () async { final p = await showDatePicker(context: c, initialDate: day, firstDate: DateTime.now().subtract(const Duration(days: 45)), lastDate: DateTime.now()); if (p != null) set(() => day = p); }, child: Text(day.toIso8601String().substring(0, 10)))),
        Row(children: [
          Expanded(child: Field(label: I18n.t('In time'), child: TextField(controller: inT))), const SizedBox(width: 10),
          Expanded(child: Field(label: I18n.t('Out time'), child: TextField(controller: outT))),
        ]),
        Field(label: I18n.t('Reason'), child: TextField(controller: why)),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(I18n.t('Send request'))),
      ])),
    ])));
    if (ok == true) {
      try { await Api.post('/api/hr/regularizations', {'date': day.toIso8601String().substring(0, 10), 'check_in': inT.text, 'check_out': outT.text, 'reason': why.text}); if (context.mounted) toast(context, I18n.t('Request sent')); setState(() => tick++); } on ApiError catch (e) { if (context.mounted) toast(context, e.message, error: true); }
    }
  }

  @override
  Widget build(BuildContext context) => KeyedSubtree(
        key: ValueKey(tick),
        child: Loader<Map>(
          load: () async => Map.from(await Api.get('/api/hr/me')),
          builder: (c, m, reload) {
            final est = Map.from(m['estimate'] ?? {});
            final a = Map.from(m['this_month']);
            final leave = List.from(m['leave'] ?? []);
            final loans = List.from(m['loans'] ?? []);
            final slips = List.from(m['payslips'] ?? []);
            final hol = List.from(m['next_holidays'] ?? []);
            return PageScroll(maxWidth: 820, children: [
              PageHead(crumb: I18n.t('Me'), title: I18n.t('My pay'), sub: '${m['designation'] ?? m['role']} • ${m['department'] ?? ''}'),
              Container(
                decoration: BoxDecoration(gradient: T.gradDeep, borderRadius: BorderRadius.circular(T.rXl), boxShadow: T.lift),
                padding: const EdgeInsets.all(22),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${I18n.t('THIS MONTH SO FAR')} • ${_monthName(_month(DateTime.now()))}', style: Tx.label.copyWith(color: Colors.white.withValues(alpha: .7))),
                  const SizedBox(height: 6),
                  Text(inr(est['net']), style: const TextStyle(color: Colors.white, fontSize: 36, fontWeight: FontWeight.w900, letterSpacing: -1.2)),
                  const SizedBox(height: 4),
                  Text('${I18n.t('Estimated take-home')} • ${I18n.t('Gross')} ${inr(est['gross'])} • ${I18n.t('Deductions')} ${inr(est['total_deductions'])}', style: TextStyle(color: Colors.white.withValues(alpha: .78), fontSize: 12)),
                  const SizedBox(height: 14),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    _chip('${a['present']} ${I18n.t('days present')}'),
                    _chip('${a['late_marks']} ${I18n.t('late marks')}'),
                    if ((a['overtime_min'] as num) > 0) _chip('${a['overtime_min']} min OT'),
                  ]),
                ]),
              ),
              const SizedBox(height: 14),
              Wrap(spacing: 10, runSpacing: 10, children: [
                FilledButton.icon(onPressed: () => _applyLeave(c), icon: const Icon(Icons.beach_access_rounded, size: 18), label: Text(I18n.t('Apply for leave'))),
                OutlinedButton.icon(onPressed: () => _fixPunch(c), icon: const Icon(Icons.edit_calendar_outlined, size: 18), label: Text(I18n.t('Missed a punch?'))),
              ]),
              SectionHead(I18n.t('Leave balance')),
              Row(children: [
                for (final l in leave)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: Surface(
                        padding: const EdgeInsets.all(14),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('${l['type']}'.toUpperCase(), style: Tx.label),
                          const SizedBox(height: 4),
                          Text('${(l['left'] as num) % 1 == 0 ? (l['left'] as num).toInt() : l['left']}', style: Tx.num.copyWith(fontSize: 26, color: (l['left'] as num) <= 2 ? T.red : T.brand)),
                          Text('${I18n.t('of')} ${(l['allotted'] as num).toInt()} ${I18n.t('left')}', style: Tx.tiny),
                        ]),
                      ),
                    ),
                  ),
              ]),
              if (loans.isNotEmpty) ...[
                SectionHead(I18n.t('Advance or loan')),
                for (final l in loans)
                  Surface(
                    padding: const EdgeInsets.all(14),
                    child: Row(children: [
                      const IconChip(Icons.account_balance_outlined, color: T.amber, size: 42),
                      const SizedBox(width: 12),
                      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('${l['reason'] ?? l['kind']}', style: Tx.h2), Text('${I18n.t('Monthly recovery')} ${inr(l['emi'])}', style: Tx.tiny)])),
                      Column(crossAxisAlignment: CrossAxisAlignment.end, children: [Text(inr(l['balance']), style: Tx.num.copyWith(fontSize: 18)), Text(I18n.t('balance'), style: Tx.tiny)]),
                    ]),
                  ),
              ],
              SectionHead(I18n.t('Payslips')),
              if (slips.isEmpty) Surface(child: Blank(title: I18n.t('No payslip yet'), body: I18n.t('Your payslip appears here once the clinic finishes the month.'), icon: Icons.receipt_long_outlined)) else
                for (final s in slips)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Surface(
                      padding: const EdgeInsets.all(14),
                      child: InkWell(
                        onTap: () => _open('/api/hr/payslips/${s['id']}/print'),
                        child: Row(children: [
                          const IconChip(Icons.receipt_long_outlined, color: T.brand, size: 42),
                          const SizedBox(width: 12),
                          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(_monthName('${s['month']}'), style: Tx.h2), Text(s['paid'] == 1 ? '${I18n.t('Paid on')} ${s['paid_on']}' : I18n.t('Approved, payment coming'), style: Tx.tiny)])),
                          Text(inr(s['net']), style: Tx.num.copyWith(fontSize: 18)),
                          const SizedBox(width: 6),
                          const Icon(Icons.download_rounded, color: T.faint, size: 20),
                        ]),
                      ),
                    ),
                  ),
              if (hol.isNotEmpty) ...[
                SectionHead(I18n.t('Next holidays')),
                Surface(padding: const EdgeInsets.all(8), child: Column(children: [for (final h in hol) RowTile(leading: const IconChip(Icons.celebration_outlined, color: T.violet, size: 36), title: '${h['name']}', sub: '${h['date']}')])),
              ],
            ]);
          },
        ),
      );

  Widget _chip(String t) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: .14), borderRadius: BorderRadius.circular(30)),
        child: Text(t, style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w700)),
      );
}

// ---------------------------------------------------------------- automatic engine
/// The engine builds last month's payroll on its own from biometric punches.
/// These are the switches an admin uses to keep or change that behaviour.
class _AutomationCard extends StatelessWidget {
  final Map state;
  final Future<void> Function()? onChanged;
  const _AutomationCard({required this.state, this.onChanged});
  @override
  Widget build(BuildContext context) {
    final pol = Map.from(state['policy'] ?? {});
    final due = state['due_run'] == null ? null : Map.from(state['due_run']);
    final on = pol['auto_enabled'] == true;
    final bio = Map.from(state['biometric'] ?? {});
    Future<void> save(Map body) async {
      await Api.post('/api/hr/automation', body);
      if (onChanged != null) await onChanged!();
    }
    return Surface(
      title: I18n.t('Automatic salary engine'),
      sub: on
          ? '${I18n.t('Runs on day')} ${pol['auto_run_day']} • ${I18n.t('next')} ${state['next_run_on']}'
          : I18n.t('Off. Payroll is created by hand only.'),
      action: Tag(on ? I18n.t('ON') : I18n.t('OFF'), color: on ? T.green : T.red, dot: true),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(
          '${I18n.t('Biometric punches')}: ${bio['c'] ?? 0}${bio['last'] != null ? ' • ${I18n.t('last')} ${bio['last']}' : ''}. '
          '${I18n.t('Attendance feeds the salary automatically, so overtime and late marks are real.')}',
          style: Tx.small.copyWith(color: T.muted),
        ),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          _Switch(label: I18n.t('Build monthly payroll automatically'), value: on, onChanged: (v) => save({'auto_enabled': v})),
          _Switch(label: I18n.t('Approve without me'), value: pol['auto_approve'] == true, onChanged: (v) => save({'auto_approve': v})),
          _Switch(label: I18n.t('Message staff on pay day'), value: pol['auto_notify'] == true, onChanged: (v) => save({'auto_notify': v})),
          _Switch(label: I18n.t('Add earned leave monthly'), value: pol['auto_leave_accrual'] == true, onChanged: (v) => save({'auto_leave_accrual': v})),
        ]),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 8, children: [
          OutlinedButton.icon(
            onPressed: () => save({'run_now': true}),
            icon: const Icon(Icons.bolt_rounded, size: 18),
            label: Text(I18n.t('Run the engine now')),
          ),
          if (due != null) Tag('${_monthName('${state['due_month']}')} • ${due['status']}', color: due['status'] == 'draft' ? T.amber : T.green),
        ]),
      ]),
    );
  }
}

class _Switch extends StatelessWidget {
  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;
  const _Switch({required this.label, required this.value, required this.onChanged});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(12, 2, 6, 2),
        decoration: BoxDecoration(color: T.brandSofter, borderRadius: BorderRadius.circular(30), border: Border.all(color: T.line)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(label, style: Tx.small.copyWith(fontWeight: FontWeight.w600)),
          Switch(value: value, onChanged: onChanged, materialTapTargetSize: MaterialTapTargetSize.shrinkWrap),
        ]),
      );
}

// ---------------------------------------------------------------- manual attendance
/// Month grid: green present, amber late, pink absent. Tap a day to fix the punch
/// by hand; manual entries feed the salary exactly like biometric ones.
class _Attendance extends StatelessWidget {
  final String month;
  final VoidCallback onChanged;
  const _Attendance({required this.month, required this.onChanged});
  @override
  Widget build(BuildContext context) => Loader<Map>(
        load: () async => Map.from(await Api.get('/api/hr/attendance', {'month': month})),
        builder: (c, d, reload) {
          final days = (d['days'] as num).toInt();
          final staff = List.from(d['staff'] ?? []);
          final holidays = {for (final h in List.from(d['holidays'] ?? [])) h['date']: h['name']};
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Surface(
              title: '${I18n.t('Attendance')} • ${_monthName(month)}',
              sub: I18n.t('Tap any day to fix the punch or mark the person absent'),
              child: Wrap(spacing: 14, runSpacing: 6, children: [
                Tag(I18n.t('Present'), color: T.green, dot: true),
                Tag(I18n.t('Late'), color: T.amber, dot: true),
                Tag(I18n.t('Absent'), color: T.red, dot: true),
                Tag(I18n.t('Holiday'), color: T.brand, dot: true),
              ]),
            ),
            const SizedBox(height: 12),
            Surface(
              padding: const EdgeInsets.all(10),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  headingRowHeight: 40,
                  dataRowMinHeight: 42,
                  dataRowMaxHeight: 46,
                  columnSpacing: 6,
                  columns: [
                    const DataColumn(label: Text('Staff')),
                    for (var i = 1; i <= days; i++) DataColumn(label: Text('$i', style: Tx.tiny.copyWith(fontWeight: FontWeight.w800))),
                  ],
                  rows: [
                    for (final p in staff)
                      DataRow(cells: [
                        DataCell(SizedBox(width: 150, child: Text('${p['name']}', style: Tx.small.copyWith(fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis))),
                        for (var i = 1; i <= days; i++) DataCell(_dayCell(context, p, month, i, Map.from(p['days'] ?? {}), holidays, reload)),
                      ]),
                  ],
                ),
              ),
            ),
          ]);
        },
      );

  Widget _dayCell(BuildContext context, Map person, String month, int day, Map days, Map holidays, Future<void> Function() reload) {
    final date = '$month-${day.toString().padLeft(2, '0')}';
    final cell = days[date] == null ? null : Map.from(days[date]);
    final late = (cell?['late_min'] ?? 0) > 15;
    final color = cell != null ? (late ? T.amber : T.green) : (holidays.containsKey(date) ? T.brandSoft : T.line2);
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: () => _edit(context, person, date, cell, reload),
      child: Container(width: 22, height: 22, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(6), border: Border.all(color: T.line))),
    );
  }

  Future<void> _edit(BuildContext context, Map person, String date, Map? cell, Future<void> Function() reload) async {
    final inn = TextEditingController(text: cell?['check_in'] ?? '10:00');
    final out = TextEditingController(text: cell?['check_out'] ?? '19:00');
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (c) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(c).bottom),
        child: Container(
          decoration: const BoxDecoration(color: Colors.white, borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
          padding: const EdgeInsets.all(20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SheetHead(title: '${person['name']}', sub: '$date • ${cell == null ? I18n.t('No punch on this day') : '${cell['check_in']} → ${cell['check_out'] ?? '--'} (${cell['source']})'}'),
            Row(children: [
              Expanded(child: Field(label: I18n.t('Punch in'), child: TextField(controller: inn, decoration: const InputDecoration(hintText: '10:00')))),
              const SizedBox(width: 12),
              Expanded(child: Field(label: I18n.t('Punch out'), child: TextField(controller: out, decoration: const InputDecoration(hintText: '19:00')))),
            ]),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: () async {
                await Api.post('/api/hr/attendance', {'user_id': person['user_id'], 'date': date, 'check_in': inn.text.trim(), 'check_out': out.text.trim()});
                if (c.mounted) Navigator.pop(c);
                toast(context, I18n.t('Attendance saved'));
                await reload(); onChanged();
              },
              icon: const Icon(Icons.check_rounded),
              label: Text(I18n.t('Save punch')),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () async {
                await Api.post('/api/hr/attendance', {'user_id': person['user_id'], 'date': date, 'clear': true});
                if (c.mounted) Navigator.pop(c);
                toast(context, I18n.t('Marked absent'));
                await reload(); onChanged();
              },
              icon: const Icon(Icons.person_off_outlined),
              label: Text(I18n.t('Mark absent')),
            ),
          ]),
        ),
      ),
    );
  }
}

// ================================================================ people & life journey
String _tenure(num? y) => y == null ? '—' : (y < 1 ? '${(y * 12).round()} mo' : '$y yr');

/// Everyone who works here, from housekeeping to consultant, with the engine's
/// current opinion of each person (attendance, warnings, tenure) on one screen.
class _People extends StatelessWidget {
  final ValueChanged<int> onOpen;
  const _People({required this.onOpen});

  @override
  Widget build(BuildContext context) => Loader<Map>(load: () async {
        final wl = Map.from(await Api.get('/api/hr/watchlist'));
        final people = Map.from(await Api.get('/api/hr/people'));
        return {'watch': wl, 'people': people};
      }, builder: (c, d, r) {
        final wl = Map.from(d['watch'] ?? {});
        final sev = Map.from(wl['severity'] ?? {});
        final alerts = List.from(wl['alerts'] ?? []);
        final people = List.from(Map.from(d['people'] ?? {})['people'] ?? []);
        final byKind = Map.from(wl['by_kind'] ?? {});
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          LayoutBuilder(builder: (c, box) {
            final cols = box.maxWidth > 900 ? 3 : 1;
            final w = (box.maxWidth - (cols - 1) * 12) / cols;
            Widget tile(String l, num v, IconData i, Color col) => SizedBox(width: w, child: StatTile(label: l, value: '$v', icon: i, color: col));
            return Wrap(spacing: 12, runSpacing: 12, children: [
              tile(I18n.t('Critical'), (sev['critical'] ?? 0) as num, Icons.error_outline_rounded, T.red),
              tile(I18n.t('Warnings'), (sev['warning'] ?? 0) as num, Icons.warning_amber_rounded, T.amber),
              tile(I18n.t('Heads up'), (sev['info'] ?? 0) as num, Icons.info_outline_rounded, T.brand),
            ]);
          }),
          const SizedBox(height: 14),
          LayoutBuilder(builder: (c, box) {
            final wide = box.maxWidth > 860;
            final sevCard = Surface(
              title: I18n.t('What needs attention'),
              sub: I18n.t('Open alerts right now'),
              child: Pie(slices: [
                PieSlice(I18n.t('Critical'), ((sev['critical'] ?? 0) as num).toDouble(), T.red),
                PieSlice(I18n.t('Warnings'), ((sev['warning'] ?? 0) as num).toDouble(), T.amber),
                PieSlice(I18n.t('Heads up'), ((sev['info'] ?? 0) as num).toDouble(), T.brand),
              ], centre: '${alerts.length}', sub: I18n.t('alerts'), format: (v) => '${v.round()}'),
            );
            final kindCard = Surface(
              title: I18n.t('Alerts by reason'),
              sub: I18n.t('Where the problems cluster'),
              child: byKind.isEmpty
                  ? Blank(title: I18n.t('Nobody is flagged'), icon: Icons.check_circle_outline_rounded)
                  : Pie(slices: [for (var i = 0; i < byKind.length; i++) PieSlice('${byKind.keys.elementAt(i)}'.replaceAll('_', ' '), (byKind.values.elementAt(i) as num).toDouble(), [T.brand, T.green, T.amber, T.violet, T.cyan, T.red][i % 6])], centre: '${byKind.length}', sub: I18n.t('reasons'), format: (v) => '${v.round()}'),
            );
            return wide ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: sevCard), const SizedBox(width: 14), Expanded(child: kindCard)]) : Column(children: [sevCard, const SizedBox(height: 12), kindCard]);
          }),
          const SizedBox(height: 14),
          Surface(
            title: I18n.t('Watchlist'),
            sub: I18n.t('Tap a person to see their journey'),
            child: alerts.isEmpty
                ? Blank(title: I18n.t('Everyone is on track'), icon: Icons.verified_rounded)
                : Column(children: [
                    for (final a in alerts.take(12))
                      InkWell(
                        onTap: () => onOpen(a['user_id'] as int),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Row(children: [
                            Tag('${a['severity']}', color: a['severity'] == 'critical' ? T.red : a['severity'] == 'warning' ? T.amber : T.brand, dot: true),
                            const SizedBox(width: 10),
                            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text('${a['name']} · ${a['title']}', style: Tx.small.copyWith(fontWeight: FontWeight.w700, color: T.ink)),
                              Text('${a['detail'] ?? ''}', style: Tx.tiny.copyWith(color: T.muted), maxLines: 2, overflow: TextOverflow.ellipsis),
                            ])),
                            const Icon(Icons.chevron_right_rounded, color: T.muted),
                          ]),
                        ),
                      ),
                  ]),
          ),
          const SizedBox(height: 14),
          Surface(
            title: I18n.t('Team'),
            sub: I18n.t('Every role, with attendance and warnings'),
            child: LayoutBuilder(builder: (c, box) {
              final cols = box.maxWidth > 900 ? 3 : box.maxWidth > 560 ? 2 : 1;
              final w = (box.maxWidth - (cols - 1) * 12) / cols;
              return Wrap(spacing: 12, runSpacing: 12, children: [
                for (final p in people)
                  SizedBox(
                    width: w,
                    child: InkWell(
                      onTap: () => onOpen(p['id'] as int),
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(color: T.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: T.line)),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Row(children: [
                            Avatar('${p['name']}', size: 40),
                            const SizedBox(width: 10),
                            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text('${p['name']}', style: Tx.small.copyWith(fontWeight: FontWeight.w800, color: T.ink), maxLines: 1, overflow: TextOverflow.ellipsis),
                              Text('${p['designation'] ?? p['role']}', style: Tx.tiny.copyWith(color: T.muted), maxLines: 1, overflow: TextOverflow.ellipsis),
                            ])),
                            Donut(value: ((Map.from(p['attendance'] ?? {})['pct'] ?? 0) as num) / 100, centre: '${Map.from(p['attendance'] ?? {})['pct'] ?? 0}%', color: ((Map.from(p['attendance'] ?? {})['pct'] ?? 0) as num) >= 85 ? T.green : T.amber, size: 52),
                          ]),
                          const SizedBox(height: 8),
                          Text('${_tenure(p['tenure_years'] as num?)} here · ${inr(p['gross'] as num?)}/mo', style: Tx.tiny.copyWith(color: T.muted)),
                          const SizedBox(height: 8),
                          Wrap(spacing: 6, runSpacing: 6, children: [
                            if (p['on_leave_today'] == true) Tag(I18n.t('on leave'), color: T.cyan, dot: true),
                            if ((Map.from(p['warnings'] ?? {})['critical'] ?? 0) > 0) Tag('${Map.from(p['warnings'])['critical']} ${I18n.t('critical')}', color: T.red, dot: true),
                            if ((Map.from(p['warnings'] ?? {})['warning'] ?? 0) > 0) Tag('${Map.from(p['warnings'])['warning']} ${I18n.t('warning')}', color: T.amber, dot: true),
                            if ((Map.from(p['warnings'] ?? {})['total'] ?? 0) == 0) Tag(I18n.t('on track'), color: T.green, dot: true),
                          ]),
                        ]),
                      ),
                    ),
                  ),
              ]);
            }),
          ),
        ]);
      });
}

/// One person's whole time here: profile, KPIs, graphs, timeline, appraisals,
/// training and warnings, with the admin actions that move the journey on.
class _Journey extends StatelessWidget {
  final int uid;
  final VoidCallback onBack;
  final VoidCallback onChanged;
  const _Journey({required this.uid, required this.onBack, required this.onChanged});

  Future<void> _form(BuildContext c, String kind, Map j) async {
    final name = '${Map.from(j['profile'] ?? {})['name']}';
    if (kind == 'event') {
      final title = TextEditingController();
      final detail = TextEditingController();
      final ok = await showDialog<bool>(context: c, builder: (c) => AlertDialog(
        title: Text(I18n.t('Add a life event')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: title, decoration: InputDecoration(labelText: I18n.t('What happened'))),
          TextField(controller: detail, decoration: InputDecoration(labelText: I18n.t('Detail'))),
        ]),
        actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: Text(I18n.t('Cancel'))), FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(I18n.t('Save')))],
      ));
      if (ok == true && title.text.trim().isNotEmpty) {
        await Api.post('/api/hr/people/$uid/event', {'kind': 'note', 'title': title.text.trim(), 'detail': detail.text.trim()});
        onChanged();
      }
    } else if (kind == 'appraisal') {
      final score = TextEditingController(text: '4');
      final goals = TextEditingController();
      final ok = await showDialog<bool>(context: c, builder: (c) => AlertDialog(
        title: Text(I18n.t('Appraisal for $name')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: score, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: I18n.t('Score out of 5'))),
          TextField(controller: goals, decoration: InputDecoration(labelText: I18n.t('Goals for next six months'))),
        ]),
        actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: Text(I18n.t('Cancel'))), FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(I18n.t('Save')))],
      ));
      if (ok == true) {
        await Api.post('/api/hr/appraisals', {'user_id': uid, 'period': '${DateTime.now().year}-H2', 'score': double.tryParse(score.text) ?? 4, 'rating': (double.tryParse(score.text) ?? 4) >= 4 ? 'Exceeds' : 'Meets', 'goals': goals.text.trim()});
        onChanged();
      }
    } else {
      final title = TextEditingController();
      final detail = TextEditingController();
      final ok = await showDialog<bool>(context: c, builder: (c) => AlertDialog(
        title: Text(I18n.t('Warning for $name')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: title, decoration: InputDecoration(labelText: I18n.t('What is the issue'))),
          TextField(controller: detail, decoration: InputDecoration(labelText: I18n.t('What was discussed'))),
        ]),
        actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: Text(I18n.t('Cancel'))), FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(I18n.t('Save')))],
      ));
      if (ok == true && title.text.trim().isNotEmpty) {
        await Api.post('/api/hr/warnings', {'user_id': uid, 'severity': 'warning', 'title': title.text.trim(), 'detail': detail.text.trim()});
        onChanged();
      }
    }
  }

  @override
  Widget build(BuildContext context) => Loader<Map>(load: () async => Map.from(await Api.get('/api/hr/people/$uid')), builder: (c, j, r) {
        final p = Map.from(j['profile'] ?? {});
        final st = Map.from(p['structure'] ?? {});
        final k = Map.from(j['kpis'] ?? {});
        final trend = List.from(j['trend'] ?? []);
        final timeline = List.from(j['timeline'] ?? []);
        final charts = Map.from(j['charts'] ?? {});
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Surface(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              TextButton.icon(onPressed: onBack, icon: const Icon(Icons.arrow_back_rounded, size: 18), label: Text(I18n.t('Back to team'))),
              const SizedBox(height: 4),
              Row(children: [
                Avatar('${p['name']}', size: 56),
                const SizedBox(width: 12),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${p['name']}', style: Tx.h1),
                  Text('${st['designation'] ?? p['role']} · ${st['department'] ?? ''} · ${st['employment'] ?? 'permanent'}', style: Tx.small.copyWith(color: T.muted)),
                  Text('${I18n.t('joined')} ${st['joined_on'] ?? '—'} · ${_tenure(p['tenure_years'] as num?)} · ${inr(st['gross'] as num?)}/${I18n.t('mo')}', style: Tx.tiny.copyWith(color: T.muted)),
                ])),
              ]),
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: [
                OutlinedButton.icon(onPressed: () => _form(context, 'event', j), icon: const Icon(Icons.add_rounded, size: 18), label: Text(I18n.t('Add event'))),
                OutlinedButton.icon(onPressed: () => _form(context, 'appraisal', j), icon: const Icon(Icons.workspace_premium_outlined, size: 18), label: Text(I18n.t('Appraisal'))),
                OutlinedButton.icon(onPressed: () => _form(context, 'warning', j), icon: const Icon(Icons.warning_amber_rounded, size: 18), label: Text(I18n.t('Warning'))),
              ]),
            ]),
          ),
          const SizedBox(height: 14),
          LayoutBuilder(builder: (c, box) {
            final cols = box.maxWidth > 900 ? 4 : box.maxWidth > 560 ? 2 : 1;
            final w = (box.maxWidth - (cols - 1) * 12) / cols;
            Widget tile(String l, String v, IconData i, Color col, String s) => SizedBox(width: w, child: StatTile(label: l, value: v, icon: i, color: col, sub: s));
            return Wrap(spacing: 12, runSpacing: 12, children: [
              tile(I18n.t('Attendance'), '${k['pct'] ?? 0}%', Icons.event_available_rounded, T.green, '${k['present'] ?? 0}/${k['working_days'] ?? 0} ${I18n.t('days')}'),
              tile(I18n.t('Late marks'), '${k['late_marks'] ?? 0}', Icons.schedule_rounded, T.amber, I18n.t('this month')),
              tile(I18n.t('Overtime'), '${k['overtime_h'] ?? 0}h', Icons.timer_outlined, T.violet, I18n.t('this month')),
              tile(I18n.t('Open warnings'), '${k['open_warnings'] ?? 0}', Icons.flag_outlined, T.red, I18n.t('needs a look')),
            ]);
          }),
          const SizedBox(height: 14),
          LayoutBuilder(builder: (c, box) {
            final wide = box.maxWidth > 860;
            final att = Surface(
              title: I18n.t('Attendance, last 6 months'),
              sub: I18n.t('Days present each month'),
              child: BarsMini(values: [for (final t in trend) ((t['present'] ?? 0) as num).toDouble()], labels: [for (final t in trend) '${t['month']}'.substring(5)], height: 150),
            );
            final pun = Surface(
              title: I18n.t('Punctuality'),
              sub: I18n.t('This month'),
              child: Pie(slices: [for (final s in List.from(charts['punctuality'] ?? [])) PieSlice('${s['label']}', ((s['value'] ?? 0) as num).toDouble(), '${s['label']}' == 'Late' ? T.amber : T.green)], centre: '${k['late_marks'] ?? 0}', sub: I18n.t('late'), format: (v) => '${v.round()} d'),
            );
            return wide ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: att), const SizedBox(width: 14), Expanded(child: pun)]) : Column(children: [att, const SizedBox(height: 12), pun]);
          }),
          const SizedBox(height: 14),
          LayoutBuilder(builder: (c, box) {
            final wide = box.maxWidth > 860;
            final pay = Surface(
              title: I18n.t('Salary, last 6 months'),
              sub: I18n.t('Net paid'),
              child: BarsMini(values: [for (final t in trend) ((t['net'] ?? 0) as num).toDouble()], labels: [for (final t in trend) '${t['month']}'.substring(5)], color: T.violet, height: 150),
            );
            final leave = Surface(
              title: I18n.t('Leave taken'),
              sub: I18n.t('By type this year'),
              child: Pie(slices: [for (var i = 0; i < List.from(charts['leave'] ?? []).length; i++) PieSlice('${List.from(charts['leave'])[i]['label']}', ((List.from(charts['leave'])[i]['value'] ?? 0) as num).toDouble(), [T.brand, T.green, T.amber, T.violet, T.cyan][i % 5])], centre: '${k['leave_used'] ?? 0}', sub: I18n.t('days'), format: (v) => '${v.round()}'),
            );
            return wide ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: pay), const SizedBox(width: 14), Expanded(child: leave)]) : Column(children: [pay, const SizedBox(height: 12), leave]);
          }),
          const SizedBox(height: 14),
          Surface(
            title: I18n.t('Life journey'),
            sub: I18n.t('Everything that happened, newest first'),
            child: timeline.isEmpty
                ? Blank(title: I18n.t('Nothing recorded yet'), body: I18n.t('Add the joining date and the story builds itself.'), icon: Icons.timeline_rounded)
                : Column(children: [
                    for (final e in timeline.take(40))
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 7),
                        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Container(width: 9, height: 9, margin: const EdgeInsets.only(top: 5), decoration: BoxDecoration(color: '${e['kind']}'.startsWith('warning') ? T.amber : '${e['source']}' == 'payroll' ? T.brand : T.green, shape: BoxShape.circle)),
                          const SizedBox(width: 10),
                          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text('${e['title']}', style: Tx.small.copyWith(fontWeight: FontWeight.w700, color: T.ink)),
                            if ('${e['detail'] ?? ''}'.isNotEmpty) Text('${e['detail']}', style: Tx.tiny.copyWith(color: T.muted), maxLines: 2, overflow: TextOverflow.ellipsis),
                          ])),
                          Text('${e['date']}', style: Tx.tiny.copyWith(color: T.muted)),
                        ]),
                      ),
                  ]),
          ),
          const SizedBox(height: 14),
          LayoutBuilder(builder: (c, box) {
            final wide = box.maxWidth > 860;
            final ap = Surface(
              title: I18n.t('Appraisals'),
              child: List.from(j['appraisals'] ?? []).isEmpty
                  ? Text(I18n.t('No appraisal yet.'), style: Tx.small.copyWith(color: T.muted))
                  : Column(children: [
                      for (final a in List.from(j['appraisals'] ?? []))
                        Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Row(children: [
                          Tag('${a['rating'] ?? ''}', color: T.green, dot: true), const SizedBox(width: 8),
                          Expanded(child: Text('${a['period'] ?? ''}${a['goals'] != null ? ' · ${a['goals']}' : ''}', style: Tx.small.copyWith(color: T.ink2))),
                          Text('${a['score'] ?? ''}', style: Tx.small.copyWith(fontWeight: FontWeight.w800)),
                        ])),
                    ]),
            );
            final tr = Surface(
              title: I18n.t('Training'),
              child: List.from(j['trainings'] ?? []).isEmpty
                  ? Text(I18n.t('No training logged.'), style: Tx.small.copyWith(color: T.muted))
                  : Column(children: [
                      for (final t in List.from(j['trainings'] ?? []))
                        Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Row(children: [
                          const Icon(Icons.school_outlined, size: 16, color: T.brand), const SizedBox(width: 8),
                          Expanded(child: Text('${t['title']}', style: Tx.small.copyWith(color: T.ink2))),
                          Text('${t['completed_on'] ?? ''}', style: Tx.tiny.copyWith(color: T.muted)),
                        ])),
                    ]),
            );
            return wide ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: ap), const SizedBox(width: 14), Expanded(child: tr)]) : Column(children: [ap, const SizedBox(height: 12), tr]);
          }),
          const SizedBox(height: 14),
          Surface(
            title: I18n.t('Warnings and notes'),
            child: List.from(j['warnings'] ?? []).isEmpty
                ? Text(I18n.t('Clean record.'), style: Tx.small.copyWith(color: T.muted))
                : Column(children: [
                    for (final w in List.from(j['warnings'] ?? []))
                      Padding(padding: const EdgeInsets.symmetric(vertical: 7), child: Row(children: [
                        Tag('${w['severity']}', color: '${w['severity']}' == 'critical' ? T.red : '${w['severity']}' == 'warning' ? T.amber : T.brand, dot: true),
                        const SizedBox(width: 8),
                        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('${w['title']}', style: Tx.small.copyWith(fontWeight: FontWeight.w700, color: T.ink)),
                          if ('${w['detail'] ?? ''}'.isNotEmpty) Text('${w['detail']}', style: Tx.tiny.copyWith(color: T.muted)),
                        ])),
                        Text('${w['raised_on']}', style: Tx.tiny.copyWith(color: T.muted)),
                        if ('${w['status']}' == 'open')
                          IconButton(icon: const Icon(Icons.check_circle_outline_rounded, size: 18, color: T.green), onPressed: () async { await Api.post('/api/hr/warnings/${w['id']}/ack'); onChanged(); }),
                      ])),
                  ]),
          ),
        ]);
      });
}
