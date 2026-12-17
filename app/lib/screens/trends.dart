// One analyte as a line across visits. A number on a report is a fact; three of
// them in a row is a direction, and that is what a doctor actually acts on.
import 'package:flutter/material.dart';
import '../core.dart';
import '../design.dart';
import '../i18n.dart';

class PatientTrendsCard extends StatefulWidget {
  const PatientTrendsCard({super.key, required this.patientId});
  final int patientId;
  @override
  State<PatientTrendsCard> createState() => _PatientTrendsCardState();
}

class _PatientTrendsCardState extends State<PatientTrendsCard> {
  List _analytes = [];
  Map? _series;
  String? _picked;
  bool _loading = true;

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    try {
      final r = Map.from(await Api.get('/api/patients/${widget.patientId}/trends'));
      final list = List.from(r['analytes'] ?? []);
      if (!mounted) return;
      setState(() {
        _analytes = list;
        _loading = false;
        _picked ??= list.isNotEmpty ? '${list.first['analyte']}' : null;
      });
      if (_picked != null) await _pick(_picked!);
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _pick(String name) async {
    try {
      final s = Map.from(await Api.get('/api/patients/${widget.patientId}/trends/${Uri.encodeComponent(name)}'));
      if (mounted) setState(() { _picked = name; _series = s; });
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Surface(title: 'Trends', child: SizedBox(height: 60, child: Center(child: CircularProgressIndicator(strokeWidth: 2))));
    if (_analytes.isEmpty) {
      return Surface(
        title: I18n.t('Trends across visits'),
        sub: I18n.t('A line needs two reports.'),
        child: Blank(title: I18n.t('No repeat results yet'), body: I18n.t('Jab ek hi test do baar hoga, uska graph yahan aayega.'), icon: Icons.show_chart),
      );
    }
    final s = _series ?? {};
    final points = List.from(s['points'] ?? []);
    final values = points.map((p) => (p['value'] as num).toDouble()).toList();
    final change = (s['change'] ?? 0) as num;
    return Surface(
      title: I18n.t('Trends across visits'),
      sub: '${s['analyte'] ?? ''} • ${points.length} ${I18n.t('readings')} • ${s['unit'] ?? ''}',
      action: Tag(change == 0 ? I18n.t('stable') : '${change > 0 ? '▲' : '▼'} ${change.abs()}', color: change == 0 ? T.muted : T.brand),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final a in _analytes.take(10))
            ChoiceChip(
              label: Text('${a['analyte']}', style: const TextStyle(fontSize: 11.5)),
              selected: _picked == '${a['analyte']}',
              onSelected: (_) => _pick('${a['analyte']}'),
            ),
        ]),
        const SizedBox(height: 12),
        SizedBox(height: 120, child: CustomPaint(painter: _LinePainter(values, T.brand), child: const SizedBox.expand())),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(child: Text('${I18n.t('first')} ${points.isEmpty ? '—' : points.first['value']} ${s['unit'] ?? ''}', style: Tx.tiny)),
          Text('${I18n.t('latest')} ${s['latest'] ?? '—'} ${s['unit'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
        ]),
        if (points.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('${points.first['date'] ?? ''}'.split(' ').first + ' → ' + '${points.last['date'] ?? ''}'.split(' ').first, style: Tx.tiny),
          ),
      ]),
    );
  }
}

class _LinePainter extends CustomPainter {
  _LinePainter(this.values, this.color);
  final List<double> values;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty) return;
    final min = values.reduce((a, b) => a < b ? a : b);
    final max = values.reduce((a, b) => a > b ? a : b);
    final span = (max - min).abs() < 0.0001 ? 1.0 : (max - min);
    final grid = Paint()..color = T.line..strokeWidth = 1;
    for (var i = 0; i <= 3; i++) {
      final y = size.height * i / 3;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    final path = Path();
    final dots = <Offset>[];
    for (var i = 0; i < values.length; i++) {
      final x = values.length == 1 ? size.width / 2 : size.width * i / (values.length - 1);
      final y = size.height - ((values[i] - min) / span) * (size.height - 12) - 6;
      dots.add(Offset(x, y));
      if (i == 0) { path.moveTo(x, y); } else { path.lineTo(x, y); }
    }
    canvas.drawPath(path, Paint()..color = color..style = PaintingStyle.stroke..strokeWidth = 2.4..strokeCap = StrokeCap.round);
    final dot = Paint()..color = color;
    for (final d in dots) {
      canvas.drawCircle(d, 3.2, dot);
    }
  }

  @override
  bool shouldRepaint(_LinePainter old) => old.values != values;
}

class PatientEwsCard extends StatefulWidget {
  const PatientEwsCard({super.key, required this.patientId});
  final int patientId;
  @override
  State<PatientEwsCard> createState() => _PatientEwsCardState();
}

class _PatientEwsCardState extends State<PatientEwsCard> {
  Map _e = {};
  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    try {
      final r = Map.from(await Api.get('/api/patients/${widget.patientId}/ews'));
      if (mounted) setState(() => _e = r);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final score = _e['score'];
    final band = '${_e['band'] ?? 'no_data'}';
    final color = band == 'high' ? T.red : band == 'medium' || band == 'low_medium' ? T.amber : band == 'low' ? T.green : T.muted;
    final trend = '${_e['trend'] ?? 'first'}';
    return Surface(
      title: I18n.t('Early warning score'),
      sub: '${I18n.t('NEWS2 from the last vitals')} • ${_e['at'] ?? '—'}',
      action: IconButton(onPressed: _load, icon: const Icon(Icons.refresh_rounded, size: 18)),
      child: score == null
          ? Blank(title: I18n.t('No vitals recorded'), body: I18n.t('Triage vitals se score banta hai.'), icon: Icons.monitor_heart_outlined)
          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Container(
                  width: 54, height: 54, alignment: Alignment.center,
                  decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(14)),
                  child: Text('$score', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 22, color: color)),
                ),
                const SizedBox(width: 12),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(band.toUpperCase(), style: TextStyle(fontWeight: FontWeight.w900, fontSize: 12, letterSpacing: 1, color: color)),
                  Text('${_e['advice'] ?? ''}', style: Tx.small),
                  if (trend != 'first')
                    Text('${_e['previous'] ?? '—'} → $score (${I18n.t(trend)})', style: Tx.tiny),
                ])),
              ]),
            ]),
    );
  }
}
