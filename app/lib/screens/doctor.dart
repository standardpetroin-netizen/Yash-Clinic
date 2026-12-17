import 'dart:async';
import 'package:flutter/material.dart';
import '../i18n.dart';
import '../core.dart';
import 'common.dart';

class DoctorHome extends StatefulWidget {
  const DoctorHome({super.key});
  @override
  State<DoctorHome> createState() => _DoctorHomeState();
}

class _DoctorHomeState extends State<DoctorHome> {
  final key = GlobalKey<LoaderState<Map>>(); Timer? t; bool busy = false;
  @override
  void initState() { super.initState(); t = Timer.periodic(const Duration(seconds: 10), (_) => key.currentState?.reload()); }
  @override
  void dispose() { t?.cancel(); super.dispose(); }
  Future<Map> _load() async => Map.from(await Api.get('/api/queue/${Api.user!['id']}'));

  Future<void> _callNext() async {
    setState(() => busy = true);
    try {
      final r = await Api.post('/api/doctor/call-next');
      if (!mounted) return;
      await Navigator.push(context, MaterialPageRoute(builder: (_) => ConsultScreen(visitId: r['visit']['id'], appt: Map.from(r['appointment']))));
      key.currentState?.reload();
    } on ApiError catch (e) { if (mounted) toast(context, e.message, error: true); }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) => Loader<Map>(key: key, load: _load, builder: (c, q, reload) {
        final cur = q['current'] as Map?; final waiting = q['waiting'] as List;
        return ListView(padding: const EdgeInsets.all(14), children: [
          if (cur != null) Card(color: const Color(0xFFEAF2FF), child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(I18n.t('Consultation in progress'), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF1A73E8), letterSpacing: 1)),
            const SizedBox(height: 4), Text('#${cur['token']} ${cur['patient_name']}', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900)), Text('${cur['age'] ?? '-'}y ${cur['gender'] ?? ''} • ${cur['reason'] ?? ''}'),
            const SizedBox(height: 12), FilledButton.icon(onPressed: () async {
              final qv = await Api.get('/api/patients/${cur['patient_id']}/timeline'); // ensure reachable
              final visits = (qv['visits'] as List); final open = visits.firstWhere((v) => v['appointment_id'] == cur['id'], orElse: () => null);
              if (open != null && c.mounted) { await Navigator.push(c, MaterialPageRoute(builder: (_) => ConsultScreen(visitId: open['id'], appt: Map.from(cur)))); reload(); }
            }, icon: Icon(Icons.play_arrow), label: Text(I18n.t('Continue consultation'))),
          ]))) else Card(color: kBrand, child: Padding(padding: const EdgeInsets.all(18), child: Column(children: [
            Text(waiting.isEmpty ? I18n.t('The queue is empty') : '${waiting.length} patient intezaar mein', style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800)),
            if (waiting.isNotEmpty) Text('Agla: #${waiting.first['token']} ${waiting.first['patient_name']}', style: const TextStyle(color: Colors.white70)),
            SizedBox(height: 14), FilledButton.icon(onPressed: busy || waiting.isEmpty ? null : _callNext, style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: kBrand, minimumSize: Size(double.infinity, 54)), icon: Icon(Icons.campaign), label: Text(I18n.t('Call next patient'))),
          ]))),
          Section(I18n.t('Queue (by priority)'), [
            if (waiting.isEmpty) Card(child: Padding(padding: EdgeInsets.all(20), child: Empty(I18n.t('No patient waiting'), icon: Icons.event_available))),
            for (final a in waiting) Card(child: ListTile(
              leading: CircleAvatar(backgroundColor: kBrand.withValues(alpha: .1), child: Text('${a['position']}', style: const TextStyle(color: kBrand, fontWeight: FontWeight.w900))),
              title: Row(children: [Flexible(child: Text('#${a['token']} ${a['patient_name']}', style: const TextStyle(fontWeight: FontWeight.w800))), const SizedBox(width: 6), Priority(a['priority'])]),
              subtitle: Text('${a['reason'] ?? ''}\n${a['status'] == 'triaged' ? 'Vitals ready' : 'Triage baaki'} • ~${a['eta_min']} min'), isThreeLine: true,
              trailing: IconButton(icon: const Icon(Icons.history), onPressed: () => Navigator.push(c, MaterialPageRoute(builder: (_) => PatientTimeline(patientId: a['patient_id'])))),
            )),
          ]),
        ]);
      });
}

// ======================= Consultation =======================
class ConsultScreen extends StatefulWidget {
  final int visitId; final Map appt;
  const ConsultScreen({super.key, required this.visitId, required this.appt});
  @override
  State<ConsultScreen> createState() => _ConsultScreenState();
}

class _ConsultScreenState extends State<ConsultScreen> with SingleTickerProviderStateMixin {
  late TabController tab; Map? timeline; Map? visit; bool busy = false;
  final notes = TextEditingController(), advice = TextEditingController(), dx = TextEditingController(); String? icd; String? followUp; String lang = 'en';
  final exam = <String, dynamic>{}; String template = 'general';
  final rx = <Map>[]; final labIds = <int>{}; List alerts = []; List<Map> tests = [];
  bool speaking = false;

  @override
  void initState() {
    super.initState(); tab = TabController(length: 5, vsync: this);
    _init();
  }
  Future<void> _init() async {
    try {
      final v = await Api.get('/api/visits/${widget.visitId}'); final t = await Api.get('/api/patients/${widget.appt['patient_id']}/timeline'); final lt = await Api.get('/api/lab/tests');
      if (!mounted) return; setState(() { visit = v; timeline = t; template = v['template'] ?? 'general'; tests = List<Map>.from(lt); });
    } on ApiError catch (e) { if (mounted) toast(context, e.message, error: true); }
  }
  @override
  void dispose() { tab.dispose(); super.dispose(); }

  Future<void> _checkCdss() async {
    if (rx.isEmpty) { setState(() => alerts = []); return; }
    try { final r = await Api.post('/api/cdss/check', {'drug_ids': rx.map((e) => e['drug_id']).toList(), 'patient_id': widget.appt['patient_id']}); if (mounted) setState(() => alerts = r['alerts']); } catch (_) {}
  }

  Future<void> _complete({bool override = false}) async {
    if (dx.text.trim().isEmpty) { toast(context, 'Diagnosis likhein', error: true); tab.animateTo(3); return; }
    setState(() => busy = true);
    try {
      final r = await Api.post('/api/visits/${widget.visitId}/complete', {
        'items': rx.map((e) => {'drug_id': e['drug_id'], 'dosage': e['dosage'], 'days': e['days'], 'timing': e['timing']}).toList(), 'lab_test_ids': labIds.toList(), 'language': lang, 'override': override,
        'diagnosis': dx.text.trim(), 'icd10': icd, 'advice': advice.text, 'notes': notes.text, 'follow_up_date': followUp, 'exam': exam,
      });
      if (!mounted) return;
      toast(context, 'Visit complete: Rx pharmacy aur lab ko bhej di gayi');
      Navigator.pop(context);
      if (r['prescription_id'] != null) { /* patient can open Rx from timeline */ }
    } on ApiError catch (e) {
      if (e.status == 409 && e.body is Map && e.body['alerts'] != null) {
        setState(() => alerts = e.body['alerts']);
        if (!mounted) return;
        final go = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
          icon: const Icon(Icons.warning_amber_rounded, color: Color(0xFFB3261E), size: 40), title: const Text('Clinical alert'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [for (final a in alerts) Padding(padding: const EdgeInsets.only(bottom: 6), child: Text('• ${a['message']}', style: const TextStyle(fontWeight: FontWeight.w600)))]),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(I18n.t('Change medicine'))), TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(I18n.t('Write anyway'), style: TextStyle(color: Color(0xFFB3261E))))],
        ));
        if (go == true) { await _complete(override: true); return; }
        tab.animateTo(2);
      } else if (mounted) { toast(context, e.message, error: true); }
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.appt; final p = timeline?['patient'] as Map?;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0, title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('#${a['token']} ${a['patient_name']}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)), Text('${a['age'] ?? '-'}y ${a['gender'] ?? ''} • ${p?['uhid'] ?? ''}', style: const TextStyle(fontSize: 11, color: Colors.white70))]),
        bottom: TabBar(controller: tab, isScrollable: true, labelColor: Colors.white, unselectedLabelColor: Colors.white60, indicatorColor: kAccent, tabs: [Tab(text: 'Timeline'), Tab(text: 'Exam'), Tab(text: 'Rx'), Tab(text: I18n.t('Diagnosis')), Tab(text: 'Lab & Docs')]),
      ),
      bottomNavigationBar: SafeArea(child: Padding(padding: const EdgeInsets.all(10), child: Row(children: [
        if (alerts.isNotEmpty) Padding(padding: const EdgeInsets.only(right: 10), child: Badge(label: Text('${alerts.length}'), child: const Icon(Icons.warning_amber_rounded, color: Color(0xFFB3261E), size: 30))),
        Expanded(child: FilledButton.icon(onPressed: busy || timeline == null ? null : () => _complete(), icon: const Icon(Icons.done_all), label: const Text('Visit complete & Rx bhejein'))),
      ]))),
      body: timeline == null ? const Center(child: CircularProgressIndicator()) : TabBarView(controller: tab, children: [
        TimelineBody(d: timeline!), _examTab(), _rxTab(), _dxTab(), _labTab(),
      ]),
    );
  }

  // ---- Exam (specialty templates) ----
  static const templates = {
    'general': ['General appearance', 'Chest / Respiratory', 'CVS', 'Abdomen', 'CNS', 'Throat / ENT'],
    'pediatric': ['Growth / Milestones', 'Immunization status', 'Feeding history', 'Chest / Respiratory', 'Abdomen', 'ENT'],
    'dental': ['Chief dental complaint', 'Gum / Periodontal', 'Oral hygiene', 'X-ray (RVG) findings', 'Treatment plan'],
    'gynae': ['LMP / Cycle', 'Obstetric history (G P L A)', 'Per abdomen', 'Per speculum / Per vaginum'],
    'ophthal': ['Visual acuity R/L', 'Anterior segment', 'Fundus', 'IOP'],
    'derma': ['Lesion morphology', 'Distribution', 'Duration / Itch', 'Diagnosis support'],
  };
  Widget _examTab() => ListView(padding: const EdgeInsets.all(14), children: [
        Wrap(spacing: 8, children: [for (final t in const {'general': 'General', 'pediatric': 'Pediatric', 'dental': 'Dental', 'gynae': 'Gynae', 'ophthal': 'Eye', 'derma': 'Skin'}.entries) ChoiceChip(label: Text(t.value), selected: template == t.key, onSelected: (_) => setState(() => template = t.key))]),
        const SizedBox(height: 10),
        if (template == 'pediatric') Card(color: const Color(0xFFFFF8E1), child: Padding(padding: const EdgeInsets.all(12), child: Text(_pedHint(), style: const TextStyle(fontSize: 13)))),
        if (template == 'dental') const OdontogramCard(),
        for (final f in templates[template]!) Padding(padding: const EdgeInsets.only(bottom: 10), child: TextFormField(initialValue: exam['$template.$f'] ?? '', onChanged: (v) => exam['$template.$f'] = v, maxLines: 2, decoration: InputDecoration(labelText: f, suffixIcon: IconButton(icon: const Icon(Icons.mic_none), tooltip: I18n.t('Voice to text: use the keyboard mic'), onPressed: () => toast(context, I18n.t('Use the keyboard mic button and speak'))) ))),
        TextField(controller: notes, maxLines: 4, decoration: InputDecoration(labelText: I18n.t('Clinical notes'), alignLabelWithHint: true)),
      ]);
  String _pedHint() {
    final age = widget.appt['age'] ?? 0; final w = (timeline?['vitals'] as List?)?.reversed.firstWhere((v) => v['weight'] != null, orElse: () => null);
    final exp = age < 1 ? 9.0 : (age * 2 + 8).toDouble();
    return 'WHO reference: ${age}y bachche ka expected weight ≈ ${exp.toStringAsFixed(1)} kg. ${w != null ? 'Recorded: ${w['weight']} kg.' : ''}\nImmunization: UIP schedule ke hisaab se due vaccines check karein (BCG, OPV, Penta, MR, DPT booster).';
  }

  // ---- Rx builder ----
  Widget _rxTab() => ListView(padding: const EdgeInsets.all(14), children: [
        if (alerts.isNotEmpty) for (final a in alerts) Container(margin: const EdgeInsets.only(bottom: 8), padding: const EdgeInsets.all(10), decoration: BoxDecoration(color: a['severity'] == 'critical' ? const Color(0xFFFDECEA) : const Color(0xFFFFF4E5), borderRadius: BorderRadius.circular(10), border: Border.all(color: a['severity'] == 'critical' ? const Color(0xFFB3261E) : kAccent)), child: Row(children: [Icon(Icons.warning_amber_rounded, color: a['severity'] == 'critical' ? const Color(0xFFB3261E) : kAccent), const SizedBox(width: 8), Expanded(child: Text(a['message'], style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)))])),
        FilledButton.tonalIcon(onPressed: () async { final d = await sheet<Map>(context, (c) => const DrugPicker(), full: true); if (d != null) { setState(() => rx.add({'drug_id': d['id'], 'name': d['name'], 'generic': d['generic'], 'strength': d['strength'], 'dosage': '1-0-1', 'days': 5, 'timing': 'after food'})); _checkCdss(); } }, icon: const Icon(Icons.add), label: Text(I18n.t('Add medicine'))),
        const SizedBox(height: 8),
        if (rx.isEmpty) Padding(padding: EdgeInsets.all(30), child: Empty(I18n.t('No medicines yet'), icon: Icons.medication_outlined)),
        for (var i = 0; i < rx.length; i++) Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [Expanded(child: Text('${rx[i]['name']} ${rx[i]['strength'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))), IconButton(icon: const Icon(Icons.close), onPressed: () { setState(() => rx.removeAt(i)); _checkCdss(); })]),
          Text(rx[i]['generic'] ?? '', style: const TextStyle(color: kMuted, fontSize: 12)), const SizedBox(height: 8),
          Wrap(spacing: 6, children: [for (final d in const ['1-0-0', '0-0-1', '1-0-1', '1-1-1', '0-1-0', 'SOS']) ChoiceChip(label: Text(d), selected: rx[i]['dosage'] == d, onSelected: (_) => setState(() => rx[i]['dosage'] = d == 'SOS' ? '1-0-0' : d))]),
          const SizedBox(height: 6),
          Row(children: [
            const Text('Din: '), IconButton(visualDensity: VisualDensity.compact, icon: const Icon(Icons.remove_circle_outline), onPressed: () => setState(() => rx[i]['days'] = ((rx[i]['days'] as int) - 1).clamp(1, 90))), Text('${rx[i]['days']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)), IconButton(visualDensity: VisualDensity.compact, icon: const Icon(Icons.add_circle_outline), onPressed: () => setState(() => rx[i]['days'] = (rx[i]['days'] as int) + 1)),
            const Spacer(), DropdownButton<String>(value: rx[i]['timing'], underline: SizedBox(), items: [DropdownMenuItem(value: 'after food', child: Text(I18n.t('After food'))), DropdownMenuItem(value: 'before food', child: Text(I18n.t('Before food'))), DropdownMenuItem(value: 'bedtime', child: Text('Sote waqt'))], onChanged: (v) => setState(() => rx[i]['timing'] = v)),
          ]),
        ]))),
        if (rx.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Row(children: [const Text('Rx language: ', style: TextStyle(fontWeight: FontWeight.w700)), const SizedBox(width: 8), SegmentedButton<String>(segments: const [ButtonSegment(value: 'en', label: Text('English')), ButtonSegment(value: 'hi', label: Text('हिन्दी'))], selected: {lang}, onSelectionChanged: (s) => setState(() => lang = s.first))])),
      ]);

  // ---- Diagnosis + ICD-10 + certificates ----
  Widget _dxTab() => ListView(padding: const EdgeInsets.all(14), children: [
        TextField(controller: dx, decoration: const InputDecoration(labelText: 'Diagnosis *')),
        const SizedBox(height: 10),
        OutlinedButton.icon(onPressed: () async { final r = await sheet<Map>(context, (c) => const IcdPicker(), full: true); if (r != null) setState(() { icd = r['code']; if (dx.text.isEmpty) dx.text = r['name']; }); }, icon: const Icon(Icons.manage_search), label: Text(icd == null ? 'ICD-10 code search' : 'ICD-10: $icd')),
        const SizedBox(height: 12), TextField(controller: advice, maxLines: 3, decoration: const InputDecoration(labelText: 'Advice / Diet / Precautions', alignLabelWithHint: true)),
        const SizedBox(height: 12),
        ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.event_repeat, color: kBrand), title: Text(followUp == null ? I18n.t('Set the follow-up date') : 'Follow-up: $followUp'), trailing: const Icon(Icons.chevron_right), onTap: () async { final d = await showDatePicker(context: context, initialDate: DateTime.now().add(const Duration(days: 7)), firstDate: DateTime.now(), lastDate: DateTime.now().add(const Duration(days: 365))); if (d != null) setState(() => followUp = d.toIso8601String().substring(0, 10)); }),
        Section('Certificates & letters', [
          Wrap(spacing: 8, children: [for (final t in const {'fitness': 'Fitness certificate', 'sick': 'Sick leave', 'referral': 'Referral letter'}.entries) ActionChip(avatar: const Icon(Icons.description_outlined, size: 18), label: Text(t.value), onPressed: () => _cert(t.key))]),
        ]),
      ]);
  Future<void> _cert(String type) async {
    final days = TextEditingController(text: '3'), note = TextEditingController();
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(title: const Text('Certificate'), content: Column(mainAxisSize: MainAxisSize.min, children: [if (type == 'sick') TextField(controller: days, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: I18n.t('Rest days'))), const SizedBox(height: 8), TextField(controller: note, decoration: InputDecoration(labelText: type == 'referral' ? 'Kisko / kyun refer' : 'Note (optional)'))]), actions: [FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Generate'))]));
    if (ok != true) return;
    try {
      final r = await Api.post('/api/certificates', {'patient_id': widget.appt['patient_id'], 'visit_id': widget.visitId, 'type': type, 'days': int.tryParse(days.text), 'note': note.text});
      if (!mounted) return;
      showDialog(context: context, builder: (ctx) => AlertDialog(title: Text(r['title']), content: Text('${r['text']}\n\n${r['doctor']}\nReg. ${r['reg_no']}\n${r['date']}'), actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))]));
    } on ApiError catch (e) { if (mounted) toast(context, e.message, error: true); }
  }

  // ---- Lab orders + docs ----
  Widget _labTab() => ListView(padding: const EdgeInsets.all(14), children: [
        Text(I18n.t('Order lab tests'), style: TextStyle(fontWeight: FontWeight.w800)),
        Wrap(spacing: 8, children: [for (final t in tests) FilterChip(label: Text('${t['name']} ${inr(t['price'])}'), selected: labIds.contains(t['id']), onSelected: (v) => setState(() => v ? labIds.add(t['id']) : labIds.remove(t['id'])))]),
        if (labIds.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text('${labIds.length} test(s): visit complete par seedha lab desk par jayenge.', style: const TextStyle(color: kMuted, fontSize: 12))),
        Section(I18n.t('Documents for this patient'), [
          for (final d in ((timeline?['documents'] as List?) ?? [])) Card(child: ListTile(dense: true, leading: Icon(d['kind'] == 'ecg' ? Icons.monitor_heart : d['kind'] == 'dicom' ? Icons.image_search : Icons.description, color: kBrand), title: Text(d['title'] ?? d['kind']), subtitle: Text('${d['kind']} • ${d['created_at'].toString().substring(0, 10)} • ${d['source'] ?? ''}'))),
          if (((timeline?['documents'] as List?) ?? []).isEmpty) const Text('ECG / imaging / external reports yahan dikhenge', style: TextStyle(color: kMuted)),
        ]),
        const SizedBox(height: 8),
        OutlinedButton.icon(onPressed: () async { try { await Api.post('/api/devices/simulate', {'kind': 'ecg', 'uhid': (timeline!['patient'] as Map)['uhid']}); await _init(); if (mounted) toast(context, I18n.t('Captured from the ECG machine and linked to this visit')); } on ApiError catch (e) { if (mounted) toast(context, e.message, error: true); } }, icon: const Icon(Icons.monitor_heart), label: const Text('ECG capture (device test)')),
      ]);
}

class DrugPicker extends StatefulWidget {
  const DrugPicker({super.key});
  @override
  State<DrugPicker> createState() => _DrugPickerState();
}

class _DrugPickerState extends State<DrugPicker> {
  List res = []; Timer? t;
  @override
  void initState() { super.initState(); _s(''); }
  void _s(String v) { t?.cancel(); t = Timer(const Duration(milliseconds: 250), () async { try { final r = await Api.get('/api/drugs', {'q': v}); if (mounted) setState(() => res = r); } catch (_) {} }); }
  @override
  Widget build(BuildContext context) => Scaffold(backgroundColor: Colors.white, appBar: AppBar(title: Text(I18n.t('Find medicine')), leading: IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context))), body: Column(children: [
        Padding(padding: const EdgeInsets.all(12), child: TextField(autofocus: true, onChanged: _s, decoration: const InputDecoration(hintText: 'Brand ya generic naam', prefixIcon: Icon(Icons.search)))),
        Expanded(child: ListView(children: [for (final d in res) ListTile(title: Text('${d['name']} ${d['strength'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w700)), subtitle: Text('${d['generic']} • ${d['form']}'), trailing: Pill(d['stock'] > 0 ? 'stock ${d['stock']}' : 'out of stock', color: d['stock'] > 0 ? const Color(0xFF1E8E3E) : const Color(0xFFB3261E)), onTap: () => Navigator.pop(context, d))])),
      ]));
}

class IcdPicker extends StatefulWidget {
  const IcdPicker({super.key});
  @override
  State<IcdPicker> createState() => _IcdPickerState();
}

class _IcdPickerState extends State<IcdPicker> {
  List res = [];
  @override
  void initState() { super.initState(); _s(''); }
  Future<void> _s(String v) async { try { final r = await Api.get('/api/icd10', {'q': v}); if (mounted) setState(() => res = r); } catch (_) {} }
  @override
  Widget build(BuildContext context) => Scaffold(backgroundColor: Colors.white, appBar: AppBar(title: const Text('ICD-10 diagnosis'), leading: IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context))), body: Column(children: [
        Padding(padding: const EdgeInsets.all(12), child: TextField(autofocus: true, onChanged: _s, decoration: const InputDecoration(hintText: 'Diagnosis ya code', prefixIcon: Icon(Icons.search)))),
        Expanded(child: ListView(children: [for (final d in res) ListTile(leading: Pill(d['code'], color: kBrand), title: Text(d['name']), onTap: () => Navigator.pop(context, d))])),
      ]));
}

class OdontogramCard extends StatefulWidget {
  const OdontogramCard({super.key});
  @override
  State<OdontogramCard> createState() => _OdontogramCardState();
}

class _OdontogramCardState extends State<OdontogramCard> {
  final sel = <int, String>{};
  static const upper = [18, 17, 16, 15, 14, 13, 12, 11, 21, 22, 23, 24, 25, 26, 27, 28], lower = [48, 47, 46, 45, 44, 43, 42, 41, 31, 32, 33, 34, 35, 36, 37, 38];
  static const cond = ['', 'Caries', 'Filled', 'Missing', 'RCT'];
  Color _c(String? s) => s == 'Caries' ? const Color(0xFFB3261E) : s == 'Filled' ? const Color(0xFF1A73E8) : s == 'Missing' ? kMuted : s == 'RCT' ? kAccent : Colors.white;
  Widget _row(List<int> teeth) => Row(children: [for (final t in teeth) Expanded(child: GestureDetector(
        onTap: () => setState(() { final cur = sel[t] ?? ''; final n = cond[(cond.indexOf(cur) + 1) % cond.length]; if (n.isEmpty) { sel.remove(t); } else { sel[t] = n; } }),
        child: Container(margin: const EdgeInsets.all(1.5), height: 34, alignment: Alignment.center, decoration: BoxDecoration(color: _c(sel[t]), borderRadius: BorderRadius.circular(7), border: Border.all(color: kBrand)), child: Text('$t', style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: sel[t] == null ? kInk : Colors.white)))))]);
  @override
  Widget build(BuildContext context) => Card(child: Padding(padding: const EdgeInsets.all(10), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(I18n.t('Odontogram (tap a tooth to change its condition)'), style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13)), const SizedBox(height: 8), _row(upper), const SizedBox(height: 6), _row(lower), const SizedBox(height: 8),
        Wrap(spacing: 10, children: [for (final c in cond.skip(1)) Row(mainAxisSize: MainAxisSize.min, children: [Container(width: 12, height: 12, color: _c(c)), const SizedBox(width: 4), Text(c, style: const TextStyle(fontSize: 11))])]),
      ])));
}
