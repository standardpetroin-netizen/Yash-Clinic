// Bed board: day-care, observation and procedure beds with who is on them,
// how long and what they have run up. Reception and nursing both need this.
import 'package:flutter/material.dart';
import '../core.dart';
import '../design.dart';
import '../i18n.dart';

class BedBoardCard extends StatefulWidget {
  const BedBoardCard({super.key});
  @override
  State<BedBoardCard> createState() => _BedBoardCardState();
}

class _BedBoardCardState extends State<BedBoardCard> {
  Future<Map> _load() async => Map.from(await Api.get('/api/beds/board'));

  void _newBed(BuildContext c, Future<void> Function() reload) {
    final name = TextEditingController();
    final rate = TextEditingController(text: '300');
    String zone = 'day_care';
    String kind = 'hourly';
    showModalBottomSheet(
      context: c, isScrollControlled: true, backgroundColor: Colors.transparent,
      builder: (c2) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(c2).viewInsets.bottom),
        child: Surface(
          title: I18n.t('Add a bed'),
          sub: I18n.t('Day-care beds are charged by the hour, observation by the day'),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Field(label: I18n.t('Bed name'), child: TextField(controller: name, decoration: const InputDecoration(hintText: 'DC-1'))),
            Field(
              label: I18n.t('Zone'),
              child: DropdownButtonFormField<String>(
                initialValue: zone,
                items: const [
                  DropdownMenuItem(value: 'day_care', child: Text('Day care')),
                  DropdownMenuItem(value: 'observation', child: Text('Observation')),
                  DropdownMenuItem(value: 'procedure', child: Text('Procedure room')),
                  DropdownMenuItem(value: 'icu', child: Text('ICU')),
                  DropdownMenuItem(value: 'private', child: Text('Private room')),
                  DropdownMenuItem(value: 'general', child: Text('General ward')),
                ],
                onChanged: (v) => zone = v ?? 'day_care',
              ),
            ),
            Field(
              label: I18n.t('Charged'),
              child: DropdownButtonFormField<String>(
                initialValue: kind,
                items: const [
                  DropdownMenuItem(value: 'hourly', child: Text('Per hour')),
                  DropdownMenuItem(value: 'daily', child: Text('Per day')),
                  DropdownMenuItem(value: 'procedure', child: Text('Per procedure')),
                ],
                onChanged: (v) => kind = v ?? 'hourly',
              ),
            ),
            Field(label: I18n.t('Rate'), child: TextField(controller: rate, keyboardType: TextInputType.number)),
            FilledButton.icon(
              onPressed: () async {
                try {
                  await Api.post('/api/beds', {'name': name.text.trim(), 'zone': zone, 'kind': kind, 'rate': double.tryParse(rate.text) ?? 0});
                  if (c2.mounted) Navigator.pop(c2);
                  await reload();
                } catch (e) { if (c2.mounted) toast(c2, '$e', error: true); }
              },
              icon: const Icon(Icons.check_rounded, size: 18),
              label: Text(I18n.t('Save bed')),
            ),
          ]),
        ),
      ),
    );
  }

  void _admit(BuildContext c, int bedId, String bedName, Future<void> Function() reload) async {
    List patients = [];
    try { patients = List.from(await Api.get('/api/patients', {'limit': '50'})); } catch (_) {}
    if (!c.mounted) return;
    if (patients.isEmpty) { toast(c, I18n.t('No patients to admit yet'), error: true); return; }
    int? pid = patients.first['id'] as int?;
    final reason = TextEditingController();
    final hours = TextEditingController(text: '4');
    showModalBottomSheet(
      context: c, isScrollControlled: true, backgroundColor: Colors.transparent,
      builder: (c2) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(c2).viewInsets.bottom),
        child: Surface(
          title: '${I18n.t('Admit to')} $bedName',
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Field(
              label: I18n.t('Patient'),
              child: DropdownButtonFormField<int>(
                initialValue: pid,
                isExpanded: true,
                items: [
                  for (final p in patients.take(50))
                    DropdownMenuItem(value: p['id'] as int, child: Text('${p['name'] ?? ''} · ${p['uhid'] ?? ''}', overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) => pid = v,
              ),
            ),
            Field(label: I18n.t('Reason'), child: TextField(controller: reason, decoration: InputDecoration(hintText: I18n.t('Iron infusion'))),
            ),
            Field(label: I18n.t('Expected hours'), child: TextField(controller: hours, keyboardType: TextInputType.number)),
            FilledButton.icon(
              onPressed: () async {
                try {
                  await Api.post('/api/admissions', {'patient_id': pid, 'bed_id': bedId, 'reason': reason.text.trim(), 'expected_hours': double.tryParse(hours.text)});
                  if (c2.mounted) Navigator.pop(c2);
                  await reload();
                  if (c.mounted) toast(c, I18n.t('Admitted'));
                } catch (e) { if (c2.mounted) toast(c2, '$e', error: true); }
              },
              icon: const Icon(Icons.login_rounded, size: 18),
              label: Text(I18n.t('Admit')),
            ),
          ]),
        ),
      ),
    );
  }

  void _sheet(BuildContext c, int admissionId, Future<void> Function() reload) async {
    Map a;
    try { a = Map.from(await Api.get('/api/admissions/$admissionId')); } catch (e) { if (c.mounted) toast(c, '$e', error: true); return; }
    if (!c.mounted) return;
    final note = TextEditingController();
    final sys = TextEditingController();
    final dia = TextEditingController();
    final pulse = TextEditingController();
    final spo2 = TextEditingController();
    final item = TextEditingController();
    final rate = TextEditingController();
    final bill = Map.from(a['bill'] ?? {});
    final notes = List.from(a['notes'] ?? []);
    final charges = List.from(a['charges'] ?? []);
    showModalBottomSheet(
      context: c, isScrollControlled: true, backgroundColor: Colors.transparent,
      builder: (c2) => StatefulBuilder(builder: (c2, setSheet) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(c2).viewInsets.bottom),
        child: Surface(
          title: '${a['patient_name'] ?? ''} · ${a['bed_name'] ?? ''}',
          sub: '${a['hours'] ?? 0} ${I18n.t('hours on bed')} • ${inr(bill['total'] ?? 0)}',
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(
              height: 150,
              child: notes.isEmpty
                  ? Text(I18n.t('No nursing notes yet'), style: Tx.tiny)
                  : ListView(children: [
                      for (final n in notes)
                        Text('${(n['created_at'] ?? '').toString().substring(11, 16)} • ${n['bp_sys'] ?? '—'}/${n['bp_dia'] ?? '—'} • ${n['pulse'] ?? '—'} • SpO2 ${n['spo2'] ?? '—'} • ${n['note'] ?? ''}', style: Tx.tiny),
                    ]),
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: Field(label: I18n.t('Systolic'), child: TextField(controller: sys, keyboardType: TextInputType.number))),
              const SizedBox(width: 8),
              Expanded(child: Field(label: I18n.t('Diastolic'), child: TextField(controller: dia, keyboardType: TextInputType.number))),
              const SizedBox(width: 8),
              Expanded(child: Field(label: I18n.t('Pulse'), child: TextField(controller: pulse, keyboardType: TextInputType.number))),
              const SizedBox(width: 8),
              Expanded(child: Field(label: 'SpO2', child: TextField(controller: spo2, keyboardType: TextInputType.number))),
            ]),
            Field(label: I18n.t('Observation note'), child: TextField(controller: note)),
            OutlinedButton.icon(
              onPressed: () async {
                try {
                  await Api.post('/api/admissions/$admissionId/note', {
                    'bp_sys': int.tryParse(sys.text), 'bp_dia': int.tryParse(dia.text),
                    'pulse': int.tryParse(pulse.text), 'spo2': int.tryParse(spo2.text), 'note': note.text.trim(),
                  });
                  await reload();
                  if (c2.mounted) Navigator.pop(c2);
                  if (c.mounted) toast(c, I18n.t('Note saved'));
                } catch (e) { if (c2.mounted) toast(c2, '$e', error: true); }
              },
              icon: const Icon(Icons.note_add_outlined, size: 17),
              label: Text(I18n.t('Add note')),
            ),
            const SizedBox(height: 6),
            Row(children: [
              Expanded(child: Field(label: I18n.t('Charge item'), child: TextField(controller: item, decoration: InputDecoration(hintText: I18n.t('Inj Iron sucrose'))))),
              const SizedBox(width: 8),
              Expanded(child: Field(label: I18n.t('Rate'), child: TextField(controller: rate, keyboardType: TextInputType.number))),
            ]),
            OutlinedButton.icon(
              onPressed: () async {
                try {
                  await Api.post('/api/admissions/$admissionId/charge', {'item': item.text.trim(), 'rate': double.tryParse(rate.text) ?? 0});
                  await reload();
                  if (c2.mounted) Navigator.pop(c2);
                  if (c.mounted) toast(c, I18n.t('Charge added'));
                } catch (e) { if (c2.mounted) toast(c2, '$e', error: true); }
              },
              icon: const Icon(Icons.add_shopping_cart_outlined, size: 17),
              label: Text('${I18n.t('Add charge')} (${charges.length})'),
            ),
            const SizedBox(height: 10),
            FilledButton.icon(
              onPressed: () async {
                try {
                  final r = Map.from(await Api.post('/api/admissions/$admissionId/discharge', {}));
                  await reload();
                  if (c2.mounted) Navigator.pop(c2);
                  if (c.mounted) toast(c, '${I18n.t('Discharged')} • ${inr((r['bill'] ?? {})['total'] ?? 0)}');
                } catch (e) { if (c2.mounted) toast(c2, '$e', error: true); }
              },
              icon: const Icon(Icons.logout_rounded, size: 18),
              label: Text(I18n.t('Discharge and bill')),
            ),
          ]),
        ),
      )),
    );
  }

  @override
  Widget build(BuildContext context) => Loader<Map>(load: _load, builder: (c, m, reload) {
    final rows = List.from(m['rows'] ?? []);
    final s = Map.from(m['summary'] ?? {});
    final lines = <Widget>[];
    for (final b in rows) {
      final busy = b['occupied'] == true;
      final late = b['overdue'] == true;
      lines.add(Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(children: [
          Icon(busy ? Icons.bed_rounded : (b['status'] == 'maintenance' ? Icons.build_outlined : Icons.bed_outlined),
              size: 20, color: busy ? (late ? T.red : T.brand) : T.green),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${b['name']} · ${(b['zone'] ?? '').toString().replaceAll('_', ' ')}', style: Tx.small),
              Text(
                busy
                    ? '${b['patient_name'] ?? ''} • ${b['hours']} h • ${inr(b['running_total'] ?? 0)}${late ? ' • ${I18n.t('over expected')}' : ''}'
                    : (b['status'] == 'maintenance' ? I18n.t('Under maintenance') : '${I18n.t('Free')} • ${inr(b['rate'] ?? 0)} ${(b['kind'] ?? '')}'),
                style: Tx.tiny, overflow: TextOverflow.ellipsis,
              ),
            ]),
          ),
          if (busy)
            TextButton(onPressed: () => _sheet(c, b['admission_id'] as int, reload), child: Text(I18n.t('Open')))
          else if (b['status'] != 'maintenance')
            TextButton(onPressed: () => _admit(c, b['id'] as int, '${b['name']}', reload), child: Text(I18n.t('Admit'))),
        ]),
      ));
    }
    return Surface(
      title: I18n.t('Bed board'),
      sub: '${s['occupied'] ?? 0}/${s['beds'] ?? 0} ${I18n.t('beds busy')} • ${inr(s['running_total'] ?? 0)} ${I18n.t('running')}',
      action: FilledButton.icon(onPressed: () => _newBed(c, reload), icon: const Icon(Icons.add_rounded, size: 16), label: Text(I18n.t('Bed'))),
      child: rows.isEmpty
          ? Blank(title: I18n.t('No beds yet'), body: I18n.t('Add a day-care bed and it appears here with who is on it and what it has earned.'), icon: Icons.bed_outlined)
          : Column(children: lines),
    );
  });
}
