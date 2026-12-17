import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core.dart';
import '../design.dart';
import '../i18n.dart';

/// The clinic's alarm line.
///
/// Two things must never wait for somebody to open a screen: a machine reading that
/// has crossed a danger line, and a biometric punch that does not make sense. Both
/// arrive as alerts from the server; this widget polls them, rings the phone, and
/// keeps a red strip above whatever the user is doing until somebody acknowledges it.
class Alarms {
  static final ValueNotifier<List> open = ValueNotifier<List>([]);
  static final ValueNotifier<int> lastRing = ValueNotifier<int>(0);
  static int _seenMaxId = 0;

  static Future<void> refresh() async {
    try {
      final r = Map.from(await Api.get('/api/alerts/live'));
      final list = List.from(r['alerts'] ?? []);
      open.value = list;
      final maxId = list.isEmpty ? 0 : list.map((e) => _id(e['id'])).reduce((a, b) => a > b ? a : b);
      if (maxId > _seenMaxId) {
        if (_seenMaxId != 0) _ring(list);
        _seenMaxId = maxId;
      }
    } on ApiError {
      // the alarm line stays quiet while the server is unreachable; the next poll retries
    }
  }

  static int _id(dynamic v) => int.tryParse('$v') ?? 0;
  static int Numbered(dynamic v) => _id(v);

  /// Three bursts of the system alert tone plus a hard haptic, repeated, so a phone in
  /// a pocket still registers it. No sound library, nothing to keep in sync.
  static Future<void> _ring(List list) async {
    final critical = list.any((a) => a['severity'] == 'critical' && (a['sound'] == 1 || a['sound'] == true));
    if (!critical) return;
    for (var i = 0; i < 3; i++) {
      SystemSound.play(SystemSoundType.alert);
      HapticFeedback.heavyImpact();
      await Future.delayed(const Duration(milliseconds: 420));
    }
    lastRing.value++;
  }

  static Future<void> ack(int id) async {
    try {
      await Api.post('/api/alerts/$id/ack', {});
      await refresh();
    } on ApiError {
      // acknowledged on the next poll if the network comes back
    }
  }

  static Future<void> ackAll() async {
    try {
      await Api.post('/api/alerts/ack-all', {});
      open.value = [];
    } on ApiError {
      // ignore
    }
  }
}

/// Polls the alarm line for the life of the signed-in session.
class AlarmHost extends StatefulWidget {
  final Widget child;
  const AlarmHost({super.key, required this.child});
  @override
  State<AlarmHost> createState() => _AlarmHostState();
}

class _AlarmHostState extends State<AlarmHost> {
  Timer? t;
  @override
  void initState() {
    super.initState();
    Alarms.refresh();
    t = Timer.periodic(const Duration(seconds: 12), (_) => Alarms.refresh());
  }

  @override
  void dispose() {
    t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<List>(
        valueListenable: Alarms.open,
        builder: (c, list, _) => Column(children: [
          if (list.isNotEmpty) AlarmStrip(alerts: list),
          Expanded(child: widget.child),
        ]),
      );
}

/// A bell with the open-alarm count, for the app bar and the wide header.
class AlarmBell extends StatelessWidget {
  const AlarmBell({super.key});
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<List>(
        valueListenable: Alarms.open,
        builder: (c, list, _) => IconButton(
          tooltip: I18n.t('Alarms'),
          onPressed: () => showAlarmSheet(context),
          icon: Badge(
            isLabelVisible: list.isNotEmpty,
            label: Text('${list.length}'),
            backgroundColor: T.heart,
            child: Icon(list.isEmpty ? Icons.notifications_none_rounded : Icons.notifications_active_rounded, size: 20, color: list.isEmpty ? T.muted : T.heart),
          ),
        ),
      );
}

/// The red strip itself: what is wrong, for whom, and one tap to acknowledge.
class AlarmStrip extends StatelessWidget {
  final List alerts;
  const AlarmStrip({super.key, required this.alerts});
  @override
  Widget build(BuildContext context) {
    final top = Map.from(alerts.first);
    final critical = top['severity'] == 'critical';
    final more = alerts.length - 1;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => showAlarmSheet(context),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
          decoration: BoxDecoration(
            gradient: critical ? T.gradHeart : const LinearGradient(colors: [T.amber, Color(0xFFF5B23C)]),
          ),
          child: SafeArea(
            bottom: false,
            child: Row(children: [
              const Icon(Icons.notifications_active_rounded, color: Colors.white, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${top['title']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w900)),
                  Text('${top['body'] ?? ''}${more > 0 ? '  ·  +$more more' : ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Colors.white.withValues(alpha: .9), fontSize: 11.5)),
                ]),
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed: () => showAlarmSheet(context),
                style: TextButton.styleFrom(foregroundColor: Colors.white, backgroundColor: Colors.white.withValues(alpha: .18), padding: const EdgeInsets.symmetric(horizontal: 12), minimumSize: const Size(0, 32)),
                child: Text(I18n.t('See'), style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

Future<void> showAlarmSheet(BuildContext context) async {
  await Alarms.refresh();
  if (!context.mounted) return;
  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
    builder: (c) => _AlarmSheet(),
  );
}

class _AlarmSheet extends StatelessWidget {
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<List>(
        valueListenable: Alarms.open,
        builder: (c, list, _) => Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 22),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              const IconChip(Icons.notifications_active_rounded, color: T.heart, size: 40),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(I18n.t('Alarms'), style: Tx.h2),
                Text('${list.length} ${I18n.t('open')}', style: Tx.tiny),
              ])),
              if (list.isNotEmpty)
                TextButton(onPressed: () => Alarms.ackAll(), child: Text(I18n.t('Acknowledge all'), style: const TextStyle(fontSize: 11.5))),
            ]),
            const SizedBox(height: 12),
            if (list.isEmpty)
              Blank(title: I18n.t('All clear'), body: I18n.t('No machine reading is out of range and no punch is waiting for a look.'), icon: Icons.verified_rounded)
            else
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .6),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: list.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (c2, i) {
                    final a = Map.from(list[i]);
                    final crit = a['severity'] == 'critical';
                    return Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(color: crit ? T.redSoft : T.amberSoft, borderRadius: BorderRadius.circular(14), border: Border.all(color: (crit ? T.red : T.amber).withValues(alpha: .25))),
                      child: Row(children: [
                        Icon(crit ? Icons.warning_amber_rounded : Icons.info_outline_rounded, color: crit ? T.red : T.amber, size: 20),
                        const SizedBox(width: 10),
                        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('${a['title']}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: T.ink)),
                          if (a['body'] != null) Text('${a['body']}', style: Tx.tiny),
                          Text('${a['created_at'] ?? ''}', style: Tx.tiny.copyWith(fontSize: 10.5)),
                        ])),
                        TextButton(
                          onPressed: () => Alarms.ack(Alarms.Numbered(a['id'])),
                          style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10), minimumSize: const Size(0, 30)),
                          child: Text(I18n.t('Ack'), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
                        ),
                      ]),
                    );
                  },
                ),
              ),
          ]),
        ),
      );
}
