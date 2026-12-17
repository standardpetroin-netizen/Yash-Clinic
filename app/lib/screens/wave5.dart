// Wave five: the day-care sheet, lab quality, outsourced tests, staff leave,
// purchase orders, sealed backups and the audit chain. One desk each.
import 'package:flutter/material.dart';
import '../core.dart';
import '../design.dart';
import '../i18n.dart';
import 'ops.dart' show openDocUrl;

// ============================== day-care MAR =================================
class MarSheetCard extends StatefulWidget {
  const MarSheetCard({super.key, this.patientId});
  final int? patientId;
  @override
  State<MarSheetCard> createState() => _MarSheetCardState();
}

class _MarSheetCardState extends State<MarSheetCard> {
  Future<Map> _load() async => Map.from(await Api.get('/api/mar', widget.patientId == null ? null : {'patient_id': '${widget.patientId}'}));

  void _give(BuildContext c, Map patient, Future<void> Function() reload) {
    final drug = TextEditingController();
    final dose = TextEditingController(text: '1 g');
    final batch = TextEditingController();
    final reaction = TextEditingController();
    String route = 'iv';
    final pid = patient['patient_id'] ?? patient['id'];

    Future<void> save(BuildContext c2) async {
      try {
        await Api.post('/api/mar', {
          'patient_id': pid,
          'drug_name': drug.text.trim(),
          'dose': dose.text.trim(),
          'route': route,
          'batch_no': batch.text.trim(),
          'reaction': reaction.text.trim(),
        });
        if (c2.mounted) Navigator.pop(c2);
        await reload();
        if (c.mounted) toast(c, I18n.t('Written on the sheet'));
      } catch (e) {
        if (c2.mounted) toast(c2, '$e', error: true);
      }
    }

    final fields = <Widget>[
      Field(label: I18n.t('Medicine'), child: TextField(controller: drug, decoration: const InputDecoration(hintText: 'Inj Ceftriaxone'))),
      Row(children: [
        Expanded(child: Field(label: I18n.t('Dose'), child: TextField(controller: dose))),
        const SizedBox(width: 10),
        Expanded(
          child: Field(
            label: I18n.t('Route'),
            child: DropdownButtonFormField<String>(
              initialValue: route,
              items: const [
                DropdownMenuItem(value: 'iv', child: Text('IV')),
                DropdownMenuItem(value: 'im', child: Text('IM')),
                DropdownMenuItem(value: 'sc', child: Text('SC')),
                DropdownMenuItem(value: 'oral', child: Text('Oral')),
                DropdownMenuItem(value: 'dressing', child: Text('Dressing')),
              ],
              onChanged: (v) => route = v ?? 'iv',
            ),
          ),
        ),
      ]),
      Field(label: I18n.t('Batch number'), child: TextField(controller: batch)),
      Field(label: I18n.t('Reaction, if any'), hint: I18n.t('Leave blank if nothing happened'), child: TextField(controller: reaction)),
    ];

    showModalBottomSheet(
      context: c,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (c2) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(c2).viewInsets.bottom),
        child: Surface(
          title: I18n.t('Record a medicine given'),
          sub: '${patient['patient_name'] ?? patient['name'] ?? ''}',
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ...fields,
            FilledButton.icon(
              onPressed: () => save(c2),
              icon: const Icon(Icons.check_rounded, size: 18),
              label: Text(I18n.t('Save')),
            ),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Loader<Map>(load: _load, builder: (c, m, reload) {
    final rows = List.from(m['rows'] ?? []);
    return Surface(
      title: I18n.t('Day-care medicines given'),
      sub: '${m['given'] ?? 0} ${I18n.t('today')} • ${m['reactions'] ?? 0} ${I18n.t('reactions')}',
      action: widget.patientId == null
          ? OutlinedButton.icon(onPressed: reload, icon: const Icon(Icons.refresh_rounded, size: 16), label: Text(I18n.t('Refresh')))
          : FilledButton.icon(onPressed: () => _give(c, {'patient_id': widget.patientId}, reload), icon: const Icon(Icons.add_rounded, size: 16), label: Text(I18n.t('Give medicine'))),
      child: rows.isEmpty
          ? Blank(title: I18n.t('Nothing given yet today'), body: I18n.t('Every injection, IV and dressing lands here with the batch and the reaction.', ), icon: Icons.vaccines_outlined)
          : Column(children: [
              for (final r in rows.take(12)) Row(children: [
                Icon(r['reaction'] != null ? Icons.warning_amber_rounded : Icons.check_circle_outline, size: 17, color: r['reaction'] != null ? T.red : T.green),
                const SizedBox(width: 8),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${r['drug_name']} ${r['dose'] ?? ''} · ${(r['route'] ?? '').toString().toUpperCase()}', style: Tx.small),
                  Text('${r['patient_name'] ?? ''} • ${r['batch_no'] ?? '—'} • ${r['given_by_name'] ?? ''}${r['reaction'] != null ? ' • ${r['reaction']}' : ''}', style: Tx.tiny, overflow: TextOverflow.ellipsis),
                ])),
                Text((r['given_at'] ?? '').toString().substring(11, 16), style: Tx.tiny),
              ]),
            ]),
    );
  });
}

// ============================== lab quality ==================================
class LabQcCard extends StatefulWidget {
  const LabQcCard({super.key});
  @override
  State<LabQcCard> createState() => _LabQcCardState();
}

class _LabQcCardState extends State<LabQcCard> {
  Future<Map> _load() async => {'qc': await Api.get('/api/lab/qc'), 'rej': await Api.get('/api/lab/rejections')};

  void _run(BuildContext c, Future<void> Function() reload) {
    final analyte = TextEditingController(text: 'Glucose');
    final value = TextEditingController();
    final mean = TextEditingController(text: '100');
    final sd = TextEditingController(text: '2');

    Future<void> save(BuildContext c2) async {
      try {
        final r = Map.from(await Api.post('/api/lab/qc', {
          'analyte': analyte.text.trim(),
          'value': double.tryParse(value.text) ?? 0,
          'target_mean': double.tryParse(mean.text) ?? 0,
          'target_sd': double.tryParse(sd.text) ?? 0,
        }));
        final v = Map.from(r['verdict'] ?? {});
        if (c2.mounted) Navigator.pop(c2);
        await reload();
        final bad = v['reject'] == true;
        if (c.mounted) toast(c, bad ? I18n.t('Run rejected: do not report these results') : I18n.t('In control'), error: bad);
      } catch (e) {
        if (c2.mounted) toast(c2, '$e', error: true);
      }
    }

    showModalBottomSheet(
      context: c,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (c2) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(c2).viewInsets.bottom),
        child: Surface(
          title: I18n.t('Log a QC run'),
          sub: I18n.t('Westgard rules are applied the moment you save'),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Field(label: I18n.t('Analyte'), child: TextField(controller: analyte)),
            Row(children: [
              Expanded(child: Field(label: I18n.t('Value'), child: TextField(controller: value, keyboardType: TextInputType.number))),
              const SizedBox(width: 10),
              Expanded(child: Field(label: I18n.t('Mean'), child: TextField(controller: mean))),
              const SizedBox(width: 10),
              Expanded(child: Field(label: I18n.t('SD'), child: TextField(controller: sd))),
            ]),
            FilledButton.icon(
              onPressed: () => save(c2),
              icon: const Icon(Icons.science_outlined, size: 18),
              label: Text(I18n.t('Save run')),
            ),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Loader<Map>(load: _load, builder: (c, m, reload) {
    final qc = Map.from(m['qc'] ?? {});
    final rej = Map.from(m['rej'] ?? {});
    final rows = List.from(qc['analytes'] ?? []);
    return Surface(
      title: I18n.t('Lab quality control'),
      sub: '${rows.length} ${I18n.t('analytes')} • ${qc['rejected'] ?? 0} ${I18n.t('out of control')} • ${rej['total'] ?? 0} ${I18n.t('samples rejected')}',
      action: OutlinedButton.icon(onPressed: () => _run(c, reload), icon: const Icon(Icons.add_rounded, size: 16), label: Text(I18n.t('QC run'))),
      child: rows.isEmpty
          ? Blank(title: I18n.t('No QC runs yet'), body: I18n.t('Log the control value daily and the Westgard rules watch the drift for you.'), icon: Icons.science_outlined)
          : Column(children: [
              for (final r in rows.take(8)) Row(children: [
                Icon((r['verdict']?['reject'] ?? false) ? Icons.error_outline : Icons.check_circle_outline, size: 17,
                    color: (r['verdict']?['reject'] ?? false) ? T.red : T.green),
                const SizedBox(width: 8),
                Expanded(child: Text('${r['analyte']} · ${r['last_value'] ?? '—'} (z ${r['verdict']?['z'] ?? '—'})', style: Tx.small)),
                Tag((r['verdict']?['band'] ?? '—').toString().replaceAll('_', ' '), color: (r['verdict']?['reject'] ?? false) ? T.red : T.green),
              ]),
            ]),
    );
  });
}

// ============================ outsourced tests ===============================
class OutsourceCard extends StatefulWidget {
  const OutsourceCard({super.key});
  @override
  State<OutsourceCard> createState() => _OutsourceCardState();
}

class _OutsourceCardState extends State<OutsourceCard> {
  Future<Map> _load() async => Map.from(await Api.get('/api/lab/outsource'));

  @override
  Widget build(BuildContext context) => Loader<Map>(load: _load, builder: (c, m, reload) {
    final rows = List.from(m['rows'] ?? []);
    final summary = List.from(m['summary'] ?? []);
    final lines = <Widget>[];
    for (final s in summary.take(4)) {
      lines.add(Row(children: [
        Expanded(child: Text('${s['lab']}', style: Tx.small)),
        Text('${s['tests']} • ${inr(s['margin'])} ${I18n.t('margin')} • ${s['avg_tat_hours'] ?? '—'} h', style: Tx.tiny),
      ]));
    }
    if (summary.isNotEmpty) lines.add(const Divider(height: 18));
    for (final r in rows.take(6)) {
      final done = r['status'] == 'received';
      lines.add(Row(children: [
        Icon(done ? Icons.check_circle_outline : (r['overdue'] == true ? Icons.error_outline : Icons.schedule),
            size: 17, color: done ? T.green : (r['overdue'] == true ? T.red : T.amber)),
        const SizedBox(width: 8),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${r['test_name']} · ${r['lab']}', style: Tx.small, overflow: TextOverflow.ellipsis),
            Text('${r['patient_name'] ?? ''} • ${inr(r['price'])} / ${inr(r['cost'])}', style: Tx.tiny),
          ]),
        ),
        if (!done)
          TextButton(
            onPressed: () async {
              await Api.put('/api/lab/outsource/${r['id']}', {'status': 'received'});
              await reload();
            },
            child: Text(I18n.t('Received')),
          ),
      ]));
    }
    final body = rows.isEmpty
        ? Blank(title: I18n.t('Nothing sent out'), body: I18n.t('SRL, Dr Lal and Metropolis referrals appear here with cost, price and turnaround.'), icon: Icons.local_shipping_outlined)
        : Column(children: lines);
    return Surface(
      title: I18n.t('Tests sent to another lab'),
      sub: '${m['pending'] ?? 0} ${I18n.t('pending')} • ${m['overdue'] ?? 0} ${I18n.t('overdue')}',
      action: OutlinedButton.icon(onPressed: reload, icon: const Icon(Icons.refresh_rounded, size: 16), label: Text(I18n.t('Refresh'))),
      child: body,
    );
  });
}

// ================================ staff leave ===============================
class LeaveCard extends StatefulWidget {
  const LeaveCard({super.key});
  @override
  State<LeaveCard> createState() => _LeaveCardState();
}

class _LeaveCardState extends State<LeaveCard> {
  Future<Map> _load() async => {'list': await Api.get('/api/leave'), 'bal': await Api.get('/api/leave/balance')};

  @override
  Widget build(BuildContext context) => Loader<Map>(load: _load, builder: (c, m, reload) {
    final list = Map.from(m['list'] ?? {});
    final bal = Map.from(m['bal'] ?? {});
    final rows = List.from(list['rows'] ?? []);
    final balances = List.from(bal['balances'] ?? []);
    return Surface(
      title: I18n.t('Staff leave'),
      sub: '${list['pending'] ?? 0} ${I18n.t('waiting for approval')}',
      action: OutlinedButton.icon(onPressed: reload, icon: const Icon(Icons.refresh_rounded, size: 16), label: Text(I18n.t('Refresh'))),
      child: Column(children: [
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final b in balances.where((x) => (x['entitled'] ?? 0) > 0))
            Tag('${b['label']}: ${b['available']}/${b['entitled']}', color: T.brand),
        ]),
        const SizedBox(height: 10),
        if (rows.isEmpty) Blank(title: I18n.t('No leave requests'), body: I18n.t('Staff apply from their own login; the balance updates when you approve.'), icon: Icons.event_available_outlined)
        else
          for (final r in rows.take(8)) Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${r['user_name'] ?? ''} · ${r['kind']} ${r['days']}d', style: Tx.small),
              Text('${r['from_date']} → ${r['to_date']} • ${r['status']}', style: Tx.tiny),
            ])),
            if (r['status'] == 'pending') ...[
              TextButton(onPressed: () async { await Api.post('/api/leave/${r['id']}/decide', {'decision': 'approved'}); await reload(); }, child: Text(I18n.t('Approve'))),
              TextButton(onPressed: () async { await Api.post('/api/leave/${r['id']}/decide', {'decision': 'rejected'}); await reload(); }, child: Text(I18n.t('Reject'))),
            ],
          ]),
      ]),
    );
  });
}

// ============================= purchase orders ==============================
class PurchaseOrderCard extends StatefulWidget {
  const PurchaseOrderCard({super.key});
  @override
  State<PurchaseOrderCard> createState() => _PurchaseOrderCardState();
}

class _PurchaseOrderCardState extends State<PurchaseOrderCard> {
  Future<Map> _load() async => {'sug': await Api.get('/api/pharmacy/reorder-suggestions'), 'pos': await Api.get('/api/pharmacy/purchase-orders')};

  @override
  Widget build(BuildContext context) => Loader<Map>(load: _load, builder: (c, m, reload) {
    final sug = Map.from(m['sug'] ?? {});
    final pos = Map.from(m['pos'] ?? {});
    final rows = List.from(sug['rows'] ?? []);
    final orders = List.from(pos['rows'] ?? []);
    return Surface(
      title: I18n.t('Stock to order'),
      sub: '${sug['below'] ?? 0} ${I18n.t('below reorder level')} • ${sug['out'] ?? 0} ${I18n.t('out of stock')} • ${inr(sug['suggested_value'] ?? 0)}',
      action: FilledButton.icon(
        onPressed: rows.isEmpty ? null : () async {
          try {
            final po = Map.from(await Api.post('/api/pharmacy/purchase-orders', {}));
            await reload();
            if (c.mounted) toast(c, '${po['po_no']} ${I18n.t('drafted')}');
          } catch (e) { if (c.mounted) toast(c, '$e', error: true); }
        },
        icon: const Icon(Icons.receipt_long_outlined, size: 16), label: Text(I18n.t('Draft PO')),
      ),
      child: Column(children: [
        if (rows.isEmpty) Blank(title: I18n.t('Shelves are fine'), body: I18n.t('Nothing is below its reorder level right now.'), icon: Icons.inventory_2_outlined)
        else for (final r in rows.take(6)) Row(children: [
          Icon(r['out'] == true ? Icons.error_outline : Icons.trending_down, size: 17, color: r['out'] == true ? T.red : T.amber),
          const SizedBox(width: 8),
          Expanded(child: Text('${r['name']} · ${r['stock']}/${r['reorder_level']}', style: Tx.small, overflow: TextOverflow.ellipsis)),
          Text('+${r['suggest_qty']} → ${inr(r['value'])}', style: Tx.tiny),
        ]),
        if (orders.isNotEmpty) ...[
          const Divider(height: 20),
          for (final o in orders.take(4)) Row(children: [
            Expanded(child: Text('${o['po_no']} • ${o['item_count']} ${I18n.t('items')} • ${inr(o['total'])}', style: Tx.small, overflow: TextOverflow.ellipsis)),
            if (o['status'] == 'draft') TextButton(onPressed: () async { await Api.post('/api/pharmacy/purchase-orders/${o['id']}/send', {}); await reload(); }, child: Text(I18n.t('Send'))),
            if (o['status'] == 'sent') TextButton(onPressed: () async { await Api.post('/api/pharmacy/purchase-orders/${o['id']}/receive', {}); await reload(); }, child: Text(I18n.t('Receive'))),
            if (o['status'] == 'received') Tag(I18n.t('received'), color: T.green),
          ]),
        ],
      ]),
    );
  });
}

// ============================ sealed backup =================================
class OffsiteBackupCard extends StatefulWidget {
  const OffsiteBackupCard({super.key});
  @override
  State<OffsiteBackupCard> createState() => _OffsiteBackupCardState();
}

class _OffsiteBackupCardState extends State<OffsiteBackupCard> {
  Future<Map> _load() async => Map.from(await Api.get('/api/admin/backup/offsite'));

  @override
  Widget build(BuildContext context) => Loader<Map>(load: _load, builder: (c, m, reload) {
    final rows = List.from(m['rows'] ?? []);
    final latest = m['latest'] == null ? null : Map.from(m['latest']);
    return Surface(
      title: I18n.t('Sealed offsite backup'),
      sub: latest == null
          ? I18n.t('No sealed copy yet')
          : '${latest['rows']} ${I18n.t('rows')} • ${(((latest['bytes'] ?? 0) as num) / 1024).toStringAsFixed(0)} KB • ${(latest['created_at'] ?? '').toString().substring(0, 16)}',
      action: FilledButton.icon(
        onPressed: () async {
          try {
            final r = Map.from(await Api.post('/api/admin/backup/offsite', {}));
            await reload();
            if (c.mounted) toast(c, '${r['rows']} ${I18n.t('rows sealed and encrypted')}');
          } catch (e) { if (c.mounted) toast(c, '$e', error: true); }
        },
        icon: const Icon(Icons.lock_outline, size: 16), label: Text(I18n.t('Seal a copy')),
      ),
      child: Column(children: [
        for (final b in rows.take(5)) Row(children: [
          Icon(b['verify_ok'] == 1 ? Icons.verified_rounded : b['on_disk'] == true ? Icons.inventory_outlined : Icons.link_off, size: 17,
              color: b['verify_ok'] == 1 ? T.green : b['on_disk'] == true ? T.amber : T.red),
          const SizedBox(width: 8),
          Expanded(child: Text('${b['name']}', style: Tx.tiny, overflow: TextOverflow.ellipsis)),
          TextButton(onPressed: () async {
            try { final v = Map.from(await Api.post('/api/admin/backup/offsite/${b['id']}/verify', {})); await reload(); if (c.mounted) toast(c, v['ok'] == true ? I18n.t('Opens cleanly') : I18n.t('Mismatch'), error: v['ok'] != true); } catch (e) { if (c.mounted) toast(c, '$e', error: true); }
          }, child: Text(I18n.t('Verify'))),
          IconButton(onPressed: () => openDocUrl(c, '/api/admin/backup/offsite/${b['id']}/download'), icon: const Icon(Icons.download_rounded, size: 18)),
        ]),
        if (rows.isEmpty) Blank(title: I18n.t('Seal the first copy'), body: I18n.t('An encrypted dump you can keep off this server, and open again to prove it is whole.'), icon: Icons.shield_outlined),
      ]),
    );
  });
}

// ============================== audit chain =================================
class AuditChainCard extends StatefulWidget {
  const AuditChainCard({super.key});
  @override
  State<AuditChainCard> createState() => _AuditChainCardState();
}

class _AuditChainCardState extends State<AuditChainCard> {
  Future<Map> _load() async => Map.from(await Api.get('/api/audit/chain'));

  @override
  Widget build(BuildContext context) => Loader<Map>(load: _load, builder: (c, m, reload) {
    final v = Map.from(m['verdict'] ?? {});
    final rows = List.from(m['rows'] ?? []);
    final ok = v['ok'] == true;
    return Surface(
      title: I18n.t('Audit chain'),
      sub: ok ? '${v['checked'] ?? 0} ${I18n.t('rows intact')}' : '${I18n.t('Broken at row')} ${v['broken_at']}',
      action: OutlinedButton.icon(
        onPressed: () async {
          try { await Api.post('/api/audit/seal', {}); await reload(); if (c.mounted) toast(c, I18n.t('Chain sealed')); } catch (e) { if (c.mounted) toast(c, '$e', error: true); }
        },
        icon: const Icon(Icons.link_rounded, size: 16), label: Text(I18n.t('Seal new rows')),
      ),
      child: Column(children: [
        Row(children: [
          Icon(ok ? Icons.verified_user_outlined : Icons.gpp_bad_outlined, size: 18, color: ok ? T.green : T.red),
          const SizedBox(width: 8),
          Expanded(child: Text(ok ? I18n.t('No one has edited the history behind the software') : I18n.t('Someone changed a log row: check row ${v['broken_at']}'), style: Tx.small)),
        ]),
        const SizedBox(height: 8),
        for (final r in rows.take(5)) Row(children: [
          Expanded(child: Text('#${r['id']} ${r['action']} ${r['entity'] ?? ''}', style: Tx.tiny, overflow: TextOverflow.ellipsis)),
          Text((r['row_hash'] ?? '').toString().substring(0, 10), style: Tx.tiny),
        ]),
      ]),
    );
  });
}
