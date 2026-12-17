import 'dart:async';
import 'package:flutter/material.dart';
import '../i18n.dart';
import '../core.dart';

// ======================= Live flow =======================
// One screen that shows the whole clinic as a pipeline: every stage a patient passes through,
// every hardware feed, and anything that has got stuck. It refreshes itself every 10 seconds,
// so the front desk and admin can see the clinic breathe without opening five different tabs.
class LiveFlowScreen extends StatefulWidget {
  const LiveFlowScreen({super.key});
  @override
  State<LiveFlowScreen> createState() => _LiveFlowScreenState();
}

class _LiveFlowScreenState extends State<LiveFlowScreen> {
  final _key = GlobalKey<LoaderState<Map>>();
  Timer? _t;
  @override
  void initState() { super.initState(); _t = Timer.periodic(const Duration(seconds: 10), (_) => _key.currentState?.reload()); }
  @override
  void dispose() { _t?.cancel(); super.dispose(); }

  static const _icons = {'booked': Icons.event_available, 'waiting': Icons.how_to_reg, 'triaged': Icons.monitor_heart, 'in-consult': Icons.medical_services, 'lab': Icons.biotech, 'pharmacy': Icons.medication, 'billing': Icons.receipt_long, 'completed': Icons.verified};
  static const _cat = {'vitals': Icons.favorite, 'ecg': Icons.show_chart, 'lab': Icons.biotech, 'imaging': Icons.image, 'biometric': Icons.fingerprint, 'spirometer': Icons.air, 'glucose': Icons.bloodtype};

  Color _health(String h) => h == 'live' ? const Color(0xFF1E8E3E) : h == 'offline' ? const Color(0xFFB3261E) : h == 'stale' ? const Color(0xFFE37400) : kMuted;
  String _ago(dynamic m) => m == null ? 'kabhi nahi' : (m as num) < 1 ? 'abhi' : m < 60 ? '$m min' : '${(m / 60).floor()} ghante';

  @override
  Widget build(BuildContext context) => Loader<Map>(key: _key, load: () async => Map.from(await Api.get('/api/sync/status')), builder: (c, m, r) {
        final stages = List.from(m['stages']); final devs = List.from(m['devices']); final stuck = List.from(m['stuck']); final feed = List.from(m['feed']); final cams = Map.from(m['cameras'] ?? {});
        final live = devs.where((d) => d['health'] == 'live').length;
        return ListView(padding: const EdgeInsets.all(14), children: [
          Card(color: stuck.isEmpty ? const Color(0xFFE6F4EA) : const Color(0xFFFDECEA), child: Padding(padding: const EdgeInsets.all(14), child: Row(children: [
            Icon(stuck.isEmpty ? Icons.check_circle : Icons.warning_amber_rounded, color: stuck.isEmpty ? const Color(0xFF1E8E3E) : const Color(0xFFB3261E)), const SizedBox(width: 10),
            Expanded(child: Text(stuck.isEmpty ? I18n.t('Everything is moving. No patient or device is stuck.') : '${stuck.length} cheez dhyaan maangti hai', style: TextStyle(fontWeight: FontWeight.w800, color: stuck.isEmpty ? const Color(0xFF1E8E3E) : const Color(0xFFB3261E)))),
            Text('$live/${devs.length} devices live', style: const TextStyle(fontSize: 12, color: kMuted, fontWeight: FontWeight.w700)),
          ]))),
          const SizedBox(height: 6),
          Section(I18n.t('The patient journey, right now'), []),
          SizedBox(height: 104, child: ListView.separated(scrollDirection: Axis.horizontal, itemCount: stages.length, separatorBuilder: (_, i) => const Padding(padding: EdgeInsets.symmetric(vertical: 40), child: Icon(Icons.chevron_right, size: 18, color: kMuted)), itemBuilder: (_, i) {
            final s = stages[i]; final n = (s['n'] as num).toInt(); final hot = n > 0 && s['key'] != 'completed';
            return Container(width: 98, padding: const EdgeInsets.all(10), decoration: BoxDecoration(color: hot ? kBrand.withValues(alpha: .08) : Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: hot ? kBrand.withValues(alpha: .45) : const Color(0xFFE3EAF8))),
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [Icon(_icons[s['key']] ?? Icons.circle, size: 20, color: hot ? kBrand : kMuted), const SizedBox(height: 4), Text('$n', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: hot ? kBrand : const Color(0xFF0B1F44))), Text(s['label'], textAlign: TextAlign.center, style: const TextStyle(fontSize: 11, color: kMuted, fontWeight: FontWeight.w600))]));
          })),
          if (stuck.isNotEmpty) Section('Dhyaan dein', [for (final s in stuck) Card(color: const Color(0xFFFFF4E5), child: ListTile(dense: true, leading: Icon(s['kind'] == 'device' ? Icons.sensors_off : Icons.timer_outlined, color: const Color(0xFFE37400)), title: Text(s['text'], style: const TextStyle(fontWeight: FontWeight.w700))))]),
          Section('Hardware (${devs.length})', [GridView.count(crossAxisCount: 2, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), crossAxisSpacing: 8, mainAxisSpacing: 8, childAspectRatio: 2.3, children: [
            for (final d in devs) Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: const Color(0xFFE3EAF8))), child: Row(children: [
              Icon(_cat[d['category']] ?? Icons.sensors, size: 20, color: _health(d['health'])), const SizedBox(width: 8),
              Expanded(child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [Text(d['name'], maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800)), Text('${d['health']} • ${_ago(d['minutes_since'])} • ${d['events']} readings', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.5, color: _health(d['health']), fontWeight: FontWeight.w700))])),
            ])),
          ]),
          if (cams.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text('CCTV: ${cams.entries.map((e) => '${e.value} ${e.key}').join(' • ')}', style: const TextStyle(fontSize: 12, color: kMuted, fontWeight: FontWeight.w700)))]),
          Section(I18n.t('Device feed (just arrived)'), [if (feed.isEmpty) Empty(I18n.t('No device data yet'), icon: Icons.sensors) else for (final f in feed) ListTile(dense: true, contentPadding: EdgeInsets.zero, leading: Icon(_cat[f['kind']] ?? Icons.bolt, size: 18, color: kBrand), title: Text('${f['device']}${f['patient'] != null ? ' → ${f['patient']}' : ''}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)), subtitle: Text('${f['kind']} • ${f['linked_to'] ?? ''}', style: const TextStyle(fontSize: 11)), trailing: Text('${f['created_at']}'.length >= 16 ? '${f['created_at']}'.substring(11, 16) : '', style: const TextStyle(fontSize: 11, color: kMuted)))]),
          const SizedBox(height: 40),
        ]);
      });
}
