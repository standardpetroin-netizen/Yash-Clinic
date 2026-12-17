import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import '../core.dart';
import '../i18n.dart';
import '../design.dart';
import 'hardware.dart' show AddHardwareSheet;
import 'patient360.dart' show Patient360;
import 'package:url_launcher/url_launcher.dart';

/// The live half of the clinic: what the machines are reading right now, and the
/// one-tap path that freezes a reading into a patient's case study.
///
/// Everything polls `/api/live/feed` (fleet) or `/api/live/patient/:id` (bedside)
/// every three seconds, so a nurse's phone shows the same number the monitor does.

const _catIcon = {
  'vitals': Icons.bloodtype_outlined,
  'ecg': Icons.monitor_heart_outlined,
  'lab': Icons.biotech_outlined,
  'imaging': Icons.image_search_outlined,
  'biometric': Icons.fingerprint,
  'cctv': Icons.videocam_outlined,
  'dental': Icons.medical_services_outlined,
  'desk': Icons.print_outlined,
  'display': Icons.tv_outlined,
};

String _ago(int? m) {
  if (m == null) return 'no reading yet';
  if (m < 1) return 'just now';
  if (m < 60) return '${m}m ago';
  final h = (m / 60).floor();
  if (h < 24) return '${h}h ago';
  return '${(h / 24).floor()}d ago';
}

// ---------------------------------------------------------------- fleet console
class DeviceFleetScreen extends StatefulWidget {
  const DeviceFleetScreen({super.key});
  @override
  State<DeviceFleetScreen> createState() => _DeviceFleetScreenState();
}

class _DeviceFleetScreenState extends State<DeviceFleetScreen> {
  final key = GlobalKey<LoaderState<Map>>();
  Timer? t;
  String filter = 'all';
  @override
  void initState() {
    super.initState();
    t = Timer.periodic(const Duration(seconds: 3), (_) => key.currentState?.reload());
  }

  @override
  void dispose() {
    t?.cancel();
    super.dispose();
  }

  Future<Map> _load() async => Map.from(await Api.get('/api/live/feed'));

  @override
  Widget build(BuildContext context) => Loader<Map>(
        key: key,
        load: _load,
        builder: (c, m, reload) {
          final counts = Map.from(m['counts'] ?? {});
          final all = List<Map>.from((m['devices'] as List? ?? []).map((e) => Map.from(e)));
          bool match(Map d) {
            switch (filter) {
              case 'live':
                return d['live'] == true;
              case 'idle':
                return d['live'] != true;
              case 'all':
                return true;
              default:
                return d['category'] == filter;
            }
          }

          final list = all.where(match).toList();
          final cats = <String>{for (final d in all) '${d['category']}'}.toList();
          return PageScroll(maxWidth: 1180, children: [
            PageHead(
              crumb: I18n.t('Hardware'),
              title: I18n.t('Live devices'),
              sub: '${counts['live'] ?? 0} ${I18n.t('streaming now')} • ${counts['events_today'] ?? 0} ${I18n.t('readings today')} • ${I18n.t('refreshes every 3 seconds')}',
              actions: [
                OutlinedButton.icon(
                    onPressed: () => launchUrl(Uri.parse('${Api.base}/downloads/Yash-Clinic-Hardware-Guide.pdf'), mode: LaunchMode.externalApplication),
                    icon: const Icon(Icons.menu_book_rounded, size: 18),
                    label: Text(I18n.t('Guide'))),
                OutlinedButton.icon(onPressed: reload, icon: const Icon(Icons.refresh_rounded, size: 18), label: Text(I18n.t('Refresh'))),
                FilledButton.icon(
                    onPressed: () => sheet(c, (x) => const AddHardwareSheet(), full: true).then((_) => reload()),
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: Text(I18n.t('Add hardware'))),
              ],
            ),
            StatRow([StatTile(label: I18n.t('Machines'), value: '${counts['devices'] ?? 0}', icon: Icons.sensors, color: T.brand, sub: '${counts['idle'] ?? 0} ${I18n.t('idle')}'), StatTile(label: I18n.t('Streaming now'), value: '${counts['live'] ?? 0}', icon: Icons.sensors, color: T.green, sub: I18n.t('reading in the last 5 min')), StatTile(label: I18n.t('On a patient'), value: '${counts['reading_now'] ?? 0}', icon: Icons.person_search_outlined, color: T.violet, sub: I18n.t('tagged to a case')), StatTile(label: I18n.t('Readings today'), value: '${counts['events_today'] ?? 0}', icon: Icons.show_chart_rounded, color: T.cyan, sub: I18n.t('all machines'))]),
            const SizedBox(height: 14),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                for (final f in [
                  ['all', I18n.t('All')],
                  ['live', I18n.t('Live')],
                  ['idle', I18n.t('Idle')],
                  ...cats.map((x) => [x, _title(x)]),
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(f[1]),
                      selected: filter == f[0],
                      onSelected: (_) => setState(() => filter = f[0]),
                    ),
                  ),
              ]),
            ),
            const SizedBox(height: 14),
            LayoutBuilder(builder: (c, box) {
              final cols = box.maxWidth > 980 ? 3 : box.maxWidth > 620 ? 2 : 1;
              final w = (box.maxWidth - (cols - 1) * 12) / cols;
              return Wrap(spacing: 12, runSpacing: 12, children: [
                for (final d in list) SizedBox(width: w, child: _DeviceCard(d: d, onOpen: () => Navigator.push(c, MaterialPageRoute(builder: (_) => DeviceConsoleScreen(device: Map.from(d)))), onTest: () => _test(d, reload))),
              ]);
            }),
            const SizedBox(height: 8),
            Surface(
              child: Row(children: [
                const IconChip(Icons.lock_outline_rounded, color: T.brand, size: 36),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    I18n.t('Machines reach the clinic through the Edge Agent (USB / BLE / HL7 / ASTM / DICOM / ADMS) over outbound HTTPS only, so no inbound port is ever opened. A reading lands here, on the doctor and nurse phones, and can be frozen into the case study.'),
                    style: const TextStyle(fontSize: 11.5, color: T.muted, height: 1.45),
                  ),
                ),
              ]),
            ),
          ]);
        },
      );

  static String _title(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  Future<void> _test(Map d, VoidCallback reload) async {
    try {
      final r = await Api.post('/api/devices/${d['id']}/test-reading', {});
      if (mounted) toast(context, '${d['name']}: ${r['summary'] ?? 'reading received'}');
      reload();
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    }
  }
}

class _DeviceCard extends StatelessWidget {
  final Map d;
  final VoidCallback onOpen;
  final VoidCallback onTest;
  const _DeviceCard({required this.d, required this.onOpen, required this.onTest});
  @override
  Widget build(BuildContext context) {
    final latest = d['latest'] as Map?;
    final live = d['live'] == true;
    final color = live ? T.green : (latest == null ? T.faint : T.amber);
    final trend = List<num>.from((d['trend'] as List? ?? []).map((e) => num.tryParse('$e') ?? 0));
    return InkWell(
      onTap: onOpen,
      borderRadius: BorderRadius.circular(T.rLg),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: T.card(color: T.surface, shadow: T.soft).copyWith(border: Border.all(color: T.line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(color: color.withValues(alpha: .12), borderRadius: BorderRadius.circular(12)),
              child: Icon(_catIcon[d['category']] ?? Icons.devices_other, size: 20, color: color),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${d['name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: T.ink)),
                Text('${d['model'] ?? d['kind'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10.5, color: T.muted)),
              ]),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(color: color.withValues(alpha: .12), borderRadius: BorderRadius.circular(20)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Container(width: 6, height: 6, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
                const SizedBox(width: 5),
                Text(live ? 'LIVE' : 'IDLE', style: TextStyle(fontSize: 9, fontWeight: FontWeight.w900, color: color, letterSpacing: .4)),
              ]),
            ),
          ]),
          const SizedBox(height: 12),
          Text(
            latest?['summary']?.toString() ?? I18n.t('No reading yet'),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: latest == null ? T.faint : T.ink, height: 1.3),
          ),
          const SizedBox(height: 4),
          Row(children: [
            Icon(Icons.schedule_rounded, size: 12, color: T.faint),
            const SizedBox(width: 4),
            Text(_ago(d['age_minutes'] as int?), style: const TextStyle(fontSize: 10.5, color: T.muted)),
            const Spacer(),
            Text('${d['readings_today'] ?? 0} today', style: const TextStyle(fontSize: 10.5, color: T.muted)),
          ]),
          if (trend.length > 2) ...[
            const SizedBox(height: 8),
            SizedBox(height: 34, child: BarsMini(values: trend.map((e) => e.toDouble()).toList(), labels: const [], height: 34, color: color)),
          ],
          const SizedBox(height: 8),
          if (latest?['patient'] != null)
            Row(children: [
              const Icon(Icons.person_outline, size: 13, color: T.brand),
              const SizedBox(width: 4),
              Expanded(child: Text('${latest!['patient']['name']} • ${latest['patient']['uhid'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: T.brand, fontWeight: FontWeight.w700))),
            ])
          else
            Text('${d['location'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: T.muted)),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: onTest,
                icon: const Icon(Icons.bolt_rounded, size: 15),
                label: Text(I18n.t('Test'), style: const TextStyle(fontSize: 11.5)),
                style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 8), minimumSize: const Size(0, 34)),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton(
                onPressed: onOpen,
                style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 8), minimumSize: const Size(0, 34)),
                child: Text(I18n.t('Open'), style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
              ),
            ),
          ]),
        ]),
      ),
    );
  }
}

/// Last readings of one machine, live.
class DeviceReadings extends StatefulWidget {
  final int deviceId;
  const DeviceReadings({super.key, required this.deviceId});
  @override
  State<DeviceReadings> createState() => _DeviceReadingsState();
}

class _DeviceReadingsState extends State<DeviceReadings> {
  final key = GlobalKey<LoaderState<List>>();
  Timer? t;
  @override
  void initState() {
    super.initState();
    t = Timer.periodic(const Duration(seconds: 4), (_) => key.currentState?.reload());
  }

  @override
  void dispose() {
    t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Loader<List>(
        key: key,
        load: () async => List.from(await Api.get('/api/devices/${widget.deviceId}/events')),
        builder: (c, l, r) => Surface(
          title: I18n.t('Readings'),
          sub: '${l.length} ${I18n.t('recent')}',
          child: l.isEmpty
              ? Blank(title: I18n.t('No reading yet'), body: I18n.t('Send a test reading to prove the connection, or start the machine.'), icon: Icons.sensors_off)
              : Column(children: [
                  for (final e in l.take(12))
                    RowTile(
                      leading: const IconChip(Icons.show_chart_rounded, color: T.brand, size: 34),
                      title: (e['payload'] is Map) ? (e['payload'] as Map).entries.where((x) => x.value != null).take(4).map((x) => '${x.key} ${x.value}').join(' · ') : '${e['payload']}',
                      sub: '${e['kind']} • ${_ago(_minutes(e['created_at']))}${e['patient_id'] != null ? ' • patient #${e['patient_id']}' : ''}',
                    ),
                ]),
        ),
      );

  static int? _minutes(dynamic ts) {
    final t = DateTime.tryParse('${ts}'.replaceFirst(' ', 'T') + (('$ts').contains('Z') ? '' : 'Z'));
    if (t == null) return null;
    return DateTime.now().difference(t).inMinutes;
  }
}

// ---------------------------------------------------------------- bedside panel
/// Live readings for one patient with a one-tap capture into the case study.
class LiveVitalsPanel extends StatefulWidget {
  final int patientId;
  final int? visitId;
  const LiveVitalsPanel({super.key, required this.patientId, this.visitId});
  @override
  State<LiveVitalsPanel> createState() => _LiveVitalsPanelState();
}

class _LiveVitalsPanelState extends State<LiveVitalsPanel> {
  final key = GlobalKey<LoaderState<Map>>();
  final shot = GlobalKey();
  Timer? t;
  bool saving = false;
  @override
  void initState() {
    super.initState();
    t = Timer.periodic(const Duration(seconds: 3), (_) => key.currentState?.reload());
  }

  @override
  void dispose() {
    t?.cancel();
    super.dispose();
  }

  Future<void> _capture(Map reading) async {
    setState(() => saving = true);
    try {
      final boundary = shot.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) throw ApiError('Reading panel not ready');
      final image = await boundary.toImage(pixelRatio: 2.4);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final b64 = base64Encode(bytes!.buffer.asUint8List());
      await Api.post('/api/patients/${widget.patientId}/capture', {
        'image': 'data:image/png;base64,$b64',
        'visit_id': widget.visitId,
        'title': 'Live device reading',
        'note': reading['summary'] ?? '',
        'reading': reading['payload'] ?? {},
      });
      if (mounted) toast(context, I18n.t('Reading saved to the case study'));
      key.currentState?.reload();
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Loader<Map>(
        key: key,
        load: () async => Map.from(await Api.get('/api/live/patient/${widget.patientId}')),
        builder: (c, m, reload) {
          final streams = List<Map>.from((m['streams'] as List? ?? []).map((e) => Map.from(e)));
          return Surface(
            title: I18n.t('Live from the machines'),
            sub: I18n.t('Readings refresh every 3 seconds while the patient is with you'),
            action: streams.isEmpty
                ? null
                : FilledButton.icon(
                    onPressed: saving ? null : () => _capture(streams.first),
                    icon: saving ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.camera_alt_outlined, size: 16),
                    label: Text(I18n.t('Save to case study'), style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
                    style: FilledButton.styleFrom(minimumSize: const Size(0, 34), padding: const EdgeInsets.symmetric(horizontal: 12)),
                  ),
            child: RepaintBoundary(
              key: shot,
              child: Container(
                color: Colors.white,
                child: streams.isEmpty
                    ? Blank(title: I18n.t('No machine reading in the last 30 minutes'), body: I18n.t('Start the monitor or send a test reading from Devices.'), icon: Icons.sensors_off)
                    : Column(children: [
                        for (final s in streams)
                          Container(
                            margin: const EdgeInsets.only(bottom: 10),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: (s['age_minutes'] as int? ?? 99) <= 5 ? T.greenSoft : T.brandSofter,
                              borderRadius: BorderRadius.circular(T.rSm),
                            ),
                            child: Row(children: [
                              IconChip(_catIcon[s['category']] ?? Icons.sensors, color: (s['age_minutes'] as int? ?? 99) <= 5 ? T.green : T.brand, size: 38),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Text('${s['device'] ?? ''}', style: const TextStyle(fontSize: 10.5, color: T.muted, fontWeight: FontWeight.w700)),
                                  Text('${s['summary'] ?? ''}', style: Tx.h3.copyWith(fontSize: 14.5)),
                                  Text('${_ago(s['age_minutes'] as int?)} • ${s['location'] ?? ''}', style: const TextStyle(fontSize: 10.5, color: T.muted)),
                                ]),
                              ),
                              Tag((s['age_minutes'] as int? ?? 99) <= 5 ? I18n.t('LIVE') : I18n.t('RECENT'), color: (s['age_minutes'] as int? ?? 99) <= 5 ? T.green : T.amber, dot: true),
                            ]),
                          ),
                        Row(children: [
                          const Icon(Icons.info_outline, size: 13, color: T.faint),
                          const SizedBox(width: 6),
                          Expanded(child: Text(I18n.t('Captured images appear in the patient timeline and case study.'), style: const TextStyle(fontSize: 10.5, color: T.muted))),
                        ]),
                      ]),
              ),
            ),
          );
        },
      );
}

// ---------------------------------------------------------------- case study gallery
class PatientCaptures extends StatefulWidget {
  final int patientId;
  const PatientCaptures({super.key, required this.patientId});
  @override
  State<PatientCaptures> createState() => _PatientCapturesState();
}

class _PatientCapturesState extends State<PatientCaptures> {
  @override
  Widget build(BuildContext context) => Loader<List>(
        load: () async => List.from(await Api.get('/api/patients/${widget.patientId}/captures')),
        builder: (c, l, r) {
          if (l.isEmpty) return const SizedBox.shrink();
          return Surface(
            title: I18n.t('Captured readings'),
            sub: '${l.length} ${I18n.t('images in this case study')}',
            child: Wrap(spacing: 10, runSpacing: 10, children: [
              for (final x in l.take(8))
                InkWell(
                  onTap: () => showDialog(
                    context: c,
                    builder: (d) => Dialog(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Image.network('${Api.base}/api/captures/${x['id']}/image', headers: Api.imageHeaders, fit: BoxFit.contain),
                        Padding(padding: const EdgeInsets.all(12), child: Text('${x['title']} • ${'${x['created_at']}'.substring(0, 16)}', style: Tx.tiny)),
                      ]),
                    ),
                  ),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.network('${Api.base}/api/captures/${x['id']}/image', headers: Api.imageHeaders, width: 148, height: 96, fit: BoxFit.cover),
                    ),
                    const SizedBox(height: 4),
                    SizedBox(width: 148, child: Text('${x['title']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10.5, color: T.muted))),
                  ]),
                ),
            ]),
          );
        },
      );
}

// ---------------------------------------------------------------- reception login code
/// The 10-character code the reception issues: first 6 digits of the mobile +
/// last 4 of Aadhaar. Staff can print it again or set it after taking Aadhaar.
class PatientCodeBar extends StatefulWidget {
  final int patientId;
  final Map patient;
  const PatientCodeBar({super.key, required this.patientId, required this.patient});
  @override
  State<PatientCodeBar> createState() => _PatientCodeBarState();
}

class _PatientCodeBarState extends State<PatientCodeBar> {
  final key = GlobalKey<LoaderState<Map>>();
  @override
  Widget build(BuildContext context) {
    if (!['reception', 'admin', 'nurse', 'doctor'].contains(Api.role)) return const SizedBox.shrink();
    return Loader<Map>(
      key: key,
      load: () async => Map.from(await Api.get('/api/patients/${widget.patientId}/login-code')),
      builder: (c, m, reload) {
        final code = m['code']?.toString();
        return Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Surface(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Row(children: [
              const IconChip(Icons.key_rounded, color: T.violet, size: 38),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(I18n.t('Patient login code'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: T.ink)),
                  Text(
                    code == null || code.isEmpty
                        ? I18n.t('Set it after taking Aadhaar: first 6 mobile digits + last 4 Aadhaar')
                        : '$code  •  ${I18n.t('first 6 mobile digits + last 4 Aadhaar')}',
                    style: TextStyle(fontSize: 12.5, color: code == null ? T.muted : T.violet, fontWeight: code == null ? FontWeight.w400 : FontWeight.w800, letterSpacing: code == null ? 0 : 1.2),
                  ),
                ]),
              ),
              TextButton(
                onPressed: () async {
                  final ctl = TextEditingController();
                  final ok = await showDialog<bool>(
                    context: c,
                    builder: (x) => AlertDialog(
                      title: Text(I18n.t('Issue login code')),
                      content: Column(mainAxisSize: MainAxisSize.min, children: [
                        Text(I18n.t('Enter the Aadhaar number (or its last 4 digits) from the card.'), style: Tx.tiny),
                        const SizedBox(height: 10),
                        TextField(controller: ctl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Aadhaar')),
                      ]),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(x, false), child: Text(I18n.t('Cancel'))),
                        FilledButton(onPressed: () => Navigator.pop(x, true), child: Text(I18n.t('Create code'))),
                      ],
                    ),
                  );
                  if (ok != true) return;
                  try {
                    final r = await Api.post('/api/patients/${widget.patientId}/login-code', {'aadhaar': ctl.text.trim()});
                    if (c.mounted) toast(c, '${I18n.t('Code')}: ${r['code']}');
                    reload();
                  } on ApiError catch (e) {
                    if (c.mounted) toast(c, e.message, error: true);
                  }
                },
                child: Text(code == null ? I18n.t('Set code') : I18n.t('Change'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
              ),
            ]),
          ),
        );
      },
    );
  }
}

// ------------------------------------------------------------------ live wall
/// Every machine in the clinic, streaming. This is the transparency panel: doctor,
/// nurse, admin, pharmacy and lab all see the same wall, and a patient sees only the
/// machines pointed at them.
class LiveWall extends StatefulWidget {
  const LiveWall({super.key, this.compact = false, this.maxTiles});
  final bool compact;
  final int? maxTiles;
  @override
  State<LiveWall> createState() => _LiveWallState();
}

class _LiveWallState extends State<LiveWall> {
  Timer? _t;
  Map<String, dynamic> _feed = {};
  String _filter = 'all';

  @override
  void initState() {
    super.initState();
    _load();
    _t = Timer.periodic(const Duration(seconds: 3), (_) => _load());
  }

  @override
  void dispose() { _t?.cancel(); super.dispose(); }

  Future<void> _load() async {
    try {
      final r = Map<String, dynamic>.from(await Api.get('/api/live/feed'));
      if (mounted) setState(() => _feed = r);
    } catch (_) {}
  }

  static const _cats = [
    ['all', 'All machines'],
    ['vitals', 'Vitals'],
    ['ecg', 'ECG'],
    ['lab', 'Lab'],
    ['imaging', 'Imaging'],
    ['biometric', 'Biometric'],
  ];

  @override
  Widget build(BuildContext context) {
    final devices = List<Map>.from((_feed['devices'] as List?) ?? []);
    final counts = Map<String, dynamic>.from((_feed['counts'] as Map?) ?? {});
    final shown = devices.where((d) {
      if (_filter == 'all') return true;
      if (_filter == 'vitals') return ['vitals', 'poc'].contains(d['category']);
      return d['category'] == _filter;
    }).toList();
    final list = widget.maxTiles != null && shown.length > widget.maxTiles! ? shown.take(widget.maxTiles!).toList() : shown;

    return Surface(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // Phone: the title gets its own line and the pills sit under it, so
        // "Live from every machine" is not broken into a ragged stack.
        LayoutBuilder(builder: (c0, head) {
          final title = Row(mainAxisSize: MainAxisSize.min, children: [
            Container(width: 9, height: 9, decoration: BoxDecoration(color: (counts['live'] ?? 0) > 0 ? T.green : T.muted, shape: BoxShape.circle)),
            const SizedBox(width: 8),
            Flexible(child: Text(I18n.t('Live from every machine'), style: Tx.h2, maxLines: 2, overflow: TextOverflow.ellipsis)),
          ]);
          final pills = Row(mainAxisSize: MainAxisSize.min, children: [
            Tag('${counts['live'] ?? 0} ${I18n.t('streaming')}', color: T.green),
            const SizedBox(width: 6),
            Tag('${counts['devices'] ?? devices.length} ${I18n.t('connected')}', color: T.brand),
            if (widget.compact) ...[
              const SizedBox(width: 4),
              IconButton(
                tooltip: I18n.t('Open the full wall'),
                onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DeviceFleetScreen())),
                icon: const Icon(Icons.open_in_full_rounded, size: 17),
                visualDensity: VisualDensity.compact,
              ),
            ],
          ]);
          if (head.maxWidth < 460) {
            return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [title, const SizedBox(height: 8), pills]);
          }
          return Row(children: [Expanded(child: title), pills]);
        }),
        if (!widget.compact) ...[
          const SizedBox(height: 10),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final c in _cats)
              GestureDetector(
                onTap: () => setState(() => _filter = c[0]),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                  decoration: BoxDecoration(
                    color: _filter == c[0] ? T.brand : T.surface,
                    borderRadius: BorderRadius.circular(30),
                    border: Border.all(color: _filter == c[0] ? T.brand : T.line),
                  ),
                  child: Text(I18n.t(c[1]), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: _filter == c[0] ? Colors.white : T.ink2)),
                ),
              ),
          ]),
        ],
        const SizedBox(height: 12),
        if (list.isEmpty)
          Blank(title: I18n.t('No machine has sent a reading yet'), body: I18n.t('Connect a machine or press Test on the Devices screen.'), icon: Icons.sensors_off_rounded)
        else
          LayoutBuilder(builder: (c, box) {
            final cols = box.maxWidth > 980 ? 4 : box.maxWidth > 660 ? 3 : 2;
            final w = (box.maxWidth - (cols - 1) * 10) / cols;
            return Wrap(spacing: 10, runSpacing: 10, children: [
              for (final d in list)
                SizedBox(width: w, child: _tile(d)),
            ]);
          }),
      ]),
    );
  }

  Widget _tile(Map d) {
    final live = d['live'] == true;
    final latest = Map<String, dynamic>.from((d['latest'] as Map?) ?? {});
    final patient = latest['patient'] is Map ? Map.from(latest['patient']) : null;
    final trend = List.from((d['trend'] as List?) ?? []);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: live ? T.surface : T.brandSofter.withValues(alpha: .5),
        borderRadius: BorderRadius.circular(T.rSm),
        border: Border.all(color: live ? T.green.withValues(alpha: .35) : T.line),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          IconChip(_catIcon[d['category']] ?? Icons.devices_other, color: live ? T.brand : T.muted, size: 28),
          const SizedBox(width: 7),
          Expanded(child: Text('${d['name']}', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, height: 1.2), maxLines: 2, overflow: TextOverflow.ellipsis)),
        ]),
        const SizedBox(height: 8),
        if (latest.isNotEmpty) ...[
          Text('${latest['summary'] ?? ''}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, height: 1.3, color: T.ink), maxLines: 3, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 4),
          Row(children: [
            Container(width: 6, height: 6, decoration: BoxDecoration(color: live ? T.green : T.amber, shape: BoxShape.circle)),
            const SizedBox(width: 5),
            Text(live ? I18n.t('live now') : _ago(latest['age_minutes'] as int?), style: Tx.tiny.copyWith(color: live ? T.green : T.muted, fontWeight: FontWeight.w700)),
          ]),
          if (patient != null) ...[
            const SizedBox(height: 6),
            Tag('${patient['name'] ?? ''}', color: T.violet),
          ],
          if (trend.isNotEmpty) ...[
            const SizedBox(height: 6),
            SizedBox(height: 22, child: Spark(data: trend.map((e) => (e as num).toDouble()).toList(), color: T.brand)),
          ],
        ] else
          Text(I18n.t('waiting for first reading'), style: Tx.tiny),
      ]),
    );
  }
}

// ------------------------------------------------------- patient transparency view
class MyLiveReadings extends StatefulWidget {
  const MyLiveReadings({super.key});
  @override
  State<MyLiveReadings> createState() => _MyLiveReadingsState();
}

class _MyLiveReadingsState extends State<MyLiveReadings> {
  Timer? _t;
  List streams = [];
  List captures = [];

  @override
  void initState() { super.initState(); _load(); _t = Timer.periodic(const Duration(seconds: 4), (_) => _load()); }
  @override
  void dispose() { _t?.cancel(); super.dispose(); }

  Future<void> _load() async {
    try {
      final r = Map<String, dynamic>.from(await Api.get('/api/my/live'));
      if (mounted) setState(() { streams = List.from(r['streams'] ?? []); captures = List.from(r['captures'] ?? []); });
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    if (streams.isEmpty && captures.isEmpty) return const SizedBox.shrink();
    return Surface(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const IconChip(Icons.visibility_outlined, color: T.brand, size: 30),
          const SizedBox(width: 10),
          Expanded(child: Text(I18n.t('Your live readings'), style: Tx.h2)),
          if (streams.isNotEmpty) Tag('${streams.length} ${I18n.t('live')}', color: T.green),
        ]),
        const SizedBox(height: 4),
        Text(I18n.t('These machines are reading you right now. Nothing is hidden.'), style: Tx.tiny),
        const SizedBox(height: 12),
        for (final s in streams)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(children: [
              Container(width: 8, height: 8, decoration: BoxDecoration(color: (s['age_minutes'] as int? ?? 99) <= 5 ? T.green : T.amber, shape: BoxShape.circle)),
              const SizedBox(width: 8),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${s['device']}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                Text('${s['summary'] ?? ''}', style: Tx.tiny),
              ])),
              Text(_ago(s['age_minutes'] as int?), style: Tx.tiny),
            ]),
          ),
        if (captures.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(I18n.t('Saved in your file'), style: Tx.label),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final c in captures.take(4))
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image.network('${Api.base}/api/captures/${c['id']}/image', headers: Api.imageHeaders, width: 150, height: 46, fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const SizedBox.shrink()),
              ),
          ]),
        ],
      ]),
    );
  }
}

// --------------------------------------------------------- admin: access codes
class AccessCodesScreen extends StatefulWidget {
  const AccessCodesScreen({super.key});
  @override
  State<AccessCodesScreen> createState() => _AccessCodesScreenState();
}

class _AccessCodesScreenState extends State<AccessCodesScreen> {
  final key = GlobalKey<LoaderState<List>>();

  Future<void> _issue(Map u) async {
    try {
      final r = await Api.post('/api/staff/${u['id']}/code', {});
      if (mounted) { toast(context, '${u['name']}: ${r['code']}'); key.currentState?.reload(); }
    } on ApiError catch (e) { if (mounted) toast(context, e.message, error: true); }
  }

  Future<void> _revoke(Map u) async {
    final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      title: Text(I18n.t('Revoke this code?')),
      content: Text('${u['name']} ${I18n.t('will be signed out and will need a new code.')}'),
      actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: Text(I18n.t('Cancel'))),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(I18n.t('Revoke')))],
    ));
    if (ok != true) return;
    try { await Api.delete('/api/staff/${u['id']}/code'); if (mounted) { toast(context, I18n.t('Code revoked')); key.currentState?.reload(); } }
    on ApiError catch (e) { if (mounted) toast(context, e.message, error: true); }
  }

  void _copyLink(Map u) {
    final code = (u['login_code'] ?? '').toString().replaceAll('-', '');
    if (code.isEmpty) return;
    final base = Api.base.replaceAll(RegExp(r'/+$'), '');
    final link = '$base/app/?code=$code';
    Clipboard.setData(ClipboardData(text: link));
    toast(context, I18n.t('Login link copied. Send it to them: it opens the app with their code filled in.'));
  }

  @override
  Widget build(BuildContext context) => Loader<List>(key: key, load: () async => List.from(await Api.get('/api/staff/codes')), builder: (c, all, reload) {
        final staff = all.where((u) => u['role'] != 'patient').toList();
        final withCode = staff.where((u) => (u['login_code'] ?? '').toString().isNotEmpty).length;
        return PageScroll(maxWidth: 1000, children: [
          PageHead(
            crumb: I18n.t('Admin'),
            title: I18n.t('Access codes'),
            sub: '${staff.length} ${I18n.t('staff')} • $withCode ${I18n.t('holding a code')}',
            actions: [OutlinedButton.icon(onPressed: () => key.currentState?.reload(), icon: const Icon(Icons.refresh_rounded, size: 18), label: Text(I18n.t('Refresh')))],
          ),
          Surface(child: Row(children: [
            const IconChip(Icons.key_rounded, color: T.brand, size: 38),
            const SizedBox(width: 12),
            Expanded(child: Text(I18n.t('One code per person. Give it to them, they sign in with it, and revoke it the day they leave. Patients get their code at reception.'), style: Tx.small)),
          ])),
          SecBar(I18n.t('Doctors, nurses and desk'), action: '${staff.length}'),
          for (final u in staff)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Surface(
                padding: const EdgeInsets.all(14),
                child: Row(children: [
                  Avatar('${u['name']}', size: 42),
                  const SizedBox(width: 12),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Flexible(child: Text('${u['name']}', style: Tx.h2, overflow: TextOverflow.ellipsis)),
                      const SizedBox(width: 8),
                      Tag('${u['role']}'.toUpperCase(), color: T.brand),
                      if (u['active'] == 0) ...[const SizedBox(width: 6), Tag(I18n.t('inactive'), color: T.red)],
                    ]),
                    Text([u['specialty'], u['phone']].where((x) => x != null && '$x'.isNotEmpty).join(' • '), style: Tx.tiny),
                    const SizedBox(height: 6),
                    Row(children: [
                      Text((u['login_code'] ?? '').toString().isEmpty ? I18n.t('no code yet') : '${u['login_code']}',
                          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, letterSpacing: 1.6, color: (u['login_code'] ?? '').toString().isEmpty ? T.muted : T.ink)),
                      if ((u['code_issued_at'] ?? '').toString().isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Text(I18n.t('issued') + ' ${u['code_issued_at']}', style: Tx.tiny),
                      ],
                    ]),
                  ])),
                  const SizedBox(width: 8),
                  if ((u['login_code'] ?? '').toString().isNotEmpty)
                    IconButton(
                      tooltip: I18n.t('Copy login link'),
                      onPressed: () => _copyLink(u),
                      icon: const Icon(Icons.link_rounded, size: 18, color: T.brand),
                    ),
                  OutlinedButton(onPressed: () => _issue(u), child: Text((u['login_code'] ?? '').toString().isEmpty ? I18n.t('Give code') : I18n.t('New code'))),
                  if ((u['login_code'] ?? '').toString().isNotEmpty) ...[
                    const SizedBox(width: 6),
                    IconButton(onPressed: () => _revoke(u), icon: const Icon(Icons.block_rounded, size: 18, color: T.red), tooltip: I18n.t('Revoke')),
                  ],
                ]),
              ),
            ),
        ]);
      });
}

// ---------------------------------------------------------------- machine console
/// What the Open button opens: one machine, big and honest.
///
/// The same screen serves the demo and the real hardware. Nothing here is
/// hard-coded: the numbers, the waveform, the patient and the age all come from
/// `/api/devices/:id/events`, which the machine or the Edge Agent fills. Plug the
/// real machine in, push its first reading, and every element below replaces
/// itself with the real value within three seconds.
class DeviceConsoleScreen extends StatefulWidget {
  final Map device;
  const DeviceConsoleScreen({super.key, required this.device});
  @override
  State<DeviceConsoleScreen> createState() => _DeviceConsoleScreenState();
}

class _DeviceConsoleScreenState extends State<DeviceConsoleScreen> {
  final key = GlobalKey<LoaderState<List>>();
  final shot = GlobalKey();
  Timer? t;
  bool saving = false;

  Map get d => widget.device;

  @override
  void initState() {
    super.initState();
    t = Timer.periodic(const Duration(seconds: 3), (_) => key.currentState?.reload());
  }

  @override
  void dispose() {
    t?.cancel();
    super.dispose();
  }

  /// The patient this machine is currently working on. Kept across refreshes so a
  /// test reading does not silently drop the patient the real reading carried.
  int? patientId;
  String? patientName, patientUhid;

  Future<List> _load() async {
    final rows = List.from(await Api.get('/api/devices/${d['id']}/events'));
    final tagged = rows.firstWhere((e) => e['patient_id'] != null, orElse: () => null);
    if (tagged != null) patientId = tagged['patient_id'] as int?;
    if (patientId != null && patientName == null) {
      try {
        final p = Map.from(await Api.get('/api/patients/$patientId'));
        patientName = p['name'] as String?;
        patientUhid = p['uhid'] as String?;
      } on ApiError {
        // the patient row can be missing on an old event; the id is enough
      }
    }
    return rows;
  }

  Future<void> _test() async {
    try {
      await Api.post('/api/devices/${d['id']}/test-reading', patientId == null ? {} : {'patient_id': patientId});
      key.currentState?.reload();
      if (mounted) toast(context, I18n.t('Test reading received'));
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    }
  }

  Future<void> _capture(Map latest) async {
    final pid = latest['patient_id'];
    if (pid == null) {
      toast(context, I18n.t('Attach a patient to this machine first'), error: true);
      return;
    }
    setState(() => saving = true);
    try {
      final boundary = shot.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) throw ApiError('Console not ready');
      final image = await boundary.toImage(pixelRatio: 2.4);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final b64 = base64Encode(bytes!.buffer.asUint8List());
      await Api.post('/api/patients/$pid/capture', {
        'image': 'data:image/png;base64,$b64',
        'title': '${d['name']} reading',
        'note': _summaryOf(latest) ?? '',
        'reading': latest['payload'] ?? {},
      });
      if (mounted) toast(context, I18n.t('Saved to the case study'));
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  static String? _summaryOf(Map e) {
    final p = e['payload'];
    if (p is! Map) return null;
    final bits = <String>[];
    if (p['bp_sys'] != null && p['bp_dia'] != null) bits.add('BP ${p['bp_sys']}/${p['bp_dia']}');
    if (p['pulse'] != null) bits.add('Pulse ${p['pulse']}');
    if (p['spo2'] != null) bits.add('SpO2 ${p['spo2']}%');
    if (p['temp'] != null) bits.add('Temp ${p['temp']}');
    if (p['bpm'] != null) bits.add('${p['bpm']} bpm');
    if (p['glucose'] != null) bits.add('Glucose ${p['glucose']}');
    if (bits.isEmpty) {
      final skip = RegExp(r'patient|device|linked|_id$|waveform|samples', caseSensitive: false);
      final f = p.entries
          .where((x) => (x.value is num || x.value is String) && !skip.hasMatch('${x.key}'))
          .take(2);
      bits.addAll(f.map((x) => '${x.key} ${x.value}'));
    }
    return bits.isEmpty ? null : bits.join(' · ');
  }

  static int? _minutes(dynamic ts) {
    final t = DateTime.tryParse('${ts}'.replaceFirst(' ', 'T') + (('$ts').contains('Z') ? '' : 'Z'));
    if (t == null) return null;
    return DateTime.now().difference(t).inMinutes;
  }

  static List<double> _wave(Map p) {
    for (final k in ['waveform', 'samples', 'ecg', 'leads', 'data']) {
      final v = p[k];
      if (v is List && v.length > 8) {
        return v.map((x) => x is num ? x.toDouble() : double.tryParse('$x') ?? 0).toList();
      }
    }
    return const [];
  }

  static List<double> _series(List events, String field) => events
      .map((e) => (e['payload'] is Map) ? (e['payload'] as Map)[field] : null)
      .where((v) => v is num)
      .map((v) => (v as num).toDouble())
      .toList()
      .reversed
      .toList();

  /// The one number this machine exists for.
  static (String, String, String) _headline(Map? latest) {
    final p = latest?['payload'];
    if (p is! Map) return ('--', I18n.t('Waiting for the first reading'), '');
    if (p['bp_sys'] != null && p['bp_dia'] != null) return ('${p['bp_sys']}/${p['bp_dia']}', I18n.t('Blood pressure'), 'mmHg');
    if (p['systolic'] != null && p['diastolic'] != null) return ('${p['systolic']}/${p['diastolic']}', I18n.t('Blood pressure'), 'mmHg');
    if (p['bpm'] != null) return ('${p['bpm']}', I18n.t('Heart rate'), 'bpm');
    if (p['heart_rate'] != null) return ('${p['heart_rate']}', I18n.t('Heart rate'), 'bpm');
    if (p['spo2'] != null) return ('${p['spo2']}', I18n.t('Oxygen'), '%');
    if (p['temp'] != null) return ('${p['temp']}', I18n.t('Temperature'), '°');
    if (p['glucose'] != null) return ('${p['glucose']}', I18n.t('Glucose'), 'mg/dL');
    if (p['haemoglobin'] != null) return ('${p['haemoglobin']}', I18n.t('Haemoglobin'), 'g/dL');
    if (p['weight'] != null) return ('${p['weight']}', I18n.t('Weight'), 'kg');
    if (p['study'] != null) return ('${p['study']}', I18n.t('Study'), '');
    final first = p.entries.where((x) => x.value is num).toList();
    if (first.isNotEmpty) return ('${first.first.value}', '${first.first.key}', '');
    return ('--', I18n.t('Reading'), '');
  }

  static List<(String, String)> _chips(Map? latest) {
    final p = latest?['payload'];
    if (p is! Map) return const [];
    final out = <(String, String)>[];
    void add(String label, dynamic v, String unit) {
      if (v != null && v != '') out.add(('$label', '$v$unit'));
    }

    add('Pulse', p['pulse'], '');
    add('SpO2', p['spo2'], '%');
    add('Temp', p['temp'], '°');
    add('RR', p['resp_rate'], '');
    add('Glucose', p['glucose'], '');
    add('WBC', p['wbc'], '');
    add('Hb', p['haemoglobin'], '');
    add('Platelets', p['platelets'], '');
    add('Weight', p['weight'], ' kg');
    add('Height', p['height'], ' cm');
    return out.take(6).toList();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: T.page,
        body: SafeArea(
          child: Loader<List>(
            key: key,
            load: _load,
            builder: (c, events, reload) {
              final latest = events.isEmpty ? null : Map.from(events.first);
              final mins = latest == null ? null : _minutes(latest['created_at']);
              final live = mins != null && mins < 5;
              var patient = d['latest'] is Map ? (d['latest'] as Map)['patient'] : null;
              if (patient == null && patientId != null) {
                patient = {'id': patientId, 'name': patientName ?? '${I18n.t('Patient')} #$patientId', 'uhid': patientUhid ?? ''};
              }
              final (big, label, unit) = _headline(latest);
              final chips = _chips(latest);
              final wave = latest == null ? const <double>[] : _wave(Map.from(latest['payload'] as Map? ?? {}));
              final bpSeries = _series(events, 'bp_sys');
              final pulseSeries = _series(events, 'pulse');
              return PageScroll(maxWidth: 1180, children: [
                // Phone first: the machine name and its model get the full width,
                // and the live pill plus Test reading sit under them. In one row on a
                // 390px screen they left the name about one character wide.
                LayoutBuilder(builder: (c1, head) {
                  final narrow = head.maxWidth < 620;
                  final back = IconButton(onPressed: () => Navigator.pop(c), icon: const Icon(Icons.arrow_back_rounded));
                  final chip = IconChip(_catIcon[d['category']] ?? Icons.devices_other, color: T.brand, size: 44);
                  final names = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${d['name']}', style: Tx.h1),
                    Text('${d['model'] ?? ''} • ${d['protocol'] ?? ''} • ${d['location'] ?? ''}', style: Tx.tiny),
                  ]);
                  final pill = Tag(live ? I18n.t('live now') : _ago(mins), color: live ? T.green : T.muted, dot: true);
                  final test = OutlinedButton.icon(
                    onPressed: _test,
                    icon: const Icon(Icons.bolt_rounded, size: 16),
                    label: Text(I18n.t('Test reading')),
                  );
                  if (narrow) {
                    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [back, const SizedBox(width: 4), chip, const SizedBox(width: 12), Expanded(child: names)]),
                      const SizedBox(height: 10),
                      Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [pill, test]),
                    ]);
                  }
                  return Row(children: [
                    back, const SizedBox(width: 4), chip, const SizedBox(width: 12),
                    Expanded(child: names),
                    pill, const SizedBox(width: 8), test,
                  ]);
                }),
                const SizedBox(height: 16),
                LayoutBuilder(builder: (c2, box) {
                  final wide = box.maxWidth > 860;
                  final left = RepaintBoundary(
                    key: shot,
                    child: _ConsoleHead(
                      big: big,
                      label: label,
                      unit: unit,
                      chips: chips,
                      live: live,
                      ago: _ago(mins),
                      device: d,
                      patient: patient is Map ? patient : null,
                      onCapture: latest == null ? null : () => _capture(latest),
                      saving: saving,
                      onOpenPatient: (patient is Map && patient['id'] != null)
                          ? () => Navigator.push(c2, MaterialPageRoute(builder: (_) => Patient360(patientId: patient['id'] as int)))
                          : null,
                    ),
                  );
                  final right = _ConsoleTrace(
                    wave: wave,
                    payload: latest?['payload'] is Map ? Map.from(latest!['payload'] as Map) : null,
                    bpm: latest?['payload'] is Map ? (latest!['payload'] as Map)['bpm'] : null,
                    bp: bpSeries,
                    pulse: pulseSeries,
                    live: live,
                  );
                  if (!wide) return Column(children: [left, const SizedBox(height: 14), right]);
                  return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(flex: 5, child: left),
                    const SizedBox(width: 14),
                    Expanded(flex: 6, child: right),
                  ]);
                }),
                const SizedBox(height: 14),
                LayoutBuilder(builder: (c2, box) {
                  final wide = box.maxWidth > 860;
                  final list = Surface(
                    title: I18n.t('Readings'),
                    sub: '${events.length} ${I18n.t('recent')}',
                    child: events.isEmpty
                        ? Blank(title: I18n.t('No reading yet'), body: I18n.t('Send a test reading to prove the connection, or switch the machine on.'), icon: Icons.show_chart_rounded)
                        : Column(children: [
                            for (final e in events.take(10))
                              RowTile(
                                leading: const IconChip(Icons.show_chart_rounded, color: T.brand, size: 34),
                                title: _summaryOf(Map.from(e)) ?? '${e['kind']}',
                                sub: '${e['kind']} • ${_ago(_minutes(e['created_at']))}${e['patient_id'] != null ? ' • ${I18n.t('patient')} #${e['patient_id']}' : ''}',
                              ),
                          ]),
                  );
                  final token = Surface(
                    title: I18n.t('Machine token'),
                    sub: I18n.t('Paste this into the machine or the Edge Agent'),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      SelectableText('${d['token'] ?? ''}', style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5)),
                      const SizedBox(height: 10),
                      Text('${I18n.t('Protocol')}: ${d['protocol'] ?? ''}  •  ${I18n.t('Category')}: ${d['category'] ?? ''}', style: Tx.tiny),
                      const SizedBox(height: 6),
                      Text(I18n.t('When the real machine pushes its first reading, this whole screen fills with it in three seconds. Nothing to change here.'), style: Tx.tiny),
                    ]),
                  );
                  if (!wide) return Column(children: [list, const SizedBox(height: 14), token]);
                  return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(flex: 6, child: list),
                    const SizedBox(width: 14),
                    Expanded(flex: 5, child: token),
                  ]);
                }),
                const SizedBox(height: 30),
              ]);
            },
          ),
        ),
      );
}

class _ConsoleHead extends StatelessWidget {
  final String big, label, unit, ago;
  final List<(String, String)> chips;
  final bool live, saving;
  final Map device;
  final Map? patient;
  final VoidCallback? onCapture, onOpenPatient;
  const _ConsoleHead({
    required this.big, required this.label, required this.unit, required this.chips,
    required this.live, required this.ago, required this.device, this.patient,
    this.onCapture, this.onOpenPatient, this.saving = false,
  });
  @override
  Widget build(BuildContext context) => Surface(
        title: I18n.t('Live reading'),
        sub: live ? I18n.t('Streaming right now') : ago,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(big, style: const TextStyle(fontSize: 46, height: 1.0, fontWeight: FontWeight.w900, color: T.ink, letterSpacing: -1.5)),
            if (unit.isNotEmpty) Padding(padding: const EdgeInsets.only(left: 6, bottom: 6), child: Text(unit, style: Tx.small)),
            const Spacer(),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(color: live ? T.greenSoft : T.line2, borderRadius: BorderRadius.circular(20)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Container(width: 7, height: 7, decoration: BoxDecoration(color: live ? T.green : T.muted, shape: BoxShape.circle)),
                const SizedBox(width: 6),
                Text(live ? I18n.t('LIVE') : I18n.t('IDLE'), style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: .8, color: live ? T.green : T.muted)),
              ]),
            ),
          ]),
          const SizedBox(height: 2),
          Text(label, style: Tx.tiny),
          if (chips.isNotEmpty) ...[
            const SizedBox(height: 14),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final (k, v) in chips)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  decoration: BoxDecoration(color: T.page, borderRadius: BorderRadius.circular(10), border: Border.all(color: T.line)),
                  child: RichText(
                    text: TextSpan(children: [
                      TextSpan(text: '$k ', style: const TextStyle(fontSize: 10.5, color: T.muted, fontWeight: FontWeight.w700)),
                      TextSpan(text: v, style: const TextStyle(fontSize: 13, color: T.ink, fontWeight: FontWeight.w800)),
                    ]),
                  ),
                ),
            ]),
          ],
          const SizedBox(height: 16),
          if (patient != null)
            Container(
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(color: T.brandSoft, borderRadius: BorderRadius.circular(12)),
              child: Row(children: [
                Avatar('${patient!['name']}', size: 32),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${patient!['name']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: T.ink)),
                    Text('${patient!['uhid'] ?? ''} • ${I18n.t('attached to this machine')}', style: Tx.tiny),
                  ]),
                ),
                if (onOpenPatient != null)
                  TextButton(onPressed: onOpenPatient, child: Text(I18n.t('Open patient'), style: const TextStyle(fontSize: 11.5))),
              ]),
            )
          else
            Container(
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(color: T.page, borderRadius: BorderRadius.circular(12), border: Border.all(color: T.line)),
              child: Row(children: [
                const IconChip(Icons.person_off_outlined, color: T.muted, size: 30),
                const SizedBox(width: 10),
                Expanded(child: Text(I18n.t('No patient tagged yet. Start a visit and the machine reading follows that patient automatically.'), style: Tx.tiny)),
              ]),
            ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: saving ? null : onCapture,
              icon: saving
                  ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.camera_alt_outlined, size: 17),
              label: Text(saving ? I18n.t('Saving...') : I18n.t('Capture into case study')),
            ),
          ),
        ]),
      );
}

class _ConsoleTrace extends StatelessWidget {
  final List<double> wave, bp, pulse;
  final dynamic bpm;
  final Map? payload;
  final bool live;
  const _ConsoleTrace({required this.wave, required this.bp, required this.pulse, this.bpm, this.payload, required this.live});
  @override
  Widget build(BuildContext context) => Surface(
        title: wave.isNotEmpty ? I18n.t('ECG trace') : I18n.t('Trend'),
        sub: wave.isNotEmpty ? '${wave.length} ${I18n.t('samples')} • ${bpm ?? '--'} bpm' : I18n.t('Last readings from this machine'),
        child: Column(children: [
          SizedBox(
            height: 208,
            child: wave.isNotEmpty
                ? CustomPaint(painter: _WavePainter(wave, live), size: Size.infinite)
                : (bp.length > 1 || pulse.length > 1)
                    ? Column(children: [
                        if (bp.length > 1) ...[
                          Row(children: [Text(I18n.t('Systolic'), style: Tx.tiny), const Spacer(), Text('${bp.last.toStringAsFixed(0)} mmHg', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: T.ink))]),
                          const SizedBox(height: 4),
                          SizedBox(height: 62, child: Spark(data: bp, color: T.red)),
                          const SizedBox(height: 12),
                        ],
                        if (pulse.length > 1) ...[
                          Row(children: [Text(I18n.t('Pulse'), style: Tx.tiny), const Spacer(), Text('${pulse.last.toStringAsFixed(0)} bpm', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: T.ink))]),
                          const SizedBox(height: 4),
                          SizedBox(height: 62, child: Spark(data: pulse, color: T.brand)),
                        ],
                      ])
                    : Blank(title: I18n.t('Nothing to plot yet'), body: I18n.t('Two readings are enough to draw the trend.'), icon: Icons.insights_rounded),
          ),
          if (payload != null && (payload!['rhythm'] != null || payload!['leads'] != null)) ...[
            const SizedBox(height: 12),
            Row(children: [
              if (payload!['rhythm'] != null) Tag('${I18n.t('Rhythm')}: ${payload!['rhythm']}', color: T.green),
              if (payload!['leads'] != null) ...[
                const SizedBox(width: 8),
                Tag('${payload!['leads']} ${I18n.t('leads')}', color: T.brand),
              ],
            ]),
          ],
        ]),
      );
}

class _WavePainter extends CustomPainter {
  final List<double> data;
  final bool live;
  _WavePainter(this.data, this.live);

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()..color = const Color(0x110B1B3A)..strokeWidth = 1;
    for (var i = 1; i < 4; i++) {
      final y = size.height * i / 4;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    for (var i = 1; i < 6; i++) {
      final x = size.width * i / 6;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
    }
    final min = data.reduce((a, b) => a < b ? a : b);
    final max = data.reduce((a, b) => a > b ? a : b);
    final span = (max - min).abs() < 1e-6 ? 1.0 : (max - min);
    final path = Path();
    for (var i = 0; i < data.length; i++) {
      final x = size.width * i / (data.length - 1);
      final y = size.height - ((data[i] - min) / span) * size.height * .82 - size.height * .09;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    final glow = Paint()
      ..color = T.brand.withValues(alpha: .18)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round;
    final line = Paint()
      ..color = live ? T.brand : T.muted
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(path, glow);
    canvas.drawPath(path, line);
  }

  @override
  bool shouldRepaint(covariant _WavePainter old) => old.data != data || old.live != live;
}
