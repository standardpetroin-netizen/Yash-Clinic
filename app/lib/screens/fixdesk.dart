// The four desks that make the software tell the truth about money and identity:
// the cash drawer at close, duplicate patients, who changed what, and the patient
// who is quietly getting worse. Each one is a card, not a report nobody opens.
import 'package:flutter/material.dart';
import '../core.dart';
import '../design.dart';
import '../i18n.dart';

class CashShiftCard extends StatefulWidget {
  const CashShiftCard({super.key});
  @override
  State<CashShiftCard> createState() => _CashShiftCardState();
}

class _CashShiftCardState extends State<CashShiftCard> {
  final _notes = {2000: TextEditingController(), 500: TextEditingController(), 200: TextEditingController(), 100: TextEditingController(), 50: TextEditingController(), 20: TextEditingController(), 10: TextEditingController()};
  final _handover = TextEditingController();
  final _note = TextEditingController();
  Map _shift = {};
  bool _busy = false;

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    try {
      final s = Map.from(await Api.get('/api/cash/shift'));
      if (mounted) setState(() => _shift = s);
    } catch (_) {}
  }

  int get _counted => _notes.entries.fold(0, (s, e) => s + e.key * (int.tryParse(e.value.text.trim()) ?? 0));

  Future<void> _close() async {
    setState(() => _busy = true);
    try {
      final den = {for (final e in _notes.entries) '${e.key}': int.tryParse(e.value.text.trim()) ?? 0};
      final r = Map.from(await Api.post('/api/cash/shift/close', {
        'denominations': den,
        'handover_to': _handover.text.trim(),
        'note': _note.text.trim(),
      }));
      await _load();
      if (!mounted) return;
      toast(context, r['balanced'] == true ? I18n.t('Drawer matched') : '${I18n.t('Variance')} ${inr(r['variance'] ?? 0)}');
    } catch (e) {
      if (mounted) toast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final modes = Map.from(_shift['modes'] ?? {});
    final expected = (_shift['expected_cash'] ?? 0) as num;
    final variance = _counted - expected;
    return Surface(
      title: I18n.t('Cash drawer at close'),
      sub: I18n.t('What the machine recorded, what is actually in the drawer.'),
      action: TextButton.icon(onPressed: _load, icon: const Icon(Icons.refresh_rounded, size: 16), label: Text(I18n.t('Reload'))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _kv(I18n.t('Cash in'), inr(_shift['cash_in'] ?? 0)),
        _kv(I18n.t('Cash out (expenses, refunds)'), inr(_shift['cash_out'] ?? 0)),
        _kv(I18n.t('Expected in drawer'), inr(expected)),
        for (final k in modes.keys) _kv('${k.toString().toUpperCase()}', inr(modes[k])),
        const SizedBox(height: 10),
        Wrap(spacing: 10, runSpacing: 10, children: [
          for (final n in _notes.keys)
            SizedBox(width: 92, child: TextField(controller: _notes[n], keyboardType: TextInputType.number, decoration: InputDecoration(labelText: 'Rs $n', isDense: true))),
        ]),
        const SizedBox(height: 10),
        Field(label: I18n.t('Handed over to'), child: TextField(controller: _handover, decoration: const InputDecoration(hintText: 'Night desk'))),
        Field(label: I18n.t('Note'), child: TextField(controller: _note, decoration: const InputDecoration(hintText: 'Short by 100, petrol paid'))),
        const SizedBox(height: 6),
        Row(children: [
          Expanded(child: Text('${I18n.t('Counted')} ${inr(_counted)}', style: const TextStyle(fontWeight: FontWeight.w800))),
          Text('${variance == 0 ? I18n.t('balanced') : variance > 0 ? '+' : ''}${inr(variance)}',
              style: TextStyle(fontWeight: FontWeight.w900, color: variance == 0 ? T.green : T.red)),
        ]),
        const SizedBox(height: 8),
        FilledButton.icon(onPressed: _busy ? null : _close, icon: const Icon(Icons.lock_outline, size: 18), label: Text(I18n.t('Close the shift'))),
      ]),
    );
  }
}

Widget _kv(String k, String v) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(children: [Expanded(child: Text(k, style: Tx.tiny)), Text(v, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5))]),
    );

class DuplicatePatientsCard extends StatefulWidget {
  const DuplicatePatientsCard({super.key});
  @override
  State<DuplicatePatientsCard> createState() => _DuplicatePatientsCardState();
}

class _DuplicatePatientsCardState extends State<DuplicatePatientsCard> {
  List _groups = [];
  bool _busy = false;

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    try {
      final r = Map.from(await Api.get('/api/patient-duplicates'));
      if (mounted) setState(() => _groups = List.from(r['groups'] ?? []));
    } catch (_) {}
  }

  Future<void> _merge(Map a, Map b) async {
    final keep = await showDialog<Map>(context: context, builder: (x) => AlertDialog(
      title: Text(I18n.t('Which record should survive?')),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        for (final p in [a, b])
          ListTile(
            title: Text('${p['name']} • ${p['uhid']}'),
            subtitle: Text('${p['age'] ?? '—'} ${I18n.t('years')} • ${p['created_at'] ?? ''}'),
            onTap: () => Navigator.pop(x, p),
          ),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(x), child: Text(I18n.t('Cancel')))],
    ));
    if (keep == null) return;
    final other = keep['id'] == a['id'] ? b : a;
    setState(() => _busy = true);
    try {
      final r = Map.from(await Api.post('/api/patients/merge', {'from_id': other['id'], 'to_id': keep['id']}));
      await _load();
      if (mounted) toast(context, '${I18n.t('Merged into')} ${keep['uhid']} • ${r['moved'] ?? {}}');
    } catch (e) {
      if (mounted) toast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Surface(
        title: I18n.t('Duplicate patients'),
        sub: I18n.t('Same phone and same name or age: one person filed twice. Merging keeps every bill and visit.'),
        action: TextButton.icon(onPressed: _load, icon: const Icon(Icons.refresh_rounded, size: 16), label: Text(I18n.t('Check'))),
        child: _groups.isEmpty
            ? Blank(title: I18n.t('No duplicates found'), body: I18n.t('Every patient appears once.'), icon: Icons.verified_outlined)
            : Column(children: [
                for (final g in _groups.take(8))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(children: [
                      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${(g['a'] ?? {})['name']} • ${(g['a'] ?? {})['uhid']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
                        Text('${(g['b'] ?? {})['name']} • ${(g['b'] ?? {})['uhid']} • ${g['reason']}', style: Tx.tiny, overflow: TextOverflow.ellipsis),
                      ])),
                      OutlinedButton(onPressed: _busy ? null : () => _merge(Map.from(g['a'] ?? {}), Map.from(g['b'] ?? {})), child: Text(I18n.t('Merge'))),
                    ]),
                  ),
              ]),
      );
}

class AuditDiffsCard extends StatefulWidget {
  const AuditDiffsCard({super.key});
  @override
  State<AuditDiffsCard> createState() => _AuditDiffsCardState();
}

class _AuditDiffsCardState extends State<AuditDiffsCard> {
  List _rows = [];
  final _q = TextEditingController();

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    try {
      final r = await Api.get('/api/audit/diffs${_q.text.trim().isEmpty ? '' : '?q=${Uri.encodeComponent(_q.text.trim())}'}');
      if (mounted) setState(() => _rows = List.from(r ?? []));
    } catch (_) {}
  }

  String _diff(Map r) {
    final b = Map.from(r['before'] ?? {});
    final a = Map.from(r['after'] ?? {});
    if (b.isEmpty && a.isEmpty) return '${r['detail'] ?? ''}';
    final keys = {...b.keys, ...a.keys};
    return keys.where((k) => '${b[k]}' != '${a[k]}').map((k) => '$k: ${b[k] ?? '—'} → ${a[k] ?? '—'}').join(' • ');
  }

  @override
  Widget build(BuildContext context) => Surface(
        title: I18n.t('Who changed what'),
        sub: I18n.t('Old value and new value, so a changed amount can be explained.'),
        action: TextButton.icon(onPressed: _load, icon: const Icon(Icons.refresh_rounded, size: 16), label: Text(I18n.t('Reload'))),
        child: Column(children: [
          TextField(controller: _q, onSubmitted: (_) => _load(), decoration: InputDecoration(hintText: I18n.t('Search an action or a bill number'), isDense: true, suffixIcon: IconButton(onPressed: _load, icon: const Icon(Icons.search, size: 18)))),
          const SizedBox(height: 8),
          if (_rows.isEmpty) Blank(title: I18n.t('Nothing changed yet'), body: I18n.t('Payments, discounts and merges appear here with both values.'), icon: Icons.history),
          for (final r in _rows.where((x) => (x['before'] != null || x['after'] != null)).take(10))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: 96, child: Text('${r['created_at'] ?? ''}'.substring(5, 16), style: Tx.tiny)),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${r['action']} • ${r['entity']} #${r['entity_id']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                  Text(_diff(Map.from(r)), style: Tx.tiny),
                ])),
                SizedBox(width: 70, child: Text('${r['user_name'] ?? '—'}', style: Tx.tiny, textAlign: TextAlign.right)),
              ]),
            ),
        ]),
      );
}

class EarlyWarningCard extends StatefulWidget {
  const EarlyWarningCard({super.key});
  @override
  State<EarlyWarningCard> createState() => _EarlyWarningCardState();
}

class _EarlyWarningCardState extends State<EarlyWarningCard> {
  Map _b = {};
  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    try {
      final r = Map.from(await Api.get('/api/ews/board'));
      if (mounted) setState(() => _b = r);
    } catch (_) {}
  }

  Color _c(String? band) => band == 'high' ? T.red : band == 'medium' || band == 'low_medium' ? T.amber : T.green;

  @override
  Widget build(BuildContext context) {
    final list = List.from(_b['patients'] ?? []);
    return Surface(
      title: I18n.t('Early warning score today'),
      sub: I18n.t('One number per patient: NEWS2. Worst first, so nobody slips quietly.'),
      action: TextButton.icon(onPressed: _load, icon: const Icon(Icons.refresh_rounded, size: 16), label: Text(I18n.t('Reload'))),
      child: list.isEmpty
          ? Blank(title: I18n.t('No vitals yet today'), body: I18n.t('The nurse triage screen feeds this board.'), icon: Icons.monitor_heart_outlined)
          : Column(children: [
              for (final p in list.take(8))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(children: [
                    Container(width: 34, height: 34, alignment: Alignment.center, decoration: BoxDecoration(color: _c(p['band']).withValues(alpha: 0.14), borderRadius: BorderRadius.circular(10)),
                        child: Text('${p['score'] ?? '—'}', style: TextStyle(fontWeight: FontWeight.w900, color: _c(p['band'])))),
                    const SizedBox(width: 10),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${p['patient_name']} • ${p['uhid']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
                      Text('${p['advice'] ?? ''}', style: Tx.tiny, maxLines: 1, overflow: TextOverflow.ellipsis),
                    ])),
                  ]),
                ),
            ]),
    );
  }
}
