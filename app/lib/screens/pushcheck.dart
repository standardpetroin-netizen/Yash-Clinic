// The Firebase setup check, in plain words: which step is done, which is not,
// and one button that asks Google whether the key really works.
import 'package:flutter/material.dart';
import '../core.dart';
import '../design.dart';
import '../i18n.dart';

class PushCheckCard extends StatefulWidget {
  const PushCheckCard({super.key});
  @override
  State<PushCheckCard> createState() => _PushCheckCardState();
}

class _PushCheckCardState extends State<PushCheckCard> {
  Future<Map> _load() async => Map.from(await Api.get('/api/push/selfcheck'));

  Future<void> _test(BuildContext c) async {
    try {
      final r = Map.from(await Api.post('/api/push/selftest', {}));
      if (c.mounted) toast(c, '${r['message'] ?? ''}', error: r['ok'] != true);
    } catch (e) {
      if (c.mounted) toast(c, '$e', error: true);
    }
  }

  @override
  Widget build(BuildContext context) => Loader<Map>(load: _load, builder: (c, m, reload) {
    final steps = List.from(m['steps'] ?? []);
    final ready = m['ready'] == true;
    final missing = steps.where((s) => s['ok'] == false).toList();
    return Surface(
      title: I18n.t('Push setup check'),
      sub: ready ? I18n.t('Everything is in place. Alarms reach the phone with the app closed.') : '${missing.length} ${I18n.t('steps left')}',
      action: Row(mainAxisSize: MainAxisSize.min, children: [
        OutlinedButton.icon(onPressed: reload, icon: const Icon(Icons.refresh_rounded, size: 16), label: Text(I18n.t('Re-check'))),
        const SizedBox(width: 8),
        FilledButton.icon(onPressed: () => _test(c), icon: const Icon(Icons.verified_outlined, size: 16), label: Text(I18n.t('Test credentials'))),
      ]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final s in steps)
          Padding(
            padding: const EdgeInsets.only(bottom: 7),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(
                s['ok'] == true ? Icons.check_circle_rounded : (s['ok'] == null ? Icons.help_outline_rounded : Icons.error_outline_rounded),
                size: 17,
                color: s['ok'] == true ? T.green : (s['ok'] == null ? T.amber : T.red),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${s['label']}', style: Tx.small),
                  if (s['ok'] == false && s['hint'] != null) Text('${s['hint']}', style: Tx.tiny),
                ]),
              ),
            ]),
          ),
      ]),
    );
  });
}
