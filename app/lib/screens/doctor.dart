import 'dart:async';
import 'package:flutter/material.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:url_launcher/url_launcher.dart';
import '../i18n.dart';
import '../core.dart';
import 'common.dart';
import '../design.dart';
import 'clinical_cards.dart';
import 'ops.dart';
import 'rx.dart';
import 'live.dart';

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

  /// Teleconsultation: one room per appointment, so the patient who booked on
  /// the app or the website is waiting in exactly this call. Free Jitsi room,
  /// no gateway and no commission.
  Future<void> _joinVideo(Map a) async {
    try {
      final r = await Api.post('/api/telemedicine/rooms', {'appointment_id': a['id']});
      final url = (r['join_url'] ?? '').toString();
      if (url.isEmpty) throw ApiError('Video room ka link nahi mila');
      final ok = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
      if (!ok && mounted) toast(context, 'Video room: $url', error: false);
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    }
  }

  static bool _isRemote(Map a) {
    final c = (a['channel'] ?? '').toString();
    return c == 'app' || c == 'website' || c == 'video' || c == 'teleconsult';
  }

  Future<void> _continue(Map cur) async {
    try {
      final qv = await Api.get('/api/patients/${cur['patient_id']}/timeline');
      final visits = (qv['visits'] as List);
      final open = visits.firstWhere((v) => v['appointment_id'] == cur['id'], orElse: () => null);
      if (open != null && mounted) {
        await Navigator.push(context, MaterialPageRoute(builder: (_) => ConsultScreen(visitId: open['id'], appt: Map.from(cur))));
        key.currentState?.reload();
      } else if (mounted) {
        toast(context, I18n.t('No open visit for this patient'), error: true);
      }
    } on ApiError catch (e) { if (mounted) toast(context, e.message, error: true); }
  }

  @override
  Widget build(BuildContext context) => Loader<Map>(key: key, load: _load, builder: (c, q, reload) {
        final cur = q['current'] as Map?;
        final waiting = List.from(q['waiting'] ?? []);
        final seen = (q['done'] as List?)?.length ?? 0;
        return PageScroll(maxWidth: 1120, children: [
          PageHead(
            crumb: I18n.t('Consultation room'),
            title: '${I18n.t('Good day')}, ${(Api.user!['name'] ?? '').toString().split(' ').first}',
            sub: '${waiting.length} ${I18n.t('waiting')} • ${seen} ${I18n.t('seen today')}',
            actions: [
              OutlinedButton.icon(onPressed: () => key.currentState?.reload(), icon: const Icon(Icons.refresh_rounded, size: 18), label: Text(I18n.t('Refresh'))),
              FilledButton.icon(
                onPressed: busy || (waiting.isEmpty && cur == null) ? null : _callNext,
                icon: busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.campaign_rounded, size: 18),
                label: Text(I18n.t('Call next patient')),
              ),
            ],
          ),

          Row(children: [
            Expanded(child: StatTile(label: I18n.t('In the queue'), value: '${waiting.length}', icon: Icons.groups_2_outlined, color: T.brand, sub: I18n.t('waiting to be seen'), onTap: () {})),
            const SizedBox(width: 12),
            Expanded(child: StatTile(label: I18n.t('Seen today'), value: '$seen', icon: Icons.task_alt_rounded, color: T.green, sub: I18n.t('consultations closed'))),
            const SizedBox(width: 12),
            Expanded(child: StatTile(label: I18n.t('With me now'), value: cur == null ? '0' : '1', icon: Icons.medical_services_outlined, color: cur == null ? T.muted : T.violet, sub: cur == null ? I18n.t('room is free') : '#${cur['token'] ?? ''} ${cur['patient_name'] ?? ''}')),
            const SizedBox(width: 12),
            Expanded(child: StatTile(label: I18n.t('Total today'), value: '${waiting.length + seen + (cur == null ? 0 : 1)}', icon: Icons.event_available_outlined, color: T.cyan, sub: I18n.t('booked and walk-in'))),
          ]),
          const SizedBox(height: 16),

          LiveWall(compact: true, maxTiles: 4),
          const SizedBox(height: 16),
          if (cur != null) ...[
            LiveVitalsPanel(patientId: cur['patient_id'] as int, visitId: null),
            const SizedBox(height: 16),
          ],
          // Now serving / empty state
          Container(
            decoration: BoxDecoration(gradient: T.gradDeep, borderRadius: BorderRadius.circular(T.rXl), boxShadow: T.lift),
            padding: const EdgeInsets.all(22),
            child: cur == null
                ? Row(children: [
                    Container(width: 62, height: 62, decoration: BoxDecoration(color: Colors.white.withValues(alpha: .14), borderRadius: BorderRadius.circular(18)), child: const Icon(Icons.check_circle_outline_rounded, color: Colors.white, size: 30)),
                    const SizedBox(width: 16),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(waiting.isEmpty ? I18n.t('The queue is clear') : '${waiting.length} ${I18n.t('patients waiting')}', style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w900)),
                      const SizedBox(height: 3),
                      Text(waiting.isEmpty ? I18n.t('Nobody is waiting right now.') : '${I18n.t('Next')}: #${waiting.first['token']} ${waiting.first['patient_name']}', style: TextStyle(color: Colors.white.withValues(alpha: .76), fontSize: 12.5)),
                    ])),
                    if (waiting.isNotEmpty)
                      FilledButton.icon(
                        onPressed: busy ? null : _callNext,
                        style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: T.brandDark, minimumSize: const Size(0, 48)),
                        icon: const Icon(Icons.play_arrow_rounded, size: 20),
                        label: Text(I18n.t('Start consultation')),
                      ),
                  ])
                : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5), decoration: BoxDecoration(color: const Color(0xFF7CE3B6).withValues(alpha: .22), borderRadius: BorderRadius.circular(30)), child: Row(children: [
                        Container(width: 7, height: 7, decoration: const BoxDecoration(color: Color(0xFF7CE3B6), shape: BoxShape.circle)),
                        const SizedBox(width: 6),
                        Text(I18n.t('IN CONSULTATION').toUpperCase(), style: const TextStyle(color: Color(0xFFB9F5DA), fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 1)),
                      ])),
                      const Spacer(),
                      Text('#${cur['token']}', style: const TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w900, letterSpacing: -.8)),
                    ]),
                    const SizedBox(height: 12),
                    Row(children: [
                      Avatar('${cur['patient_name']}', size: 54, ring: false),
                      const SizedBox(width: 14),
                      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${cur['patient_name']}', style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w900, letterSpacing: -.5)),
                        Text('${cur['age'] ?? '-'} ${I18n.t('yrs')} • ${cur['gender'] ?? ''} • ${cur['reason'] ?? ''}', style: TextStyle(color: Colors.white.withValues(alpha: .76), fontSize: 12.5)),
                      ])),
                      if (_isRemote(cur)) ...[
                        OutlinedButton.icon(
                          onPressed: () => _joinVideo(cur),
                          style: OutlinedButton.styleFrom(foregroundColor: Colors.white, side: BorderSide(color: Colors.white.withValues(alpha: .5)), minimumSize: const Size(0, 48)),
                          icon: const Icon(Icons.videocam_rounded, size: 18),
                          label: Text(I18n.t('Video')),
                        ),
                        const SizedBox(width: 8),
                      ],
                      FilledButton.icon(
                        onPressed: () => _continue(cur),
                        style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: T.brandDark, minimumSize: const Size(0, 48)),
                        icon: const Icon(Icons.play_arrow_rounded, size: 20),
                        label: Text(I18n.t('Continue')),
                      ),
                    ]),
                  ]),
          ),

          SectionHead(I18n.t('Queue'), sub: I18n.t('Ordered by priority, then token')),
          if (waiting.isEmpty)
            Surface(child: Blank(title: I18n.t('No patient waiting'), body: I18n.t('Reception adds walk-ins and online bookings here.'), icon: Icons.event_available_outlined))
          else
            for (final a in waiting)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Surface(
                  padding: const EdgeInsets.all(14),
                  child: Row(children: [
                    Container(
                      width: 54, height: 54,
                      decoration: BoxDecoration(color: T.brandSoft, borderRadius: BorderRadius.circular(15), border: Border.all(color: T.brand.withValues(alpha: .2))),
                      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                        Text('${a['position']}', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: T.brand, height: 1.05)),
                        Text(I18n.t('IN LINE').toUpperCase(), style: Tx.label.copyWith(fontSize: 7.5, color: T.brand)),
                      ]),
                    ),
                    const SizedBox(width: 13),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Flexible(child: Text('#${a['token']} ${a['patient_name']}', style: Tx.h2, overflow: TextOverflow.ellipsis)),
                        const SizedBox(width: 8),
                        if (a['priority'] != null) Priority(a['priority']),
                      ]),
                      const SizedBox(height: 3),
                      Text('${a['reason'] ?? ''}', style: Tx.small.copyWith(fontSize: 12), maxLines: 1, overflow: TextOverflow.ellipsis),
                      const SizedBox(height: 5),
                      Row(children: [
                        Tag(a['status'] == 'triaged' ? I18n.t('Vitals ready') : I18n.t('Triage pending'), color: a['status'] == 'triaged' ? T.green : T.amber, dot: true),
                        const SizedBox(width: 8),
                        const Icon(Icons.schedule_rounded, size: 13, color: T.faint),
                        const SizedBox(width: 3),
                        Text('~${a['eta_min']} ${I18n.t('min')}', style: Tx.tiny),
                      ]),
                    ])),
                    if (_isRemote(a))
                      IconButton(
                        tooltip: I18n.t('Start the video consult'),
                        onPressed: () => _joinVideo(a),
                        icon: const Icon(Icons.videocam_rounded, color: T.brand),
                      ),
                    IconButton(
                      tooltip: I18n.t('Patient 360'),
                      onPressed: () => Navigator.push(c, MaterialPageRoute(builder: (_) => PatientTimeline(patientId: a['patient_id'] as int))),
                      icon: const Icon(Icons.person_search_outlined, color: T.muted),
                    ),
                  ]),
                ),
              ),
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

class _ConsultScreenState extends State<ConsultScreen> {
  Map? timeline; Map? visit; bool busy = false;
  final notes = TextEditingController(), advice = TextEditingController(), dx = TextEditingController();
  String? icd; String? followUp; String lang = 'en';
  final exam = <String, dynamic>{}; String template = 'general';
  final rx = <Map>[]; final labIds = <int>{}; List alerts = []; List<Map> tests = [];
  int tab = 0;

  static const _tabs = ['Examination', 'Prescription', 'Diagnosis', 'Lab & reports', 'History'];

  @override
  void initState() { super.initState(); _init(); }

  Future<void> _init() async {
    try {
      final v = await Api.get('/api/visits/${widget.visitId}');
      final t = await Api.get('/api/patients/${widget.appt['patient_id']}/timeline');
      final lt = await Api.get('/api/lab/tests');
      if (!mounted) return;
      setState(() {
        visit = v; timeline = t; template = v['template'] ?? 'general'; tests = List<Map>.from(lt);
        if ((v['notes'] ?? '').toString().isNotEmpty) notes.text = v['notes'];
        if ((v['advice'] ?? '').toString().isNotEmpty) advice.text = v['advice'];
        if ((v['diagnosis'] ?? '').toString().isNotEmpty) dx.text = v['diagnosis'];
        icd = v['icd10'];
        followUp = v['follow_up_date'];
        if (v['exam'] is Map) exam.addAll(Map.from(v['exam']));
      });
    } on ApiError catch (e) { if (mounted) toast(context, e.message, error: true); }
  }

  Future<void> _checkCdss() async {
    if (rx.isEmpty) { setState(() => alerts = []); return; }
    try { final r = await Api.post('/api/cdss/check', {'drug_ids': rx.map((e) => e['drug_id']).toList(), 'patient_id': widget.appt['patient_id']}); if (mounted) setState(() => alerts = r['alerts']); } catch (_) {}
  }

  Future<void> _complete({bool override = false}) async {
    if (dx.text.trim().isEmpty) { toast(context, I18n.t('Write a diagnosis first'), error: true); setState(() => tab = 2); return; }
    setState(() => busy = true);
    try {
      final r = await Api.post('/api/visits/${widget.visitId}/complete', {
        'items': rx.map((e) => {'drug_id': e['drug_id'], 'dosage': e['dosage'], 'days': e['days'], 'timing': e['timing']}).toList(),
        'lab_test_ids': labIds.toList(), 'language': lang, 'override': override,
        'diagnosis': dx.text.trim(), 'icd10': icd, 'advice': advice.text, 'notes': notes.text, 'follow_up_date': followUp, 'exam': exam,
      });
      if (!mounted) return;
      toast(context, I18n.t('Visit complete. Prescription sent to pharmacy and lab.'));
      // The printed prescription is what the patient carries home, so offer it
      // right here instead of hiding it in a menu.
      final rxId = r is Map ? r['prescription_id'] : null;
      if (rxId != null) {
        final print = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            icon: const Icon(Icons.print_outlined, color: T.brand, size: 36),
            title: Text(I18n.t('Prescription ready')),
            content: Text(I18n.t('Print it for the patient, or let them open it in the app.')),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(I18n.t('Later'))),
              FilledButton.icon(onPressed: () => Navigator.pop(ctx, true), icon: const Icon(Icons.print_outlined, size: 18), label: Text(I18n.t('Print prescription'))),
            ],
          ),
        );
        if (print == true && mounted) await openDoc(context, '/api/prescriptions/$rxId/pdf');
      }
      if (!mounted) return;
      Navigator.pop(context, r);
    } on ApiError catch (e) {
      if (e.status == 409 && e.body is Map && e.body['alerts'] != null) {
        setState(() => alerts = e.body['alerts']);
        if (!mounted) return;
        final go = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
          icon: const Icon(Icons.warning_amber_rounded, color: T.red, size: 40),
          title: Text(I18n.t('Clinical alert')),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final a in alerts) Padding(padding: const EdgeInsets.only(bottom: 6), child: Text('• ${a['message']}', style: const TextStyle(fontWeight: FontWeight.w600))),
          ]),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(I18n.t('Change medicine'))), TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(I18n.t('Write anyway'), style: const TextStyle(color: T.red)))],
        ));
        if (go == true) { await _complete(override: true); return; }
        setState(() => tab = 1);
      } else if (mounted) { toast(context, e.message, error: true); }
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.appt;
    final p = Map.from((timeline?['patient'] as Map?) ?? {});
    final wide = MediaQuery.sizeOf(context).width >= 1000;
    final name = '${a['patient_name'] ?? p['name'] ?? 'Patient'}';
    final vitals = List.from((timeline?['vitals'] as List?) ?? []);
    final latest = vitals.isEmpty ? null : Map.from(vitals.last);

    final content = timeline == null
        ? const Center(child: CircularProgressIndicator())
        : Column(children: [
            Container(
              color: Colors.white,
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
              child: Row(children: [
                Expanded(child: SegTabs(items: [for (final t in _tabs) I18n.t(t)], index: tab, onChanged: (i) => setState(() => tab = i))),
                const SizedBox(width: 10),
                Tag('${rx.length} ${I18n.t('medicines')}', color: T.violet, icon: Icons.medication_outlined),
                const SizedBox(width: 6),
                Tag('${labIds.length} ${I18n.t('tests')}', color: T.cyan, icon: Icons.biotech_outlined),
              ]),
            ),
            const Divider(height: 1, color: T.line),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(18),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 900),
                    child: switch (tab) {
                      0 => _examTab(),
                      1 => _rxTab(),
                      2 => _dxTab(),
                      3 => _labTab(),
                      _ => _historyTab(),
                    },
                  ),
                ),
              ),
            ),
          ]);

    return Scaffold(
      backgroundColor: T.page,
      body: Column(children: [
        _topBar(a, p, name),
        Expanded(
          child: wide
              ? Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  SizedBox(width: 320, child: SingleChildScrollView(padding: const EdgeInsets.all(16), child: _sidePanel(p, latest, vitals))),
                  const VerticalDivider(width: 1, color: T.line),
                  Expanded(child: content),
                ])
              : content,
        ),
        _footer(),
      ]),
    );
  }

  Widget _topBar(Map a, Map p, String name) => Container(
        color: Colors.white,
        padding: const EdgeInsets.fromLTRB(8, 10, 16, 10),
        child: Row(children: [
          IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.arrow_back_rounded)),
          Avatar(name, size: 40),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Flexible(child: Text(name, style: Tx.h2, maxLines: 1, overflow: TextOverflow.ellipsis)),
                const SizedBox(width: 8),
                Tag('#${a['token'] ?? ''}', color: T.brand),
                if (a['priority'] != null) ...[const SizedBox(width: 6), Priority(a['priority'])],
              ]),
              const SizedBox(height: 2),
              Text('${a['age'] ?? '-'} ${I18n.t('yrs')} • ${a['gender'] ?? ''} • ${p['uhid'] ?? ''} • ${a['reason'] ?? I18n.t('Consultation')}', style: Tx.tiny),
            ]),
          ),
          if ((p['allergies_list'] as List?)?.isNotEmpty == true)
            Padding(padding: const EdgeInsets.only(right: 8), child: Tag('${I18n.t('Allergy')}: ${(p['allergies_list'] as List).join(', ')}', color: T.red, icon: Icons.warning_amber_rounded)),
          OutlinedButton.icon(
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => PatientTimeline(patientId: widget.appt['patient_id'] as int))),
            icon: const Icon(Icons.person_search_outlined, size: 17),
            label: Text(I18n.t('Patient 360')),
          ),
        ]),
      );

  Widget _sidePanel(Map p, Map? latest, List vitals) {
    Widget cell(String label, String value, Color color) => Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 10),
            decoration: BoxDecoration(color: color.withValues(alpha: .07), borderRadius: BorderRadius.circular(11), border: Border.all(color: color.withValues(alpha: .16))),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label.toUpperCase(), style: Tx.label.copyWith(fontSize: 9, color: color)),
              const SizedBox(height: 2),
              Text(value, style: Tx.h3.copyWith(fontSize: 13.5)),
            ]),
          ),
        );
    final visits = List.from((timeline?['visits'] as List?) ?? []);
    final meds = List.from((timeline?['active_medications'] as List?) ?? []);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Surface(
        padding: const EdgeInsets.all(14),
        title: I18n.t('At a glance'),
        child: Column(children: [
          Row(children: [cell('BP', '${latest?['bp_sys'] ?? '—'}/${latest?['bp_dia'] ?? '—'}', T.red), const SizedBox(width: 8), cell('Pulse', '${latest?['pulse'] ?? '—'}', T.violet)]),
          const SizedBox(height: 8),
          Row(children: [cell('SpO2', '${latest?['spo2'] ?? '—'}%', T.cyan), const SizedBox(width: 8), cell('Temp', '${latest?['temp'] ?? '—'}°F', T.amber)]),
          const SizedBox(height: 8),
          Row(children: [cell('Weight', '${latest?['weight'] ?? '—'} kg', T.green), const SizedBox(width: 8), cell('Visits', '${visits.length}', T.brand)]),
          if (latest == null) Padding(padding: const EdgeInsets.only(top: 10), child: Banner2(text: I18n.t('No vitals captured yet. Ask the nurse or use a connected machine.'), icon: Icons.sensors_off_rounded, color: T.amber)),
        ]),
      ),
      const SizedBox(height: 12),
      Surface(
        padding: const EdgeInsets.all(14),
        title: I18n.t('Patient flags'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _flag(I18n.t('Chronic'), (p['chronic'] ?? '').toString().isEmpty ? I18n.t('None') : '${p['chronic']}', T.violet),
          const SizedBox(height: 8),
          _flag(I18n.t('Allergies'), (p['allergies_list'] as List?)?.isEmpty ?? true ? I18n.t('None known') : '${(p['allergies_list'] as List).join(', ')}', T.red),
          const SizedBox(height: 8),
          _flag(I18n.t('On medicines'), meds.isEmpty ? I18n.t('None') : '${meds.length}', T.brand),
        ]),
      ),
      const SizedBox(height: 12),
      Surface(
        padding: const EdgeInsets.all(14),
        title: I18n.t('Previous visits'),
        child: visits.isEmpty
            ? Text(I18n.t('This is the first visit.'), style: Tx.small)
            : Column(children: [
                for (final v in visits.take(4))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 9),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Container(width: 6, height: 6, margin: const EdgeInsets.only(top: 5, right: 8), decoration: const BoxDecoration(color: T.brand, shape: BoxShape.circle)),
                      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${v['diagnosis'] ?? I18n.t('Consultation')}', style: Tx.h3.copyWith(fontSize: 12.5), maxLines: 2),
                        Text('${(v['created_at'] ?? '').toString().substring(0, 10)} • ${v['doctor_name'] ?? ''}', style: Tx.tiny.copyWith(fontSize: 10.5)),
                      ])),
                    ]),
                  ),
              ]),
      ),
    ]);
  }

  Widget _flag(String label, String value, Color color) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(width: 8, height: 8, margin: const EdgeInsets.only(top: 4, right: 8), decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        SizedBox(width: 74, child: Text(label, style: Tx.tiny.copyWith(fontWeight: FontWeight.w700))),
        Expanded(child: Text(value, style: Tx.small.copyWith(color: T.ink, fontWeight: FontWeight.w600))),
      ]);

  Widget _footer() => Container(
        decoration: const BoxDecoration(color: Colors.white, border: Border(top: BorderSide(color: T.line))),
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
        child: SafeArea(
          top: false,
          child: Row(children: [
            if (alerts.isNotEmpty)
              Padding(padding: const EdgeInsets.only(right: 12), child: Tag('${alerts.length} ${I18n.t('alerts')}', color: T.red, icon: Icons.warning_amber_rounded)),
            Expanded(child: Text('${I18n.t('Diagnosis')}: ${dx.text.isEmpty ? '—' : dx.text}  •  ${I18n.t('Medicines')}: ${rx.length}  •  ${I18n.t('Tests')}: ${labIds.length}', style: Tx.tiny, maxLines: 1, overflow: TextOverflow.ellipsis)),
            const SizedBox(width: 10),
            OutlinedButton.icon(onPressed: () => setState(() => tab = 1), icon: const Icon(Icons.medication_outlined, size: 17), label: Text(I18n.t('Prescription'))),
            const SizedBox(width: 8),
            FilledButton.icon(
              onPressed: busy || timeline == null ? null : () => _complete(),
              style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
              icon: busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.done_all_rounded, size: 18),
              label: Text(I18n.t('Complete visit')),
            ),
          ]),
        ),
      );

  // ---- Exam (specialty templates) ----
  static const templates = {
    'general': ['General appearance', 'Chest / Respiratory', 'CVS', 'Abdomen', 'CNS', 'Throat / ENT'],
    'pediatric': ['Growth / Milestones', 'Immunization status', 'Feeding history', 'Chest / Respiratory', 'Abdomen', 'ENT'],
    'dental': ['Chief dental complaint', 'Gum / Periodontal', 'Oral hygiene', 'X-ray (RVG) findings', 'Treatment plan'],
    'gynae': ['LMP / Cycle', 'Obstetric history (G P L A)', 'Per abdomen', 'Per speculum / Per vaginum'],
    'ophthal': ['Visual acuity R/L', 'Anterior segment', 'Fundus', 'IOP'],
    'derma': ['Lesion morphology', 'Distribution', 'Duration / Itch', 'Diagnosis support'],
  };

  Widget _examTab() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Surface(
          title: I18n.t('Examination'),
          sub: I18n.t('Pick a template, then type or dictate each finding'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SegTabs(
              items: const ['General', 'Pediatric', 'Dental', 'Gynae', 'Eye', 'Skin'],
              index: const ['general', 'pediatric', 'dental', 'gynae', 'ophthal', 'derma'].indexOf(template).clamp(0, 5),
              onChanged: (i) => setState(() => template = const ['general', 'pediatric', 'dental', 'gynae', 'ophthal', 'derma'][i]),
            ),
            const SizedBox(height: 14),
            if (template == 'pediatric') ...[Banner2(text: _pedHint(), icon: Icons.child_care_rounded, color: T.amber), const SizedBox(height: 12)],
            if (template == 'dental') ...[const OdontogramCard(), const SizedBox(height: 12)],
            for (final f in templates[template]!)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: TextFormField(
                  initialValue: exam['$template.$f'] ?? '',
                  onChanged: (v) => exam['$template.$f'] = v,
                  maxLines: 2,
                  decoration: InputDecoration(
                    labelText: f,
                    suffixIcon: IconButton(icon: const Icon(Icons.mic_none_rounded), tooltip: I18n.t('Voice to text: use the keyboard mic'), onPressed: () => toast(context, I18n.t('Use the keyboard mic button and speak'))),
                  ),
                ),
              ),
            TextField(controller: notes, maxLines: 4, decoration: InputDecoration(labelText: I18n.t('Clinical notes'), alignLabelWithHint: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(T.rSm)))),
          ]),
        ),
      ]);

  String _pedHint() {
    final age = widget.appt['age'] ?? 0;
    final w = (timeline?['vitals'] as List?)?.reversed.firstWhere((v) => v['weight'] != null, orElse: () => null);
    final exp = age < 1 ? 9.0 : (age * 2 + 8).toDouble();
    return 'WHO reference: at ${age}y the expected weight is about ${exp.toStringAsFixed(1)} kg. ${w != null ? 'Recorded: ${w['weight']} kg.' : ''} Check the UIP schedule for due vaccines (BCG, OPV, Penta, MR, DPT booster).';
  }

  // ---- speed tools: dictation, repeat prescription, templates --------------
  bool _listening = false;
  final _speech = stt.SpeechToText();

  Future<void> _dictate() async {
    if (_listening) {
      await _speech.stop();
      if (mounted) setState(() => _listening = false);
      return;
    }
    final ok = await _speech.initialize(onStatus: (st) {
      if (st == 'done' || st == 'notListening') { if (mounted) setState(() => _listening = false); }
    });
    if (!ok) {
      if (mounted) toast(context, I18n.t('Microphone not available on this device'), error: true);
      return;
    }
    setState(() => _listening = true);
    await _speech.listen(
      listenOptions: stt.SpeechListenOptions(localeId: 'hi_IN'),
      onResult: (r) {
        final text = r.recognizedWords;
        final base = advice.text.trim();
        advice.text = base.isEmpty ? text : '$base $text';
        advice.selection = TextSelection.fromPosition(TextPosition(offset: advice.text.length));
        if (mounted) setState(() {});
      },
    );
  }

  Future<void> _repeatLast() async {
    try {
      final last = await Api.get('/api/rx/last', {'patient_id': '${widget.appt['patient_id']}'});
      if (last == null) { if (mounted) toast(context, I18n.t('No previous prescription for this patient')); return; }
      final items = List.from((last as Map)['items'] ?? []);
      if (items.isEmpty) return;
      setState(() {
        rx.clear();
        for (final i in items) {
          rx.add({'drug_id': i['drug_id'], 'name': i['name'], 'generic': i['generic'], 'strength': i['strength'], 'dosage': i['dosage'] ?? '1-0-1', 'days': i['days'] ?? 5, 'timing': i['timing'] ?? 'after food'});
        }
        if ((last['advice'] ?? '').toString().isNotEmpty && advice.text.isEmpty) advice.text = last['advice'];
        if ((last['diagnosis'] ?? '').toString().isNotEmpty && dx.text.isEmpty) dx.text = last['diagnosis'];
      });
      _checkCdss();
      if (mounted) toast(context, '${items.length} ${I18n.t('medicines copied from')} ${last['visit_date']}');
    } catch (e) {
      if (mounted) toast(context, '$e', error: true);
    }
  }

  Future<void> _templates() async {
    try {
      final list = List.from(await Api.get('/api/rx/templates'));
      if (!mounted) return;
      final picked = await showModalBottomSheet<Map>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
        builder: (c) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SheetHead(title: I18n.t('My templates'), sub: I18n.t('One tap fills the whole prescription')),
            const SizedBox(height: 8),
            if (list.isEmpty)
              Blank(title: I18n.t('No templates yet'), body: I18n.t('Build a prescription once and save it as a template.'), icon: Icons.bookmark_border_rounded)
            else
              for (final t in list)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('${t['name']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
                  subtitle: Text('${List.from(t['items'] ?? []).length} ${I18n.t('medicines')} • ${t['diagnosis'] ?? ''}', style: Tx.tiny),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline_rounded, size: 18),
                    onPressed: () async { await Api.delete('/api/rx/templates/${t['id']}'); Navigator.pop(c); _templates(); },
                  ),
                  onTap: () => Navigator.pop(c, Map.from(t)),
                ),
            const SizedBox(height: 6),
            OutlinedButton.icon(
              onPressed: () async {
                if (rx.isEmpty) { if (c.mounted) toast(c, I18n.t('Add at least one medicine first'), error: true); return; }
                final name = TextEditingController(text: dx.text.isEmpty ? 'Template' : dx.text);
                final ok = await showDialog<bool>(context: c, builder: (x) => AlertDialog(
                  title: Text(I18n.t('Save as template')),
                  content: TextField(controller: name, decoration: InputDecoration(labelText: I18n.t('Template name'))),
                  actions: [TextButton(onPressed: () => Navigator.pop(x, false), child: Text(I18n.t('Cancel'))), FilledButton(onPressed: () => Navigator.pop(x, true), child: Text(I18n.t('Save')))],
                ));
                if (ok == true) {
                  await Api.post('/api/rx/templates', {'name': name.text, 'diagnosis': dx.text, 'advice': advice.text, 'items': rx});
                  if (c.mounted) { Navigator.pop(c); toast(c, I18n.t('Template saved')); }
                }
              },
              icon: const Icon(Icons.add_rounded, size: 16),
              label: Text(I18n.t('Save current as template')),
            ),
          ]),
        ),
      );
      if (picked == null) return;
      setState(() {
        rx.clear();
        for (final i in List.from(picked['items'] ?? [])) {
          rx.add({'drug_id': i['drug_id'], 'name': i['name'], 'generic': i['generic'], 'strength': i['strength'], 'dosage': i['dosage'] ?? '1-0-1', 'days': i['days'] ?? 5, 'timing': i['timing'] ?? 'after food'});
        }
        if ((picked['advice'] ?? '').toString().isNotEmpty) advice.text = picked['advice'];
        if ((picked['diagnosis'] ?? '').toString().isNotEmpty) dx.text = picked['diagnosis'];
      });
      _checkCdss();
    } catch (e) {
      if (mounted) toast(context, '$e', error: true);
    }
  }

  // ---- Rx builder ----
  Widget _rxTab() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (alerts.isNotEmpty) ...[
          for (final a in alerts)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Banner2(
                title: '${a['severity'] ?? ''}'.toUpperCase(),
                text: '${a['message']}',
                icon: Icons.warning_amber_rounded,
                color: a['severity'] == 'critical' ? T.red : T.amber,
              ),
            ),
        ],
        Surface(
          title: I18n.t('Prescription'),
          sub: '${rx.length} ${I18n.t('medicines')} • ${I18n.t('interaction check runs on every add')}',
          action: Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton.icon(
              onPressed: () async {
                final d = await sheet<Map>(context, (c) => const DrugPicker(), full: true);
                if (d != null) {
                  setState(() => rx.add({'drug_id': d['id'], 'name': d['name'], 'generic': d['generic'], 'strength': d['strength'], 'dosage': '1-0-1', 'days': 5, 'timing': 'after food'}));
                  _checkCdss();
                }
              },
              icon: const Icon(Icons.add_rounded, size: 18),
              label: Text(I18n.t('Add medicine')),
            ),
            OutlinedButton.icon(
              onPressed: _repeatLast,
              icon: const Icon(Icons.replay_rounded, size: 16),
              label: Text(I18n.t('Repeat last')),
            ),
            OutlinedButton.icon(
              onPressed: _templates,
              icon: const Icon(Icons.bookmark_border_rounded, size: 16),
              label: Text(I18n.t('Templates')),
            ),
            OutlinedButton.icon(
              onPressed: () => showDoseCalculator(context, weight: (timeline?['vitals'] as List?)?.isNotEmpty == true ? null : null),
              icon: const Icon(Icons.calculate_outlined, size: 16),
              label: Text(I18n.t('Dose')),
            ),
          ]),
          child: rx.isEmpty
              ? Blank(title: I18n.t('No medicines yet'), body: I18n.t('Search by brand or generic name.'), icon: Icons.medication_outlined)
              : Column(children: [
                  for (var i = 0; i < rx.length; i++) _rxCard(i),
                  const SizedBox(height: 8),
                  Row(children: [
                    Text(I18n.t('Rx language'), style: Tx.small.copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(width: 10),
                    SegTabs(items: const ['English', 'हिन्दी'], index: lang == 'en' ? 0 : 1, onChanged: (v) => setState(() => lang = v == 0 ? 'en' : 'hi'), scroll: false),
                  ]),
                ]),
        ),
      ]);

  Widget _rxCard(int i) {
    final m = rx[i];
    Widget dose(String d) => GestureDetector(
          onTap: () => setState(() => m['dosage'] = d),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: m['dosage'] == d ? T.brand : Colors.white,
              borderRadius: BorderRadius.circular(30),
              border: Border.all(color: m['dosage'] == d ? T.brand : T.line),
            ),
            child: Text(d, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: m['dosage'] == d ? Colors.white : T.ink2)),
          ),
        );
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: T.brandSofter, borderRadius: BorderRadius.circular(T.r), border: Border.all(color: T.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const IconChip(Icons.medication_outlined, color: T.violet, size: 38),
          const SizedBox(width: 11),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${m['name']} ${m['strength'] ?? ''}', style: Tx.h3),
            Text('${m['generic'] ?? ''}', style: Tx.tiny),
          ])),
          IconButton(onPressed: () { setState(() => rx.removeAt(i)); _checkCdss(); }, icon: const Icon(Icons.close_rounded, size: 18, color: T.faint)),
        ]),
        const SizedBox(height: 10),
        Wrap(spacing: 6, runSpacing: 6, children: [for (final d in const ['1-0-0', '0-0-1', '1-0-1', '1-1-1', '0-1-0', 'SOS']) dose(d)]),
        const SizedBox(height: 10),
        Row(children: [
          Container(
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(30), border: Border.all(color: T.line)),
            child: Row(children: [
              IconButton(visualDensity: VisualDensity.compact, onPressed: () => setState(() => m['days'] = ((m['days'] as int) - 1).clamp(1, 90)), icon: const Icon(Icons.remove_rounded, size: 16)),
              Text('${m['days']} ${I18n.t('days')}', style: Tx.h3.copyWith(fontSize: 12.5)),
              IconButton(visualDensity: VisualDensity.compact, onPressed: () => setState(() => m['days'] = (m['days'] as int) + 1), icon: const Icon(Icons.add_rounded, size: 16)),
            ]),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: DropdownButtonFormField<String>(
              initialValue: m['timing'],
              decoration: const InputDecoration(isDense: true, contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10)),
              items: [
                DropdownMenuItem(value: 'after food', child: Text(I18n.t('After food'))),
                DropdownMenuItem(value: 'before food', child: Text(I18n.t('Before food'))),
                DropdownMenuItem(value: 'bedtime', child: Text(I18n.t('At bedtime'))),
              ],
              onChanged: (v) => setState(() => m['timing'] = v),
            ),
          ),
        ]),
      ]),
    );
  }

  // ---- Diagnosis + ICD-10 + certificates ----
  Widget _dxTab() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Surface(
          title: I18n.t('Diagnosis'),
          sub: I18n.t('Required before the visit can be completed'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(controller: dx, onChanged: (_) => setState(() {}), decoration: InputDecoration(labelText: '${I18n.t('Diagnosis')} *', border: OutlineInputBorder(borderRadius: BorderRadius.circular(T.rSm)))),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () async {
                final r = await sheet<Map>(context, (c) => const IcdPicker(), full: true);
                if (r != null) setState(() { icd = r['code']; if (dx.text.isEmpty) dx.text = r['name']; });
              },
              icon: const Icon(Icons.manage_search_rounded, size: 18),
              label: Text(icd == null ? I18n.t('Search ICD-10 code') : 'ICD-10: $icd'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: advice,
              maxLines: 3,
              decoration: InputDecoration(
                labelText: I18n.t('Advice, diet and precautions'),
                alignLabelWithHint: true,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(T.rSm)),
                suffixIcon: IconButton(
                  tooltip: I18n.t('Speak in Hindi'),
                  onPressed: _dictate,
                  icon: Icon(_listening ? Icons.mic_rounded : Icons.mic_none_rounded, color: _listening ? T.heart : T.muted),
                ),
              ),
            ),
            const SizedBox(height: 12),
            InkWell(
              onTap: () async {
                final d = await showDatePicker(context: context, initialDate: DateTime.now().add(const Duration(days: 7)), firstDate: DateTime.now(), lastDate: DateTime.now().add(const Duration(days: 365)));
                if (d != null) setState(() => followUp = d.toIso8601String().substring(0, 10));
              },
              borderRadius: BorderRadius.circular(T.r),
              child: Container(
                padding: const EdgeInsets.all(13),
                decoration: BoxDecoration(color: T.brandSofter, borderRadius: BorderRadius.circular(T.r), border: Border.all(color: T.line)),
                child: Row(children: [
                  const IconChip(Icons.event_repeat_rounded, color: T.brand, size: 34),
                  const SizedBox(width: 11),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(I18n.t('Follow-up'), style: Tx.label),
                    Text(followUp ?? I18n.t('Set the follow-up date'), style: Tx.h3),
                  ])),
                  const Icon(Icons.chevron_right_rounded, color: T.faint),
                ]),
              ),
            ),
          ]),
        ),
        const SizedBox(height: 12),
        Surface(
          title: I18n.t('Certificates and letters'),
          child: Wrap(spacing: 8, runSpacing: 8, children: [
            for (final t in const {'fitness': 'Fitness certificate', 'sick': 'Sick leave', 'referral': 'Referral letter'}.entries)
              OutlinedButton.icon(onPressed: () => _cert(t.key), icon: const Icon(Icons.description_outlined, size: 16), label: Text(I18n.t(t.value))),
          ]),
        ),
      ]);

  Future<void> _cert(String type) async {
    final days = TextEditingController(text: '3'), note = TextEditingController();
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: Text(I18n.t('Certificate')),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        if (type == 'sick') TextField(controller: days, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: I18n.t('Rest days'))),
        const SizedBox(height: 8),
        TextField(controller: note, decoration: InputDecoration(labelText: type == 'referral' ? I18n.t('Who and why to refer') : I18n.t('Note (optional)'))),
      ]),
      actions: [FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(I18n.t('Generate')))],
    ));
    if (ok != true) return;
    try {
      final r = await Api.post('/api/certificates', {'patient_id': widget.appt['patient_id'], 'visit_id': widget.visitId, 'type': type, 'days': int.tryParse(days.text), 'note': note.text});
      if (!mounted) return;
      showDialog(context: context, builder: (ctx) => AlertDialog(title: Text('${r['title']}'), content: Text('${r['text']}\n\n${r['doctor']}\nReg. ${r['reg_no']}\n${r['date']}'), actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))]));
    } on ApiError catch (e) { if (mounted) toast(context, e.message, error: true); }
  }

  // ---- Lab orders + docs ----
  Widget _labTab() {
    final docs = List.from((timeline?['documents'] as List?) ?? []);
    final labs = List.from((timeline?['labs'] as List?) ?? []);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      PrescriptionsPanel(patientId: widget.appt['patient_id'] as int, visitId: widget.visitId),
      const SizedBox(height: 14),
      Surface(
        title: I18n.t('Order lab tests'),
        sub: I18n.t('Selected tests go straight to the lab desk on completion'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final t in tests)
              GestureDetector(
                onTap: () => setState(() => labIds.contains(t['id']) ? labIds.remove(t['id']) : labIds.add(t['id'])),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  decoration: BoxDecoration(
                    color: labIds.contains(t['id']) ? T.brand : Colors.white,
                    borderRadius: BorderRadius.circular(30),
                    border: Border.all(color: labIds.contains(t['id']) ? T.brand : T.line),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(labIds.contains(t['id']) ? Icons.check_circle_rounded : Icons.add_circle_outline_rounded, size: 15, color: labIds.contains(t['id']) ? Colors.white : T.faint),
                    const SizedBox(width: 6),
                    Text('${t['name']}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: labIds.contains(t['id']) ? Colors.white : T.ink2)),
                    const SizedBox(width: 6),
                    Text(inr(t['price']), style: TextStyle(fontSize: 11, color: labIds.contains(t['id']) ? Colors.white70 : T.faint)),
                  ]),
                ),
              ),
          ]),
          if (labIds.isNotEmpty) ...[
            const SizedBox(height: 12),
            Banner2(text: '${labIds.length} ${I18n.t('tests selected')} • ${inr(labIds.fold<double>(0, (a, id) => a + ((tests.firstWhere((t) => t['id'] == id, orElse: () => {'price': 0})['price'] as num?)?.toDouble() ?? 0)))}', icon: Icons.science_outlined, color: T.cyan),
          ],
        ]),
      ),
      const SizedBox(height: 12),
      Surface(
        title: I18n.t('Earlier reports'),
        child: labs.isEmpty
            ? Blank(title: I18n.t('No reports yet'), icon: Icons.biotech_outlined)
            : Column(children: [
                for (final l in labs.take(6))
                  RowTile(
                    leading: IconChip(Icons.science_outlined, color: l['status'] == 'reported' ? T.green : T.amber, size: 34),
                    title: '${l['test_name']}',
                    sub: '${(l['created_at'] ?? '').toString().substring(0, 10)} • ${l['barcode'] ?? ''}',
                    trailing: Tag('${l['status']}', color: l['status'] == 'reported' ? T.green : T.amber, dot: true),
                  ),
              ]),
      ),
      const SizedBox(height: 12),
      Surface(
        title: I18n.t('Documents for this patient'),
        child: docs.isEmpty
            ? Blank(title: I18n.t('No documents'), icon: Icons.folder_open_rounded)
            : Column(children: [
                for (final d in docs.take(8))
                  RowTile(
                    leading: IconChip(d['kind'] == 'ecg' ? Icons.monitor_heart_outlined : d['kind'] == 'dicom' ? Icons.image_search_rounded : Icons.description_outlined, color: T.cyan, size: 34),
                    title: '${d['title'] ?? d['kind'] ?? I18n.t('Document')}',
                    sub: '${d['kind'] ?? ''} • ${(d['created_at'] ?? '').toString().substring(0, 10)}',
                  ),
              ]),
      ),
    ]);
  }

  Widget _historyTab() => Surface(
        title: I18n.t('Visit history'),
        sub: I18n.t('The full case record for this patient'),
        padding: const EdgeInsets.all(10),
        child: TimelineBody(d: timeline ?? {}),
      );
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
  Color _c(String? s) => s == 'Caries' ? const Color(0xFFB3261E) : s == 'Filled' ? const Color(0xFF0C4EA2) : s == 'Missing' ? kMuted : s == 'RCT' ? kAccent : Colors.white;
  Widget _row(List<int> teeth) => Row(children: [for (final t in teeth) Expanded(child: GestureDetector(
        onTap: () => setState(() { final cur = sel[t] ?? ''; final n = cond[(cond.indexOf(cur) + 1) % cond.length]; if (n.isEmpty) { sel.remove(t); } else { sel[t] = n; } }),
        child: Container(margin: const EdgeInsets.all(1.5), height: 34, alignment: Alignment.center, decoration: BoxDecoration(color: _c(sel[t]), borderRadius: BorderRadius.circular(7), border: Border.all(color: kBrand)), child: Text('$t', style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: sel[t] == null ? kInk : Colors.white)))))]);
  @override
  Widget build(BuildContext context) => Card(child: Padding(padding: const EdgeInsets.all(10), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(I18n.t('Odontogram (tap a tooth to change its condition)'), style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13)), const SizedBox(height: 8), _row(upper), const SizedBox(height: 6), _row(lower), const SizedBox(height: 8),
        Wrap(spacing: 10, children: [for (final c in cond.skip(1)) Row(mainAxisSize: MainAxisSize.min, children: [Container(width: 12, height: 12, color: _c(c)), const SizedBox(width: 4), Text(c, style: const TextStyle(fontSize: 11))])]),
      ])));
}
