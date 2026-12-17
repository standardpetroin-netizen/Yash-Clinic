import 'dart:async';
import 'package:flutter/material.dart';
import '../i18n.dart';
import 'bedboard.dart';
import '../core.dart';
import '../design.dart';
import 'live.dart';

const kComplaints = ['Fever', 'Cough', 'Cold', 'Headache', 'Body pain', 'Stomach pain', 'Vomiting', 'Loose motion', 'Chest pain', 'Breathlessness', 'Weakness', 'Skin rash', 'Toothache', 'Joint pain', 'Burning urination', 'Dizziness'];
const kAllergyTags = ['Penicillin', 'Sulfa', 'Aspirin', 'Peanuts', 'Dust', 'Latex', 'Egg'];
const kChronicTags = ['Diabetes', 'Hypertension', 'Thyroid', 'Asthma', 'Heart disease', 'Kidney disease', 'Epilepsy'];
const kHabits = ['Smoking', 'Alcohol', 'Tobacco chewing', 'Sedentary'];

class NurseHome extends StatefulWidget {
  const NurseHome({super.key});
  @override
  State<NurseHome> createState() => _NurseHomeState();
}

class _NurseHomeState extends State<NurseHome> {
  final key = GlobalKey<LoaderState<List>>(); Timer? t;
  @override
  void initState() { super.initState(); t = Timer.periodic(const Duration(seconds: 10), (_) => key.currentState?.reload()); }
  @override
  void dispose() { t?.cancel(); super.dispose(); }
  @override
  Widget build(BuildContext context) => Loader<List>(key: key, load: () async => List.from(await Api.get('/api/appointments', {'date': todayStr()})), builder: (c, all, reload) {
        final todo = all.where((a) => a['status'] == 'waiting' || a['status'] == 'booked').toList();
        final done = all.where((a) => a['status'] == 'triaged').toList();
        return PageScroll(maxWidth: 1060, children: [
          PageHead(
            crumb: I18n.t('Vitals corner'),
            title: I18n.t('Triage'),
            sub: '${todo.length} ${I18n.t('to capture')} • ${done.length} ${I18n.t('ready for the doctor')}',
            actions: [OutlinedButton.icon(onPressed: () => key.currentState?.reload(), icon: const Icon(Icons.refresh_rounded, size: 18), label: Text(I18n.t('Refresh')))],
          ),
          Row(children: [
            Expanded(child: StatTile(label: I18n.t('Triage pending'), value: '${todo.length}', icon: Icons.pending_actions_rounded, color: T.amber, sub: I18n.t('waiting for vitals'))),
            const SizedBox(width: 12),
            Expanded(child: StatTile(label: I18n.t('Ready for doctor'), value: '${done.length}', icon: Icons.fact_check_outlined, color: T.green, sub: I18n.t('vitals captured'))),
            const SizedBox(width: 12),
            Expanded(child: StatTile(label: I18n.t('Vitals today'), value: '${done.length}', icon: Icons.monitor_heart_outlined, color: T.violet, sub: I18n.t('captured by you'))),
            const SizedBox(width: 12),
            Expanded(child: StatTile(label: I18n.t('Booked today'), value: '${all.length}', icon: Icons.event_available_outlined, color: T.brand, sub: I18n.t('all appointments')))]),
          if (todo.isNotEmpty) ...[
            LiveVitalsPanel(patientId: todo.first['patient_id'] as int, visitId: null),
            const SizedBox(height: 16),
          ],
          LiveWall(compact: true, maxTiles: 4),
          const SizedBox(height: 16),
          SectionHead(I18n.t('Patients for triage'), sub: I18n.t('Open a card to capture vitals, complaints and history')),
          if (todo.isEmpty)
            Surface(child: Blank(title: I18n.t('Nobody waiting for triage'), body: I18n.t('Check-ins from reception appear here.'), icon: Icons.verified_outlined))
          else
            for (final a in todo)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Surface(
                  padding: const EdgeInsets.all(14),
                  child: InkWell(
                    onTap: () async {
                      await Navigator.push(context, MaterialPageRoute(builder: (_) => TriageForm(appt: a)));
                      reload();
                    },
                    child: Row(children: [
                      Container(
                        width: 54, height: 54,
                        decoration: BoxDecoration(color: T.cyanSoft, borderRadius: BorderRadius.circular(15), border: Border.all(color: T.cyan.withValues(alpha: .2))),
                        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                          Text('#${a['token']}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: T.cyan)),
                          Text('TOKEN', style: Tx.label.copyWith(fontSize: 7.5, color: T.cyan)),
                        ]),
                      ),
                      const SizedBox(width: 13),
                      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Flexible(child: Text('${a['patient_name']}', style: Tx.h2, overflow: TextOverflow.ellipsis)),
                          const SizedBox(width: 8),
                          if (a['priority'] != null) Priority(a['priority']),
                        ]),
                        Text('${a['age'] ?? '-'} ${I18n.t('yrs')} • ${a['gender'] ?? ''} • ${a['doctor_name'] ?? ''}', style: Tx.tiny),
                        const SizedBox(height: 5),
                        Tag(a['status'] == 'booked' ? I18n.t('Check-in pending') : I18n.t('Vitals pending'), color: a['status'] == 'booked' ? T.amber : T.brand, dot: true),
                      ])),
                      const Icon(Icons.chevron_right_rounded, color: T.faint),
                    ]),
                  ),
                ),
              ),
          if (done.isNotEmpty) ...[
            SectionHead(I18n.t('Sent to the doctor')),
            Surface(
              padding: const EdgeInsets.all(8),
              child: Column(children: [
                for (final a in done)
                  RowTile(
                    leading: const IconChip(Icons.check_circle_outline_rounded, color: T.green, size: 34),
                    title: '${a['patient_name']}',
                    sub: '#${a['token']} • ${a['doctor_name'] ?? ''}',
                    trailing: Tag(I18n.t('Vitals ready'), color: T.green),
                  ),
              ]),
            ),
          ],
        ]);
      });
}

class TriageForm extends StatefulWidget {
  final Map appt; const TriageForm({super.key, required this.appt});
  @override
  State<TriageForm> createState() => _TriageFormState();
}

class _TriageFormState extends State<TriageForm> {
  final bpS = TextEditingController(), bpD = TextEditingController(), pulse = TextEditingController(), spo2 = TextEditingController(), temp = TextEditingController(), ht = TextEditingController(), wt = TextEditingController(), glu = TextEditingController();
  final complaints = <String>{}, allergies = <String>{}, chronic = <String>{}, habits = <String>{}; final note = TextEditingController();
  final fromDevice = <String>{}; Timer? poll; bool busy = false; String since = DateTime.now().subtract(const Duration(minutes: 2)).toUtc().toIso8601String(); Map? patient; int deviceHits = 0;

  @override
  void initState() {
    super.initState();
    Api.get('/api/patients/${widget.appt['patient_id']}').then((p) { if (!mounted) return; setState(() { patient = p; for (final a in (p['allergies_list'] as List)) { allergies.add(a); } for (final c in (p['chronic'] ?? '').toString().split(',')) { if (c.trim().isNotEmpty) chronic.add(c.trim()); } }); }).catchError((_) {});
    poll = Timer.periodic(const Duration(seconds: 3), (_) => _pollDevices());
  }
  @override
  void dispose() { poll?.cancel(); super.dispose(); }

  Future<void> _pollDevices() async {
    try {
      final r = await Api.get('/api/triage/live/${widget.appt['patient_id']}', {'since': since}); final m = Map<String, dynamic>.from(r['reading'] ?? {});
      if (m.isEmpty || !mounted) return;
      void set(TextEditingController c, String k, [String? tag]) { if (m[k] != null && c.text != '${m[k]}') { c.text = '${m[k]}'; fromDevice.add(tag ?? k); } }
      setState(() { set(bpS, 'bp_sys', 'bp'); set(bpD, 'bp_dia', 'bp'); set(pulse, 'pulse'); set(spo2, 'spo2'); set(temp, 'temp'); set(wt, 'weight'); set(glu, 'glucose'); deviceHits = r['events'] ?? 0; });
    } catch (_) {}
  }

  Future<void> _simulate() async {
    try { await Api.post('/api/devices/simulate', {'kind': 'vitals', 'uhid': patient?['uhid']}); await _pollDevices(); if (mounted) toast(context, I18n.t('Device reading received')); } on ApiError catch (e) { if (mounted) toast(context, e.message, error: true); }
  }

  double? get bmi { final h = double.tryParse(ht.text), w = double.tryParse(wt.text); return (h != null && w != null && h > 0) ? (w / ((h / 100) * (h / 100))) : null; }
  String _bmiLabel(double b) => b < 18.5 ? 'Underweight' : b < 25 ? 'Normal' : b < 30 ? 'Overweight' : 'Obese';

  Future<void> _save() async {
    if (complaints.isEmpty && note.text.trim().isEmpty) { toast(context, I18n.t('Choose at least one complaint'), error: true); return; }
    setState(() => busy = true);
    try {
      await Api.post('/api/vitals', {
        'patient_id': widget.appt['patient_id'], 'appointment_id': widget.appt['id'], 'bp_sys': int.tryParse(bpS.text), 'bp_dia': int.tryParse(bpD.text), 'pulse': int.tryParse(pulse.text), 'spo2': int.tryParse(spo2.text), 'temp': double.tryParse(temp.text), 'height': double.tryParse(ht.text), 'weight': double.tryParse(wt.text), 'glucose': double.tryParse(glu.text),
        'source': fromDevice.isNotEmpty ? 'device' : 'manual', 'complaints': [...complaints, if (note.text.trim().isNotEmpty) note.text.trim()], 'history': {'habits': habits.toList()}, 'allergies': allergies.join(', '), 'chronic': chronic.join(', '),
      });
      if (mounted) { toast(context, I18n.t('Triage saved: the patient is now waiting for the doctor')); Navigator.pop(context); }
    } on ApiError catch (e) { if (mounted) toast(context, e.message, error: true); }
    if (mounted) setState(() => busy = false);
  }

  Widget _field(String label, TextEditingController c, String tag, {String? unit, bool decimal = false}) => Expanded(child: TextField(
        controller: c, keyboardType: TextInputType.numberWithOptions(decimal: decimal), onChanged: (_) { fromDevice.remove(tag); setState(() {}); },
        decoration: InputDecoration(labelText: label, suffixText: unit, suffixIcon: fromDevice.contains(tag) ? Tooltip(message: I18n.t('Arrived from the device'), child: Icon(Icons.bluetooth_connected, size: 18, color: kBrand)) : null)));

  Widget _tags(String title, List<String> all, Set<String> sel, {Color color = kBrand}) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(top: 14, bottom: 6), child: Text(title, style: const TextStyle(fontWeight: FontWeight.w800))),
        Wrap(spacing: 8, runSpacing: 0, children: [for (final t in all) FilterChip(label: Text(t), selected: sel.contains(t), selectedColor: color.withValues(alpha: .18), checkmarkColor: color, onSelected: (v) => setState(() => v ? sel.add(t) : sel.remove(t)))]),
      ]);

  @override
  Widget build(BuildContext context) {
    final b = bmi;
    return Scaffold(
      appBar: AppBar(title: Text('Triage • ${widget.appt['patient_name']}')),
      bottomNavigationBar: SafeArea(child: Padding(padding: const EdgeInsets.all(12), child: FilledButton.icon(onPressed: busy ? null : _save, icon: const Icon(Icons.send), label: Text(I18n.t('Save & send to doctor'))))),
      body: ListView(padding: const EdgeInsets.all(14), children: [
        if ((patient?['allergies_list'] as List?)?.isNotEmpty == true) Container(margin: const EdgeInsets.only(bottom: 10), padding: const EdgeInsets.all(10), decoration: BoxDecoration(color: const Color(0xFFFDECEA), borderRadius: BorderRadius.circular(10)), child: Row(children: [const Icon(Icons.warning_amber_rounded, color: Color(0xFFB3261E)), const SizedBox(width: 8), Expanded(child: Text('Known allergy: ${(patient!['allergies_list'] as List).join(', ')}', style: const TextStyle(color: Color(0xFFB3261E), fontWeight: FontWeight.w700)))])),
        Card(color: const Color(0xFFEAF2FF), child: Padding(padding: const EdgeInsets.all(12), child: Row(children: [
          Icon(Icons.bluetooth_searching, color: deviceHits > 0 ? const Color(0xFF1E8E3E) : kBrand), const SizedBox(width: 10),
          Expanded(child: Text(deviceHits > 0 ? I18n.t('Live reading arriving from the devices: the fields filled automatically') : I18n.t('Measure with the BP cuff, SpO2, thermometer or scale: the reading fills in by itself'), style: const TextStyle(fontSize: 13))),
          TextButton(onPressed: _simulate, child: const Text('Test')),
        ]))),
        LiveVitalsPanel(patientId: widget.appt['patient_id'] as int, visitId: null),
        const SizedBox(height: 14),
        const BedBoardCard(),
        const SizedBox(height: 14),
        const Text('Vitals', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)), const SizedBox(height: 8),
        Row(children: [_field('BP Sys', bpS, 'bp', unit: 'mmHg'), const SizedBox(width: 10), _field('BP Dia', bpD, 'bp', unit: 'mmHg'), const SizedBox(width: 10), _field('Pulse', pulse, 'pulse', unit: 'bpm')]),
        const SizedBox(height: 10),
        Row(children: [_field('SpO2', spo2, 'spo2', unit: '%'), const SizedBox(width: 10), _field('Temp', temp, 'temp', unit: '°F', decimal: true), const SizedBox(width: 10), _field('Sugar', glu, 'glucose', unit: 'mg/dL')]),
        const SizedBox(height: 10),
        Row(children: [_field('Height', ht, 'height', unit: 'cm', decimal: true), const SizedBox(width: 10), _field('Weight', wt, 'weight', unit: 'kg', decimal: true), const SizedBox(width: 10), Expanded(child: Container(padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12), decoration: BoxDecoration(color: kBrand.withValues(alpha: .08), borderRadius: BorderRadius.circular(12)), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [const Text('BMI (auto)', style: TextStyle(fontSize: 11, color: kMuted)), Text(b == null ? '--' : b.toStringAsFixed(1), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: kBrand)), if (b != null) Text(_bmiLabel(b), style: const TextStyle(fontSize: 10.5))])))]),
        _tags('Chief complaints', kComplaints, complaints), const SizedBox(height: 8), TextField(controller: note, decoration: InputDecoration(labelText: I18n.t('Anything else (free text)'))),
        _tags('Allergies', kAllergyTags, allergies, color: const Color(0xFFB3261E)), _tags('Chronic illness', kChronicTags, chronic), _tags('Lifestyle', kHabits, habits, color: kAccent),
        const SizedBox(height: 20),
      ]),
    );
  }
}
