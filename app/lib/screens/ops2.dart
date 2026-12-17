// Second wave of ops tabs: compliance registers, lab quality, money truth,
// patient acquisition and the reliability console.
import 'package:flutter/material.dart';
import '../core.dart';
import '../design.dart';
import '../i18n.dart';
import 'ops.dart' show openDocUrl;
import 'fixdesk.dart';
import 'wave5.dart';

Future<void> _open(BuildContext c, String path) async => openDocUrl(c, path);

// ================================ compliance =================================
class ComplianceTab extends StatefulWidget {
  const ComplianceTab({super.key});
  @override
  State<ComplianceTab> createState() => _ComplianceTabState();
}

class _ComplianceTabState extends State<ComplianceTab> {
  Future<Map> _load() async => {
        'alerts': await Api.get('/api/compliance/alerts'),
        'auto': await Api.get('/api/compliance/autoclave'),
        'bmw': await Api.get('/api/compliance/bmw'),
        'lic': await Api.get('/api/compliance/licences'),
        'dpdp': await Api.get('/api/dpdp/summary'),
      };

  Future<void> _sheet(BuildContext c, Future<void> Function() reload, {required String kind}) async {
    final a = TextEditingController();
    final b = TextEditingController();
    final d = TextEditingController();
    final title = kind == 'auto'
        ? I18n.t('Autoclave cycle')
        : kind == 'bmw'
            ? I18n.t('Waste handover')
            : kind == 'lic'
                ? I18n.t('Add licence')
                : I18n.t('Data request');
    await showModalBottomSheet(
      context: c,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(20, 18, 20, MediaQuery.of(ctx).viewInsets.bottom + 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SheetHead(title: title),
          const SizedBox(height: 12),
          if (kind == 'auto') ...[
            Field(label: I18n.t('Cycle number'), child: TextField(controller: a, decoration: const InputDecoration(hintText: 'C-2026-041'))),
            Field(label: I18n.t('Temperature / pressure / minutes'), child: TextField(controller: b, decoration: const InputDecoration(hintText: '134 / 2.1 / 30'))),
            Field(label: I18n.t('Operator'), child: TextField(controller: d)),
          ] else if (kind == 'bmw') ...[
            Field(label: I18n.t('Category'), child: TextField(controller: a, decoration: const InputDecoration(hintText: 'Yellow'))),
            Field(label: I18n.t('Weight (kg)'), child: TextField(controller: b, keyboardType: TextInputType.number)),
            Field(label: I18n.t('Vendor and manifest number'), child: TextField(controller: d, decoration: const InputDecoration(hintText: 'BioMed • M-9931'))),
          ] else if (kind == 'lic') ...[
            Field(label: I18n.t('Licence name'), child: TextField(controller: a, decoration: const InputDecoration(hintText: 'Clinical Establishment'))),
            Field(label: I18n.t('Number'), child: TextField(controller: b)),
            Field(label: I18n.t('Expires on (YYYY-MM-DD)'), child: TextField(controller: d, decoration: const InputDecoration(hintText: '2027-03-31'))),
          ] else ...[
            Field(label: I18n.t('Request'), child: TextField(controller: a, decoration: const InputDecoration(hintText: 'access / correction / erasure'))),
            Field(label: I18n.t('Details'), child: TextField(controller: b)),
          ],
          FilledButton(
            onPressed: () async {
              try {
                if (kind == 'auto') {
                  final parts = b.text.split('/');
                  await Api.post('/api/compliance/autoclave', {
                    'cycle_no': a.text,
                    'temperature': double.tryParse(parts.isNotEmpty ? parts[0].trim() : '') ?? 134,
                    'pressure': parts.length > 1 ? double.tryParse(parts[1].trim()) : 2.1,
                    'minutes': parts.length > 2 ? int.tryParse(parts[2].trim()) : 30,
                    'operator': d.text,
                  });
                } else if (kind == 'bmw') {
                  await Api.post('/api/compliance/bmw', {'category': a.text, 'weight_kg': double.tryParse(b.text) ?? 0, 'vendor': d.text});
                } else if (kind == 'lic') {
                  await Api.post('/api/compliance/licences', {'name': a.text, 'number': b.text, 'expires_on': d.text});
                } else {
                  await Api.post('/api/dpdp/requests', {'type': a.text, 'details': b.text});
                }
                if (ctx.mounted) Navigator.pop(ctx);
                await reload();
              } catch (e) {
                if (ctx.mounted) toast(ctx, '$e', error: true);
              }
            },
            child: Text(I18n.t('Save')),
          ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Loader<Map>(load: _load, builder: (c, m, reload) {
        final al = Map.from(m['alerts'] ?? {});
        final lic = List.from(al['licences'] ?? []);
        final dpdp = Map.from(m['dpdp'] ?? {});
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Surface(
            title: I18n.t('Licence expiry'),
            sub: I18n.t('Fire NOC, pollution and bio-medical waste authorisation, clinical establishment, drug licence'),
            action: OutlinedButton.icon(onPressed: () => _sheet(c, reload, kind: 'lic'), icon: const Icon(Icons.add_rounded, size: 16), label: Text(I18n.t('Add'))),
            child: lic.isEmpty
                ? Blank(title: I18n.t('No licences tracked'), body: I18n.t('Add each licence with its expiry date and the clinic will warn you 30 days before.'), icon: Icons.verified_user_outlined)
                : Column(children: [
                    for (final l in lic)
                      Row(children: [
                        Icon((l['alert'] == 'expired') ? Icons.error_rounded : Icons.schedule_rounded, size: 17, color: l['alert'] == 'expired' ? T.red : T.amber),
                        const SizedBox(width: 8),
                        Expanded(child: Text('${l['name']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5))),
                        Text('${l['expires_on']} • ${l['days']} ${I18n.t('days')}', style: Tx.tiny),
                      ]),
                  ]),
          ),
          const SizedBox(height: 14),
          Surface(
            title: I18n.t('Autoclave register'),
            sub: al['autoclave_stale'] == true ? I18n.t('No cycle logged in 3 days') : I18n.t('Last cycle on record'),
            action: OutlinedButton.icon(onPressed: () => _sheet(c, reload, kind: 'auto'), icon: const Icon(Icons.add_rounded, size: 16), label: Text(I18n.t('Log cycle'))),
            child: Column(children: [
              for (final r in List.from(m['auto'] ?? []).take(5))
                Row(children: [
                  const Icon(Icons.check_circle_outline_rounded, size: 16, color: T.green),
                  const SizedBox(width: 8),
                  Expanded(child: Text('${r['cycle_no']} • ${r['temperature']}°C • ${r['minutes']} min', style: Tx.small)),
                  Text('${r['run_on']}', style: Tx.tiny),
                ]),
            ]),
          ),
          const SizedBox(height: 14),
          Surface(
            title: I18n.t('Bio-medical waste handover'),
            sub: al['bmw_stale'] == true ? I18n.t('No handover logged in 3 days') : I18n.t('Vendor manifest on record'),
            action: OutlinedButton.icon(onPressed: () => _sheet(c, reload, kind: 'bmw'), icon: const Icon(Icons.add_rounded, size: 16), label: Text(I18n.t('Log handover'))),
            child: Column(children: [
              for (final r in List.from(m['bmw'] ?? []).take(5))
                Row(children: [
                  const Icon(Icons.delete_outline_rounded, size: 16, color: T.violet),
                  const SizedBox(width: 8),
                  Expanded(child: Text('${r['category']} • ${r['weight_kg']} kg ${r['manifest_no'] ?? ''}', style: Tx.small)),
                  Text('${r['date']}', style: Tx.tiny),
                ]),
            ]),
          ),
          const SizedBox(height: 14),
          Surface(
            title: I18n.t('DPDP data desk'),
            sub: '${dpdp['open_requests'] ?? 0} ${I18n.t('open requests')} • ${dpdp['breaches'] ?? 0} ${I18n.t('breach entries')} • ${dpdp['retention_years'] ?? 7} ${I18n.t('year retention')}',
            action: OutlinedButton.icon(onPressed: () => _sheet(c, reload, kind: 'dpdp'), icon: const Icon(Icons.add_rounded, size: 16), label: Text(I18n.t('Log request'))),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _row(I18n.t('Records past retention'), '${dpdp['records_past_retention'] ?? 0}'),
              _row(I18n.t('Retention cutoff'), '${dpdp['retention_cutoff'] ?? ''}'),
              _row(I18n.t('Data protection officer'), '${(Map.from(dpdp['dpo'] ?? {}))['name'] ?? '—'}'),
            ]),
          ),
        ]);
      });
}

Widget _row(String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(children: [Expanded(child: Text(label, style: Tx.small)), Text(value, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5, color: T.ink))]),
    );

// ================================== quality ==================================
class QualityTab extends StatefulWidget {
  const QualityTab({super.key});
  @override
  State<QualityTab> createState() => _QualityTabState();
}

class _QualityTabState extends State<QualityTab> {
  Future<Map> _load() async => {
        'pending': await Api.get('/api/lab/pending-verification'),
        'critical': await Api.get('/api/lab/critical-log'),
      };

  @override
  Widget build(BuildContext context) => Loader<Map>(load: _load, builder: (c, m, reload) {
        final p = Map.from(m['pending'] ?? {});
        final rows = List.from(p['rows'] ?? []);
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const EarlyWarningCard(),
          const SizedBox(height: 14),
          const LabQcCard(),
          const SizedBox(height: 14),
          const OutsourceCard(),
          const SizedBox(height: 14),
          const DuplicatePatientsCard(),
          const SizedBox(height: 14),
          Surface(
            title: I18n.t('Reports awaiting sign-off'),
            sub: '${p['awaiting_verify'] ?? 0} ${I18n.t('to verify')} • ${p['awaiting_authorise'] ?? 0} ${I18n.t('to authorise')}',
            child: rows.isEmpty
                ? Blank(title: I18n.t('Nothing pending'), body: I18n.t('Every reported test has been verified and authorised.'), icon: Icons.verified_outlined)
                : Column(children: [
                    for (final r in rows.take(12))
                      Row(children: [
                        Icon(r['authorised_at'] != null ? Icons.verified_rounded : r['verified_at'] != null ? Icons.pending_actions_rounded : Icons.science_outlined,
                            size: 17, color: r['authorised_at'] != null ? T.green : r['verified_at'] != null ? T.amber : T.muted),
                        const SizedBox(width: 8),
                        Expanded(child: Text('${r['patient']} • ${r['test_name']}', style: Tx.small, overflow: TextOverflow.ellipsis)),
                        if (r['verified_at'] == null)
                          TextButton(onPressed: () async { await Api.post('/api/lab/orders/${r['id']}/verify'); await reload(); }, child: Text(I18n.t('Verify')))
                        else if (r['authorised_at'] == null)
                          TextButton(onPressed: () async { try { await Api.post('/api/lab/orders/${r['id']}/authorise'); await reload(); } catch (e) { if (c.mounted) toast(c, '$e', error: true); } }, child: Text(I18n.t('Authorise'))),
                        IconButton(onPressed: () => _open(c, '/api/lab/orders/${r['id']}/report.pdf'), icon: const Icon(Icons.picture_as_pdf_outlined, size: 18)),
                      ]),
                  ]),
          ),
          const SizedBox(height: 14),
          Surface(
            title: I18n.t('Critical value call-backs'),
            sub: I18n.t('Who was told, when, and what they read back'),
            child: List.from(m['critical'] ?? []).isEmpty
                ? Blank(title: I18n.t('No critical call-backs'), body: I18n.t('When a result crosses a danger line, log the call here with the read-back.'), icon: Icons.phone_in_talk_outlined)
                : Column(children: [
                    for (final r in List.from(m['critical'] ?? []).take(10))
                      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${r['test_name']} • ${r['critical_called_to']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
                        Text('"${r['critical_readback']}" • ${r['by_name'] ?? ''} • ${r['critical_called_at']}', style: Tx.tiny),
                        const Divider(height: 14),
                      ]),
                  ]),
          ),
        ]);
      });
}

// ============================== money truth ==================================
class MoneyTruthTab extends StatefulWidget {
  const MoneyTruthTab({super.key});
  @override
  State<MoneyTruthTab> createState() => _MoneyTruthTabState();
}

class _MoneyTruthTabState extends State<MoneyTruthTab> {
  Future<Map> _load() async => {
        'cn': await Api.get('/api/credit-notes'),
        'claims': await Api.get('/api/claims/aging'),
        'panels': await Api.get('/api/panels/aging'),
        'reg': await Api.get('/api/doctor-payouts/register'),
      };

  @override
  Widget build(BuildContext context) => Loader<Map>(load: _load, builder: (c, m, reload) {
        final cn = Map.from(m['cn'] ?? {});
        final claims = Map.from(m['claims'] ?? {});
        final panels = Map.from(m['panels'] ?? {});
        final reg = Map.from(m['reg'] ?? {});
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const CashShiftCard(),
          const SizedBox(height: 14),
          const PurchaseOrderCard(),
          const SizedBox(height: 14),
          Surface(
            title: I18n.t('Credit notes and refunds'),
            sub: '${cn['rows'] == null ? 0 : List.from(cn['rows']).length} ${I18n.t('notes')} • ${inr(cn['total'] ?? 0)}',
            child: List.from(cn['rows'] ?? []).isEmpty
                ? Blank(title: I18n.t('No refunds this month'), body: I18n.t('A refund creates a numbered GST credit note against the bill.'), icon: Icons.receipt_long_outlined)
                : Column(children: [
                    for (final r in List.from(cn['rows'] ?? []).take(8))
                      Row(children: [
                        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('${r['note_no']} • ${inr(r['total'])}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
                          Text('${r['patient'] ?? ''} • ${r['reason']}', style: Tx.tiny, overflow: TextOverflow.ellipsis),
                        ])),
                        IconButton(onPressed: () => _open(c, '/api/credit-notes/${r['id']}/pdf'), icon: const Icon(Icons.picture_as_pdf_outlined, size: 18)),
                      ]),
                  ]),
          ),
          const SizedBox(height: 14),
          Surface(
            title: I18n.t('Claim ageing'),
            sub: '${inr(claims['total'] ?? 0)} ${I18n.t('outstanding')}',
            child: Column(children: [
              for (final k in ['0-30', '31-60', '61-90', '90+'])
                _row('$k ${I18n.t('days')}', inr((Map.from(claims['buckets'] ?? {}))[k] ?? 0)),
            ]),
          ),
          const SizedBox(height: 14),
          Surface(
            title: I18n.t('Panel ageing'),
            sub: '${inr(panels['total'] ?? 0)} ${I18n.t('unpaid by panels')}',
            child: List.from(panels['rows'] ?? []).isEmpty
                ? Blank(title: I18n.t('No panel dues'), body: I18n.t('Corporate and TPA bills that are still unpaid appear here by age.'), icon: Icons.business_center_outlined)
                : Column(children: [
                    for (final p in List.from(panels['rows'] ?? []))
                      _row('${p['panel']} • ${p['invoices']} ${I18n.t('bills')}', inr(p['outstanding'])),
                  ]),
          ),
          const SizedBox(height: 14),
          Surface(
            title: I18n.t('Doctor payouts and 194J TDS'),
            sub: '${reg['fy'] ?? ''} • ${I18n.t('gross')} ${inr(reg['gross'] ?? 0)} • TDS ${inr(reg['tds'] ?? 0)}',
            action: OutlinedButton.icon(
              onPressed: () async {
                try { await Api.post('/api/doctor-payouts/run', {}); await reload(); if (c.mounted) toast(c, I18n.t('Payout run saved')); } catch (e) { if (c.mounted) toast(c, '$e', error: true); }
              },
              icon: const Icon(Icons.play_arrow_rounded, size: 16),
              label: Text(I18n.t('Run payouts')),
            ),
            child: Column(children: [
              for (final r in List.from(reg['rows'] ?? []).take(8))
                Row(children: [
                  Expanded(child: Text('${r['name']} • ${r['month']}', style: Tx.small)),
                  Text('${inr(r['gross'])} / TDS ${inr(r['tds'])}', style: Tx.tiny),
                  IconButton(onPressed: () => _open(c, '/api/doctor-payouts/${r['id']}/statement.pdf'), icon: const Icon(Icons.picture_as_pdf_outlined, size: 18)),
                ]),
              const SizedBox(height: 6),
              OutlinedButton.icon(onPressed: () => _open(c, '/api/finance/tds26q'), icon: const Icon(Icons.table_chart_outlined, size: 16), label: Text(I18n.t('Download 26Q CSV'))),
            ]),
          ),
        ]);
      });
}

// ================================= growth ====================================
class GrowthTab extends StatefulWidget {
  const GrowthTab({super.key});
  @override
  State<GrowthTab> createState() => _GrowthTabState();
}

class _GrowthTabState extends State<GrowthTab> {
  final url = TextEditingController();
  Future<Map> _load() async => {
        'acq': await Api.get('/api/reports/acquisition'),
        'rev': await Api.get('/api/reviews/asks'),
      };

  @override
  Widget build(BuildContext context) => Loader<Map>(load: _load, builder: (c, m, reload) {
        final acq = Map.from(m['acq'] ?? {});
        final rev = Map.from(m['rev'] ?? {});
        final rows = List.from(acq['by_source'] ?? []);
        final maxRev = rows.fold<num>(1, (a, r) => (r['revenue'] as num? ?? 0) > a ? (r['revenue'] as num) : a);
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Surface(
            title: I18n.t('Where patients come from'),
            sub: '${acq['new_patients'] ?? 0} ${I18n.t('new')} • ${acq['visits'] ?? 0} ${I18n.t('visits')} • ${acq['repeat_rate'] ?? 0}% ${I18n.t('repeat')}',
            child: Column(children: [
              for (final r in rows)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(children: [
                    SizedBox(width: 92, child: Text('${r['source']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12))),
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: LinearProgressIndicator(
                          value: ((r['revenue'] as num? ?? 0) / maxRev).clamp(0.02, 1).toDouble(),
                          minHeight: 9,
                          backgroundColor: T.line2,
                          valueColor: const AlwaysStoppedAnimation(T.brand),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text('${r['patients']} • ${inr(r['revenue'] ?? 0)}', style: Tx.tiny),
                  ]),
                ),
            ]),
          ),
          const SizedBox(height: 14),
          Surface(
            title: I18n.t('Google review asks'),
            sub: '${rev['sent'] ?? 0} ${I18n.t('sent')}',
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Field(label: I18n.t('Review link'), child: TextField(controller: url, decoration: const InputDecoration(hintText: 'https://g.page/r/...'))),
              Row(children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () async { await Api.post('/api/reviews/settings', {'url': url.text.trim()}); await reload(); if (c.mounted) toast(c, I18n.t('Saved')); },
                    child: Text(I18n.t('Save link')),
                  ),
                ),
              ]),
              const SizedBox(height: 8),
              for (final r in List.from(rev['rows'] ?? []).take(6))
                Row(children: [
                  const Icon(Icons.star_outline_rounded, size: 16, color: T.amber),
                  const SizedBox(width: 8),
                  Expanded(child: Text('${r['patient'] ?? ''}', style: Tx.small)),
                  Text('${r['sent_on']}', style: Tx.tiny),
                ]),
            ]),
          ),
        ]);
      });
}

// =============================== reliability =================================
class ReliabilityTab extends StatefulWidget {
  const ReliabilityTab({super.key});
  @override
  State<ReliabilityTab> createState() => _ReliabilityTabState();
}

class _ReliabilityTabState extends State<ReliabilityTab> {
  Future<Map> _load() async => {
        'mon': await Api.get('/api/monitor/status'),
        'st': await Api.get('/api/admin/storage/stats'),
        'err': await Api.get('/api/security/errors'),
        'dev': await Api.get('/api/security/devices'),
        '2fa': await Api.get('/api/security/2fa'),
      };

  @override
  Widget build(BuildContext context) => Loader<Map>(load: _load, builder: (c, m, reload) {
        final mon = Map.from(m['mon'] ?? {});
        final last = Map.from(mon['last'] ?? {});
        final checks = Map.from(last['checks'] ?? {});
        final st = Map.from(m['st'] ?? {});
        final errs = List.from(m['err'] ?? []);
        final devs = List.from(m['dev'] ?? []);
        final two = Map.from(m['2fa'] ?? {});
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Surface(
            title: I18n.t('Health right now'),
            sub: '${I18n.t('heartbeat')} ${mon['heartbeat'] ?? '—'}',
            action: OutlinedButton.icon(onPressed: reload, icon: const Icon(Icons.refresh_rounded, size: 16), label: Text(I18n.t('Check'))),
            child: Column(children: [
              _row(I18n.t('Database read'), '${checks['db'] ?? '—'} (${checks['db_ms'] ?? 0} ms)'),
              _row(I18n.t('Database write'), '${checks['write'] ?? '—'}'),
              _row(I18n.t('Disk free'), '${checks['disk_free_gb'] ?? '—'} GB'),
              _row(I18n.t('Backup age'), '${checks['backup_age_hours'] ?? '—'} ${I18n.t('hours')}'),
              _row(I18n.t('Stuck messages'), '${checks['stuck_messages'] ?? 0}'),
              _row(I18n.t('Errors last hour'), '${checks['errors_last_hour'] ?? 0}'),
              if (List.from(last['alerts'] ?? []).isNotEmpty)
                Container(
                  margin: const EdgeInsets.only(top: 8),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: T.redSoft, borderRadius: BorderRadius.circular(10)),
                  child: Text('${List.from(last['alerts']).join(' • ')}', style: const TextStyle(fontSize: 11.5, color: T.heartDark, fontWeight: FontWeight.w700)),
                ),
            ]),
          ),
          const SizedBox(height: 14),
          Surface(
            title: I18n.t('Files and database size'),
            sub: '${st['files'] ?? 0} ${I18n.t('files on disk')} • ${(((st['file_bytes'] ?? 0) as num) / 1048576).toStringAsFixed(1)} MB',
            action: OutlinedButton.icon(
              onPressed: () async {
                try { final r = await Api.post('/api/admin/storage/migrate', {'limit': 200}); await reload(); if (c.mounted) toast(c, '${I18n.t('Moved')} ${r['moved']} ${I18n.t('files')}'); } catch (e) { if (c.mounted) toast(c, '$e', error: true); }
              },
              icon: const Icon(Icons.drive_file_move_outline, size: 16),
              label: Text(I18n.t('Migrate')),
            ),
            child: Column(children: [
              _row(I18n.t('Database size'), '${(((st['db_bytes'] ?? 0) as num) / 1048576).toStringAsFixed(1)} MB'),
              _row(I18n.t('Old blobs in database'), '${st['legacy_blobs'] ?? 0}'),
            ]),
          ),
          const SizedBox(height: 14),
          Surface(
            title: I18n.t('Second factor for the owner'),
            sub: two['enabled'] == true
                ? I18n.t('On: an authenticator code is asked after the password. Free, works offline.')
                : I18n.t('Off. It is free: a TOTP code from any authenticator app, no SMS, no paid service.'),
            action: OutlinedButton.icon(
              onPressed: () async {
                if (two['enabled'] == true) {
                  final code = TextEditingController();
                  final ok = await showDialog<bool>(context: c, builder: (x) => AlertDialog(
                    title: Text(I18n.t('Turn off 2FA')),
                    content: TextField(controller: code, decoration: const InputDecoration(labelText: 'Code')),
                    actions: [TextButton(onPressed: () => Navigator.pop(x, false), child: Text(I18n.t('Cancel'))), FilledButton(onPressed: () => Navigator.pop(x, true), child: Text(I18n.t('Turn off')))],
                  ));
                  if (ok == true) {
                    try { await Api.post('/api/security/2fa/disable', {'code': code.text.trim()}); await reload(); if (c.mounted) toast(c, I18n.t('Turned off')); } catch (e) { if (c.mounted) toast(c, '$e', error: true); }
                  }
                  return;
                }
                try {
                  final setup = Map.from(await Api.post('/api/security/2fa/setup', {}));
                  if (!c.mounted) return;
                  final code = TextEditingController();
                  final ok = await showDialog<bool>(context: c, builder: (x) => AlertDialog(
                    title: Text(I18n.t('Add to your authenticator app')),
                    content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(I18n.t('Open Google Authenticator, Authy or any TOTP app and add this key:')),
                      const SizedBox(height: 8),
                      SelectableText('${setup['secret']}', style: const TextStyle(fontWeight: FontWeight.w800, letterSpacing: 1.2)),
                      const SizedBox(height: 10),
                      Text(I18n.t('Then type the 6 digit code it shows:')),
                      const SizedBox(height: 6),
                      TextField(controller: code, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '123456')),
                    ])),
                    actions: [TextButton(onPressed: () => Navigator.pop(x, false), child: Text(I18n.t('Cancel'))), FilledButton(onPressed: () => Navigator.pop(x, true), child: Text(I18n.t('Switch on')))],
                  ));
                  if (ok != true) return;
                  final r = Map.from(await Api.post('/api/security/2fa/enable', {'code': code.text.trim()}));
                  await reload();
                  if (!c.mounted) return;
                  final codes = List.from(r['recovery_codes'] ?? []);
                  showDialog(context: c, builder: (x) => AlertDialog(
                    title: Text(I18n.t('Save these recovery codes')),
                    content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(I18n.t('Each works once if the phone is lost:')),
                      const SizedBox(height: 8),
                      SelectableText(codes.join('\n'), style: const TextStyle(fontWeight: FontWeight.w700, height: 1.5)),
                    ])),
                    actions: [FilledButton(onPressed: () => Navigator.pop(x), child: Text(I18n.t('Done')))],
                  ));
                } catch (e) {
                  if (c.mounted) toast(c, '$e', error: true);
                }
              },
              icon: Icon(two['enabled'] == true ? Icons.lock_rounded : Icons.lock_open_rounded, size: 16),
              label: Text(two['enabled'] == true ? I18n.t('Turn off') : I18n.t('Switch on')),
            ),
            child: _row(I18n.t('Cost'), I18n.t('Rs 0: TOTP is computed on the phone, nothing is sent')),
          ),
          const SizedBox(height: 14),
          const OffsiteBackupCard(),
          const SizedBox(height: 14),
          const AuditChainCard(),
          const SizedBox(height: 14),
          const LeaveCard(),
          const SizedBox(height: 14),
          const AuditDiffsCard(),
          const SizedBox(height: 14),
          Surface(
            title: I18n.t('Signed-in devices'),
            sub: I18n.t('Every phone and computer that has logged in. Sign out everywhere if one is lost.'),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final d in devs.take(6))
                Row(children: [
                  const Icon(Icons.devices_other_rounded, size: 16, color: T.muted),
                  const SizedBox(width: 8),
                  Expanded(child: Text('${d['name']} • ${d['label'] ?? ''}', style: Tx.tiny, overflow: TextOverflow.ellipsis)),
                  Text('${d['last_seen']}', style: Tx.tiny),
                ]),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () async {
                  final ok = await showDialog<bool>(context: c, builder: (x) => AlertDialog(
                    title: Text(I18n.t('Log out everywhere?')),
                    content: Text(I18n.t('Every phone and computer will have to log in again.')),
                    actions: [TextButton(onPressed: () => Navigator.pop(x, false), child: Text(I18n.t('Cancel'))), FilledButton(onPressed: () => Navigator.pop(x, true), child: Text(I18n.t('Log out all')))],
                  ));
                  if (ok == true) { await Api.post('/api/security/logout-all'); if (c.mounted) toast(c, I18n.t('Done. Please log in again.')); }
                },
                icon: const Icon(Icons.logout_rounded, size: 16),
                label: Text(I18n.t('Log out all devices')),
              ),
            ]),
          ),
          const SizedBox(height: 14),
          Surface(
            title: I18n.t('Recent server errors'),
            sub: '${errs.length}',
            action: errs.isEmpty ? null : TextButton(onPressed: () async { await Api.delete('/api/security/errors'); await reload(); }, child: Text(I18n.t('Clear'))),
            child: errs.isEmpty
                ? Blank(title: I18n.t('No errors logged'), body: I18n.t('Anything that breaks on the server lands here with the path and the user.'), icon: Icons.check_circle_outline_rounded)
                : Column(children: [
                    for (final e in errs.take(8))
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          const Icon(Icons.bug_report_outlined, size: 15, color: T.red),
                          const SizedBox(width: 8),
                          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text('${e['message']}', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700), maxLines: 2, overflow: TextOverflow.ellipsis),
                            Text('${e['method'] ?? ''} ${e['path'] ?? ''} • ${e['created_at']}', style: Tx.tiny),
                          ])),
                        ]),
                      ),
                  ]),
          ),
        ]);
      });
}
