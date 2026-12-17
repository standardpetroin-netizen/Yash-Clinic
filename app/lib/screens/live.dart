import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import '../core.dart';
import '../i18n.dart';
import '../design.dart';
import 'hardware.dart' show AddHardwareSheet;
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
            Row(children: [
              Expanded(child: StatTile(label: I18n.t('Machines'), value: '${counts['devices'] ?? 0}', icon: Icons.sensors, color: T.brand, sub: '${counts['idle'] ?? 0} ${I18n.t('idle')}')),
              const SizedBox(width: 12),
              Expanded(child: StatTile(label: I18n.t('Streaming now'), value: '${counts['live'] ?? 0}', icon: Icons.sensors, color: T.green, sub: I18n.t('reading in the last 5 min'))),
              const SizedBox(width: 12),
              Expanded(child: StatTile(label: I18n.t('On a patient'), value: '${counts['reading_now'] ?? 0}', icon: Icons.person_search_outlined, color: T.violet, sub: I18n.t('tagged to a case'))),
              const SizedBox(width: 12),
              Expanded(child: StatTile(label: I18n.t('Readings today'), value: '${counts['events_today'] ?? 0}', icon: Icons.show_chart_rounded, color: T.cyan, sub: I18n.t('all machines'))),
            ]),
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
                for (final d in list) SizedBox(width: w, child: _DeviceCard(d: d, onOpen: () => sheet(c, (x) => _DeviceSheet(d: d), full: true), onTest: () => _test(d, reload))),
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

class _DeviceSheet extends StatelessWidget {
  final Map d;
  const _DeviceSheet({required this.d});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(18),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              IconChip(_catIcon[d['category']] ?? Icons.devices_other, color: T.brand, size: 42),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${d['name']}', style: Tx.h2),
                  Text('${d['model'] ?? ''} • ${d['protocol'] ?? ''} • ${d['location'] ?? ''}', style: Tx.tiny),
                ]),
              ),
            ]),
            const SizedBox(height: 14),
            DeviceReadings(deviceId: d['id'] as int),
            const SizedBox(height: 14),
            if (d['token'] != null)
              Surface(
                title: I18n.t('Machine token'),
                sub: I18n.t('Paste this into the machine or the Edge Agent'),
                child: SelectableText('${d['token']}', style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
              ),
          ]),
        ),
      );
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
