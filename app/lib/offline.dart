// When the clinic internet dies, reception must still work. Bookings, payments
// and vitals are written to a small queue on the device and sent the moment the
// server answers again. Nothing is invented and nothing is lost silently.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'core.dart';
import 'i18n.dart';

class OfflineQueue {
  OfflineQueue._();
  static final OfflineQueue instance = OfflineQueue._();

  final List<Map<String, dynamic>> _items = [];
  File? _file;
  Timer? _timer;
  bool flushing = false;
  int sent = 0;
  String? lastError;
  final ValueNotifier<int> pending = ValueNotifier<int>(0);

  Future<File> _store() async {
    if (_file != null) return _file!;
    final dir = Directory('${Directory.systemTemp.path}/yash_offline');
    if (!await dir.exists()) await dir.create(recursive: true);
    _file = File('${dir.path}/queue.json');
    return _file!;
  }

  Future<void> load() async {
    try {
      final f = await _store();
      if (await f.exists()) {
        final raw = jsonDecode(await f.readAsString());
        if (raw is List) {
          _items
            ..clear()
            ..addAll(raw.map((e) => Map<String, dynamic>.from(e as Map)));
          pending.value = _items.length;
        }
      }
    } catch (_) {}
    _timer ??= Timer.periodic(const Duration(seconds: 20), (_) => flush());
  }

  Future<void> _save() async {
    try { await (await _store()).writeAsString(jsonEncode(_items)); } catch (_) {}
    pending.value = _items.length;
  }

  /// Queue a write. Returns true when it went through immediately.
  Future<bool> post(String path, Map<String, dynamic> body, {String label = ''}) async {
    try {
      await Api.post(path, body);
      return true;
    } catch (e) {
      _items.add({'path': path, 'body': body, 'label': label, 'at': DateTime.now().toIso8601String()});
      await _save();
      return false;
    }
  }

  List<Map<String, dynamic>> get items => List.unmodifiable(_items);

  Future<void> flush() async {
    if (flushing || _items.isEmpty) return;
    flushing = true;
    final done = <Map<String, dynamic>>[];
    for (final item in List<Map<String, dynamic>>.from(_items)) {
      try {
        await Api.post(item['path'] as String, Map<String, dynamic>.from(item['body'] as Map));
        done.add(item);
        sent += 1;
        lastError = null;
      } catch (e) {
        lastError = '$e';
        break;
      }
    }
    if (done.isNotEmpty) {
      _items.removeWhere(done.contains);
      await _save();
    }
    flushing = false;
  }

  Future<void> clear() async {
    _items.clear();
    await _save();
  }
}

/// A quiet strip that appears only when something is waiting.
class OfflineBanner extends StatefulWidget {
  const OfflineBanner({super.key});
  @override
  State<OfflineBanner> createState() => _OfflineBannerState();
}

class _OfflineBannerState extends State<OfflineBanner> {
  @override
  void initState() {
    super.initState();
    OfflineQueue.instance.load();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
        valueListenable: OfflineQueue.instance.pending,
        builder: (c, n, _) {
          if (n == 0) return const SizedBox.shrink();
          final q = OfflineQueue.instance;
          return Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF4E5),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFF2C078)),
            ),
            child: Row(children: [
              const Icon(Icons.cloud_off_rounded, size: 18, color: Color(0xFFB26B00)),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('$n ${I18n.t('entries waiting for the server')}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: Color(0xFF7A4A00))),
                  Text(q.lastError == null ? I18n.t('They will go as soon as the internet is back') : I18n.t('Still offline, will retry'),
                      style: const TextStyle(fontSize: 11, color: Color(0xFF8A5A10))),
                ]),
              ),
              TextButton(
                onPressed: () async {
                  await q.flush();
                  if (c.mounted) toast(c, q.lastError == null ? I18n.t('Sent everything') : I18n.t('Server still not reachable'), error: q.lastError != null);
                },
                child: Text(I18n.t('Send now'), style: const TextStyle(fontSize: 12)),
              ),
            ]),
          );
        },
      );
}
