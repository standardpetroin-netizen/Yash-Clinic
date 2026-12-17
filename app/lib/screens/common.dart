import 'dart:async';
import 'dart:math' as math;
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import '../i18n.dart';
import '../core.dart';
import '../design.dart';
import 'patient360.dart';

// ======== Patient search (used by doctor/reception/nurse) ========
class PatientSearchScreen extends StatefulWidget {
  final void Function(Map p)? onPick;
  const PatientSearchScreen({super.key, this.onPick});
  @override
  State<PatientSearchScreen> createState() => _PatientSearchScreenState();
}

class _PatientSearchScreenState extends State<PatientSearchScreen> {
  final q = TextEditingController(); List results = []; bool busy = false; Timer? _t;
  void _search(String v) {
    _t?.cancel();
    if (v.trim().length < 3) { setState(() => results = []); return; }
    _t = Timer(const Duration(milliseconds: 300), () async {
      setState(() => busy = true);
      try { final r = await Api.get('/api/patients/lookup', {'q': v.trim()}); if (mounted) setState(() => results = r); } catch (_) {}
      if (mounted) setState(() => busy = false);
    });
  }
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(14),
        child: Column(children: [
          TextField(controller: q, onChanged: _search, autofocus: widget.onPick != null, decoration: InputDecoration(hintText: I18n.t('Search by mobile / UHID / name'), prefixIcon: const Icon(Icons.search), suffixIcon: busy ? const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))) : null)),
          const SizedBox(height: 8),
          Expanded(child: results.isEmpty ? Empty(q.text.length < 3 ? I18n.t('Type at least 3 letters') : I18n.t('No patient found'), icon: Icons.person_search) : ListView.builder(
            itemCount: results.length,
            itemBuilder: (_, i) {
              final p = results[i];
              return Card(child: ListTile(
                leading: CircleAvatar(backgroundColor: kBrand.withValues(alpha: .12), child: Text(p['name'].toString()[0], style: const TextStyle(color: kBrand, fontWeight: FontWeight.w800))),
                title: Text(p['name'], style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text('${p['uhid']} • ${p['age'] ?? '-'}y ${p['gender'] ?? ''} • ${p['phone']}'),
                trailing: (p['allergies_list'] as List?)?.isNotEmpty == true ? const Icon(Icons.warning_amber_rounded, color: Color(0xFFB3261E)) : const Icon(Icons.chevron_right),
                onTap: () { if (widget.onPick != null) { widget.onPick!(p); } else { Navigator.push(context, MaterialPageRoute(builder: (_) => PatientTimeline(patientId: p['id']))); } },
              ));
            },
          )),
        ]),
      );
}

// ======== 360° patient timeline ========
class PatientTimeline extends StatelessWidget {
  final int patientId;
  const PatientTimeline({super.key, required this.patientId});
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Patient 360°'), actions: [
          IconButton(tooltip: 'Refresh', onPressed: () => Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => PatientTimeline(patientId: patientId))), icon: const Icon(Icons.refresh)),
        ]),
        body: Patient360(patientId: patientId),
      );
}

class TimelineBody extends StatelessWidget {
  final Map d; const TimelineBody({super.key, required this.d});
  @override
  Widget build(BuildContext context) {
    final p = d['patient'] as Map; final vitals = (d['vitals'] as List); final visits = d['visits'] as List; final labs = d['labs'] as List; final ecgs = d['ecgs'] as List; final meds = d['active_medications'] as List;
    final allergies = (p['allergies_list'] as List?) ?? [];
    return ListView(padding: const EdgeInsets.all(14), children: [
      Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          CircleAvatar(radius: 26, backgroundColor: kBrand, child: Text(p['name'][0], style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800))),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(p['name'], style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            Text('${p['uhid']} • ${p['age'] ?? '-'}y • ${p['gender'] ?? ''} • ${p['blood_group'] ?? ''}', style: const TextStyle(color: kMuted)),
          ])),
          if (p['abha_verified'] == 1) const Pill('ABHA', color: Color(0xFF1E8E3E)),
        ]),
        if (allergies.isNotEmpty) ...[const SizedBox(height: 10), Container(padding: const EdgeInsets.all(10), decoration: BoxDecoration(color: const Color(0xFFFDECEA), borderRadius: BorderRadius.circular(10)), child: Row(children: [const Icon(Icons.warning_amber_rounded, color: Color(0xFFB3261E), size: 20), const SizedBox(width: 8), Expanded(child: Text('Allergy: ${allergies.join(', ')}', style: const TextStyle(color: Color(0xFFB3261E), fontWeight: FontWeight.w700)))]))],
        if ((p['chronic'] ?? '').toString().isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Chronic: ${p['chronic']}', style: const TextStyle(fontWeight: FontWeight.w600))),
      ]))),
      if (meds.isNotEmpty) Section('Active medications', [Card(child: Column(children: [for (final m in meds) ListTile(dense: true, leading: const Icon(Icons.medication, color: kBrand), title: Text('${m['name']} ${m['strength'] ?? ''}'), subtitle: Text('${m['dosage']} • ${m['days']} din • ${m['timing']}'))]))]),
      if (vitals.length >= 2) Section('Vitals trend', [VitalsChart(vitals: vitals)]) else if (vitals.isNotEmpty) Section('Latest vitals', [VitalsRow(v: vitals.last)]),
      if (ecgs.isNotEmpty) Section('ECG', [for (final e in ecgs.take(2)) EcgCard(doc: e)]),
      Section('Visits', [
        if (visits.isEmpty) Card(child: Padding(padding: EdgeInsets.all(16), child: Text(I18n.t('No records yet'), style: TextStyle(color: kMuted)))),
        for (final v in visits) Card(child: ExpansionTile(
          shape: const Border(), collapsedShape: const Border(),
          title: Text(v['diagnosis'] ?? 'Visit #${v['id']}', style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text('${v['created_at'].toString().substring(0, 10)} • ${v['doctor_name']}${v['icd10'] != null ? ' • ${v['icd10']}' : ''}'),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14), expandedCrossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if ((v['notes'] ?? '').toString().isNotEmpty) Text('Notes: ${v['notes']}'),
            if ((v['advice'] ?? '').toString().isNotEmpty) Text('Advice: ${v['advice']}'),
            if (v['follow_up_date'] != null) Text('Follow-up: ${v['follow_up_date']}'),
            if (v['prescription'] != null) ...[const SizedBox(height: 8), const Text('Rx', style: TextStyle(fontWeight: FontWeight.w800, color: kBrand)), for (final i in (v['prescription']['items'] as List)) Text('• ${i['name']} ${i['strength'] ?? ''}  ${i['dosage']} x ${i['days']}d (${i['timing']})')],
          ],
        )),
      ]),
      if (labs.isNotEmpty) Section('Lab results', [for (final o in labs) LabCard(o: o)]),
    ]);
  }
}

class VitalsRow extends StatelessWidget {
  final Map v; const VitalsRow({super.key, required this.v});
  @override
  Widget build(BuildContext context) {
    Widget t(String l, dynamic val, String u) => Expanded(child: Column(children: [Text(val == null ? '-' : '$val', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: kInk)), Text('$l $u', style: const TextStyle(fontSize: 10.5, color: kMuted))]));
    return Card(child: Padding(padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 6), child: Row(children: [
      t('BP', v['bp_sys'] != null ? '${v['bp_sys']}/${v['bp_dia']}' : null, ''), t('Pulse', v['pulse'], 'bpm'), t('SpO2', v['spo2'], '%'), t('Temp', v['temp'], '°F'), t('BMI', v['bmi'], ''),
    ])));
  }
}

class VitalsChart extends StatefulWidget {
  final List vitals; const VitalsChart({super.key, required this.vitals});
  @override
  State<VitalsChart> createState() => _VitalsChartState();
}

class _VitalsChartState extends State<VitalsChart> {
  String metric = 'bp_sys';
  @override
  Widget build(BuildContext context) {
    final data = widget.vitals.where((v) => v[metric] != null).toList();
    List<FlSpot> spots(String k) => [for (var i = 0; i < data.length; i++) if (data[i][k] != null) FlSpot(i.toDouble(), (data[i][k] as num).toDouble())];
    return Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(children: [
      Wrap(spacing: 6, children: [for (final m in const {'bp_sys': 'BP', 'pulse': 'Pulse', 'spo2': 'SpO2', 'weight': 'Weight', 'temp': 'Temp'}.entries) ChoiceChip(label: Text(m.value), selected: metric == m.key, onSelected: (_) => setState(() => metric = m.key))]),
      const SizedBox(height: 14),
      SizedBox(height: 160, child: data.length < 2 ? Empty(I18n.t('Two or more readings are needed for a trend')) : LineChart(LineChartData(
        gridData: FlGridData(show: true, drawVerticalLine: false, getDrawingHorizontalLine: (_) => FlLine(color: const Color(0xFFE2E9F7), strokeWidth: 1)),
        borderData: FlBorderData(show: false), titlesData: const FlTitlesData(topTitles: AxisTitles(), rightTitles: AxisTitles(), bottomTitles: AxisTitles()),
        lineBarsData: [
          LineChartBarData(spots: spots(metric), isCurved: true, color: kBrand, barWidth: 3, dotData: const FlDotData(show: true), belowBarData: BarAreaData(show: true, color: kBrand.withValues(alpha: .1))),
          if (metric == 'bp_sys') LineChartBarData(spots: spots('bp_dia'), isCurved: true, color: kAccent, barWidth: 3, dotData: const FlDotData(show: true)),
        ],
      ))),
    ])));
  }
}

class EcgCard extends StatelessWidget {
  final Map doc; const EcgCard({super.key, required this.doc});
  @override
  Widget build(BuildContext context) {
    final c = doc['content'] as Map? ?? {}; final meta = (c['meta'] ?? {}) as Map; final samples = ((c['samples'] ?? []) as List).map((e) => (e as num).toDouble()).toList();
    return Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [const Icon(Icons.monitor_heart, color: Color(0xFFB3261E)), const SizedBox(width: 8), Expanded(child: Text(doc['title'] ?? 'ECG', style: const TextStyle(fontWeight: FontWeight.w800))), Text(doc['created_at'].toString().substring(0, 10), style: const TextStyle(color: kMuted, fontSize: 12))]),
      const SizedBox(height: 8),
      if (samples.isNotEmpty) Container(height: 110, decoration: BoxDecoration(color: const Color(0xFFFFF5F5), borderRadius: BorderRadius.circular(10)), child: CustomPaint(painter: _EcgPainter(samples), size: Size.infinite)),
      const SizedBox(height: 8),
      Wrap(spacing: 14, children: [
        if (meta['heartRate'] != null) Text('HR ${meta['heartRate']} bpm', style: const TextStyle(fontWeight: FontWeight.w700)),
        if (meta['pr'] != null) Text('PR ${meta['pr']} ms'), if (meta['qrs'] != null) Text('QRS ${meta['qrs']} ms'), if (meta['qt'] != null) Text('QT ${meta['qt']} ms'),
      ]),
      if (meta['interpretation'] != null) Text(meta['interpretation'].toString(), style: const TextStyle(color: kMuted)),
    ])));
  }
}

class _EcgPainter extends CustomPainter {
  final List<double> s; _EcgPainter(this.s);
  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()..color = const Color(0xFFF3C9C9)..strokeWidth = 0.6;
    for (double x = 0; x < size.width; x += 12) { canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid); }
    for (double y = 0; y < size.height; y += 12) { canvas.drawLine(Offset(0, y), Offset(size.width, y), grid); }
    final mx = s.reduce(math.max), mn = s.reduce(math.min); final range = (mx - mn) == 0 ? 1 : (mx - mn);
    final path = Path();
    for (var i = 0; i < s.length; i++) {
      final x = i / (s.length - 1) * size.width; final y = size.height - ((s[i] - mn) / range) * (size.height - 16) - 8;
      i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
    }
    canvas.drawPath(path, Paint()..color = const Color(0xFF111111)..style = PaintingStyle.stroke..strokeWidth = 1.6);
  }
  @override
  bool shouldRepaint(covariant CustomPainter old) => false;
}

class LabCard extends StatelessWidget {
  final Map o; const LabCard({super.key, required this.o});
  @override
  Widget build(BuildContext context) {
    final res = (o['results'] as List?) ?? [];
    return Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [Expanded(child: Text(o['test_name'], style: const TextStyle(fontWeight: FontWeight.w800))), Pill(o['status'])]),
      if (res.isEmpty) Padding(padding: EdgeInsets.only(top: 6), child: Text(I18n.t('Waiting for the result'), style: TextStyle(color: kMuted))),
      for (final r in res) Padding(padding: const EdgeInsets.only(top: 6), child: Row(children: [
        Expanded(child: Text(r['name'])),
        Text('${r['value']} ${r['unit'] ?? ''}', style: TextStyle(fontWeight: FontWeight.w800, color: r['flag'] == 'H' || r['flag'] == 'L' ? const Color(0xFFB3261E) : kInk)),
        const SizedBox(width: 8),
        if (r['flag'] == 'H' || r['flag'] == 'L') Pill(r['flag'] == 'H' ? 'HIGH' : 'LOW', color: const Color(0xFFB3261E)) else const Icon(Icons.check_circle, size: 16, color: Color(0xFF1E8E3E)),
      ])),
    ])));
  }
}

// ======== Waiting-room TV board ========
class BoardScreen extends StatefulWidget {
  const BoardScreen({super.key});
  @override
  State<BoardScreen> createState() => _BoardScreenState();
}

class _BoardScreenState extends State<BoardScreen> {
  Map? data; Timer? t;
  @override
  void initState() { super.initState(); _load(); t = Timer.periodic(const Duration(seconds: 5), (_) => _load()); }
  @override
  void dispose() { t?.cancel(); super.dispose(); }
  Future<void> _load() async { try { final r = await Api.get('/api/public/board'); if (mounted) setState(() => data = r); } catch (_) {} }
  @override
  Widget build(BuildContext context) {
    final rooms = (data?['rooms'] as List?) ?? [];
    return Scaffold(
      backgroundColor: const Color(0xFF0A2350),
      appBar: AppBar(backgroundColor: const Color(0xFF0A2350), title: const Text('Yash Clinic • Live Queue')),
      body: data == null ? const Center(child: CircularProgressIndicator()) : LayoutBuilder(builder: (c, box) {
        final cols = box.maxWidth > 900 ? 3 : box.maxWidth > 560 ? 2 : 1;
        return GridView.count(crossAxisCount: cols, padding: const EdgeInsets.all(16), crossAxisSpacing: 14, mainAxisSpacing: 14, childAspectRatio: cols == 1 ? 1.5 : 1.2, children: [
          for (final r in rooms) Container(
            padding: const EdgeInsets.all(18), decoration: BoxDecoration(color: const Color(0xFF123066), borderRadius: BorderRadius.circular(20)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(r['room'], style: const TextStyle(color: Color(0xFF9DC0FF), fontWeight: FontWeight.w800, letterSpacing: 1)),
              Text(r['doctor'], style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
              Text(r['specialty'] ?? '', style: const TextStyle(color: Colors.white54, fontSize: 12)),
              const Spacer(),
              const Text('ABHI DEKH RAHE HAIN', style: TextStyle(color: Colors.white54, fontSize: 11, letterSpacing: 1.2)),
              Text(r['current'] == null ? '--' : '#${r['current']}', style: const TextStyle(color: Color(0xFF43E0A0), fontSize: 54, fontWeight: FontWeight.w900, height: 1)),
              const SizedBox(height: 8),
              Row(children: [
                Text('Next: ${r['next'] == null ? '--' : '#${r['next']}'}', style: const TextStyle(color: kAccent, fontSize: 18, fontWeight: FontWeight.w800)),
                const Spacer(),
                Text('${r['waiting']} wait • ~${r['eta_min']} min', style: const TextStyle(color: Colors.white70)),
              ]),
            ]),
          ),
        ]);
      }),
    );
  }
}

// ======== My Work: attendance (geo-fence), roster, leaves, tasks ========
class MyWorkScreen extends StatefulWidget {
  const MyWorkScreen({super.key});
  @override
  State<MyWorkScreen> createState() => _MyWorkScreenState();
}

class _MyWorkScreenState extends State<MyWorkScreen> {
  final key = GlobalKey<LoaderState<Map>>();
  bool busy = false;
  Future<Map> _load() async {
    final att = await Api.get('/api/attendance', {'date': todayStr()});
    final roster = await Api.get('/api/roster');
    final leaves = await Api.get('/api/leaves');
    final tasks = await Api.get('/api/tasks');
    return {'att': att, 'roster': roster, 'leaves': leaves, 'tasks': tasks};
  }
  Future<void> _punch() async {
    setState(() => busy = true);
    try {
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) { throw ApiError(I18n.t('Location permission is needed for geo-fenced attendance')); }
      final pos = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high));
      final r = await Api.post('/api/attendance/punch', {'lat': pos.latitude, 'lng': pos.longitude});
      if (mounted) toast(context, r['action'] == 'check_in' ? 'Check-in ho gaya ${r['time']}' : 'Check-out ho gaya ${r['time']}');
      key.currentState?.reload();
    } on ApiError catch (e) { if (mounted) toast(context, e.message, error: true); }
    catch (e) { if (mounted) toast(context, I18n.t('Location not found'), error: true); }
    if (mounted) setState(() => busy = false);
  }
  Future<void> _leave() async {
    final from = TextEditingController(text: todayStr()), to = TextEditingController(text: todayStr()), why = TextEditingController();
    final ok = await sheet<bool>(context, (c) => Padding(padding: const EdgeInsets.all(18), child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Text('Leave request', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)), const SizedBox(height: 14),
      Row(children: [Expanded(child: TextField(controller: from, decoration: const InputDecoration(labelText: 'From (YYYY-MM-DD)'))), const SizedBox(width: 10), Expanded(child: TextField(controller: to, decoration: const InputDecoration(labelText: 'To')))]),
      const SizedBox(height: 10), TextField(controller: why, decoration: InputDecoration(labelText: I18n.t('Reason'))), const SizedBox(height: 14),
      FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Submit')),
    ])));
    if (ok == true) { try { await Api.post('/api/leaves', {'from_date': from.text, 'to_date': to.text, 'reason': why.text}); if (mounted) toast(context, I18n.t('Leave request sent')); key.currentState?.reload(); } on ApiError catch (e) { if (mounted) toast(context, e.message, error: true); } }
  }
  @override
  Widget build(BuildContext context) => Loader<Map>(key: key, load: _load, builder: (c, d, r) {
        final me = Api.user!['id']; final att = (d['att'] as List).where((a) => a['user_id'] == me).toList(); final a = att.isEmpty ? null : att.first;
        final myShifts = (d['roster'] as List).where((x) => x['user_id'] == me).toList();
        final tasks = d['tasks'] as List; final leaves = d['leaves'] as List;
        return ListView(padding: const EdgeInsets.all(14), children: [
          Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(children: [
            Row(children: [const Icon(Icons.location_on, color: kBrand), const SizedBox(width: 8), const Expanded(child: Text('Geo-fenced attendance', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)))]),
            const SizedBox(height: 10),
            Text(a == null ? I18n.t('No check-ins yet today') : 'In: ${a['check_in']}${a['check_out'] != null ? '   Out: ${a['check_out']}' : ''}  (${a['source']})', style: const TextStyle(color: kMuted)),
            const SizedBox(height: 12),
            FilledButton.icon(onPressed: busy || (a != null && a['check_out'] != null) ? null : _punch, icon: busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.fingerprint), label: Text(a == null ? I18n.t('Check-in') : a['check_out'] != null ? I18n.t('Work for today is done') : 'Check-out'), style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 52))),
          ]))),
          Section('Meri duty roster', [if (myShifts.isEmpty) Card(child: Padding(padding: EdgeInsets.all(14), child: Text(I18n.t('No shift assigned this week'), style: TextStyle(color: kMuted)))), for (final s in myShifts) Card(child: ListTile(dense: true, leading: Icon(s['shift'] == 'morning' ? Icons.wb_sunny_outlined : Icons.nights_stay_outlined, color: kAccent), title: Text(s['date']), trailing: Pill(s['shift'], color: kBrand)))]),
          Section('Tasks & checklists', [
            if (tasks.isEmpty) Card(child: Padding(padding: EdgeInsets.all(14), child: Text(I18n.t('No tasks'), style: TextStyle(color: kMuted)))),
            for (final t in tasks) Card(child: CheckboxListTile(
              value: t['done'] == 1, title: Text(t['title'], style: TextStyle(decoration: t['done'] == 1 ? TextDecoration.lineThrough : null)), subtitle: Text('${t['category']} • ${t['assignee'] ?? 'Unassigned'}${t['value'] != null ? ' • ${t['value']}' : ''}'),
              onChanged: t['done'] == 1 ? null : (_) async {
                String? val;
                if (t['category'] == 'cold-chain') { final c = TextEditingController(); await showDialog(context: context, builder: (ctx) => AlertDialog(title: const Text('Fridge temperature (°C)'), content: TextField(controller: c, keyboardType: TextInputType.number), actions: [FilledButton(onPressed: () { val = c.text; Navigator.pop(ctx); }, child: const Text('Save'))])); if (val == null) return; }
                await Api.post('/api/tasks/${t['id']}/done', {'value': val}); r();
              })),
          ]),
          Section('Leaves', [for (final l in leaves.take(5)) Card(child: ListTile(dense: true, title: Text('${l['from_date']} → ${l['to_date']}'), subtitle: Text('${l['reason'] ?? ''}${Api.role == 'admin' ? ' • ${l['name']}' : ''}'), trailing: Pill(l['status'])))],
              trailing: TextButton.icon(onPressed: _leave, icon: const Icon(Icons.add), label: const Text('Apply'))),
        ]);
      });
}
