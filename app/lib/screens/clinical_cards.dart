// Clinical depth in the app: the vaccination register with due dates, the WHO
// growth percentile chart, the running problem list and the mg/kg dose calculator.
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'package:http/http.dart' as http;
import '../core.dart';
import '../design.dart';
import '../i18n.dart';

/// Opens a server PDF in the system print dialog (works with a Bluetooth or
/// USB thermal printer through Android's own print service).
Future<void> printDoc(BuildContext c, String path) async {
  try {
    final url = '${Api.base}$path${path.contains('?') ? '&' : '?'}token=${Api.token}';
    final res = await http.get(Uri.parse(url));
    if (res.statusCode != 200) throw ApiError(I18n.t('Document not available'));
    await Printing.layoutPdf(onLayout: (f) async => res.bodyBytes, name: path.split('/').last);
  } catch (e) {
    if (c.mounted) toast(c, '$e', error: true);
  }
}

String _d(Object? v) => v == null ? '—' : v.toString();

// ============================ vaccination register ============================
class VaccinationCard extends StatefulWidget {
  const VaccinationCard({super.key, required this.patientId, this.canWrite = true});
  final int patientId;
  final bool canWrite;
  @override
  State<VaccinationCard> createState() => _VaccinationCardState();
}

class _VaccinationCardState extends State<VaccinationCard> {
  Map? s;
  bool loading = true;
  String? err;

  @override
  void initState() { super.initState(); load(); }

  Future<void> load() async {
    setState(() => loading = true);
    try {
      final r = Map.from(await Api.get('/api/clinical/vaccines/schedule', {'patient_id': '${widget.patientId}'}));
      if (mounted) setState(() { s = r; loading = false; });
    } on ApiError catch (e) {
      if (mounted) setState(() { err = e.message; loading = false; });
    }
  }

  Color _col(String? st) => st == 'given' ? T.green : st == 'overdue' ? T.red : st == 'due' ? T.amber : T.muted;

  Future<void> _record(Map row) async {
    final batch = TextEditingController();
    final site = TextEditingController();
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (c) => Padding(
        padding: EdgeInsets.fromLTRB(20, 18, 20, MediaQuery.of(c).viewInsets.bottom + 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SheetHead(title: I18n.t('Record a dose'), sub: '${row['name']} • ${row['dose']}'),
          const SizedBox(height: 12),
          Field(label: I18n.t('Batch number'), child: TextField(controller: batch, decoration: const InputDecoration(hintText: 'B-2026-14'))),
          Field(label: I18n.t('Site'), child: TextField(controller: site, decoration: const InputDecoration(hintText: 'Left thigh'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(I18n.t('Save dose'))),
        ]),
      ),
    );
    if (ok != true) return;
    try {
      await Api.post('/api/clinical/vaccines', {'patient_id': widget.patientId, 'vaccine_key': row['key'], 'batch_no': batch.text, 'site': site.text});
      await load();
      if (mounted) toast(context, I18n.t('Dose recorded'));
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (loading) return const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator()));
    if (err != null) return Surface(child: Blank(title: I18n.t('Vaccination register'), body: err, icon: Icons.error_outline_rounded));
    if (s!['not_applicable'] == true) {
      return Surface(
        title: I18n.t('Vaccination register'),
        sub: I18n.t('Childhood immunisation schedule'),
        child: Blank(
          title: I18n.t('Not applicable at this age'),
          body: I18n.t('The routine childhood schedule covers 0 to 16 years. For adults, record Td, HPV, influenza or other doses in the visit notes.'),
          icon: Icons.vaccines_outlined,
        ),
      );
    }
    if (s!['needs_dob'] == true) {
      return Surface(
        title: I18n.t('Vaccination register'),
        sub: I18n.t('Date of birth is needed to work out which doses are due.'),
        child: Blank(title: I18n.t('No date of birth'), body: I18n.t('Ask reception to add the date of birth, then the whole schedule appears here.'), icon: Icons.cake_outlined),
      );
    }
    final rows = List.from(s!['rows'] ?? []);
    final counts = Map.from(s!['counts'] ?? {});
    final next = s!['next'] == null ? null : Map.from(s!['next']);
    final due = rows.where((r) => r['status'] == 'overdue' || r['status'] == 'due').toList();
    return Surface(
      title: I18n.t('Vaccination register'),
      sub: '${counts['given'] ?? 0} ${I18n.t('given')} • ${counts['overdue'] ?? 0} ${I18n.t('overdue')} • ${counts['due'] ?? 0} ${I18n.t('due now')}',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (next != null)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: T.amberSoft, borderRadius: BorderRadius.circular(12)),
            child: Row(children: [
              const Icon(Icons.vaccines_outlined, color: T.amber, size: 20),
              const SizedBox(width: 10),
              Expanded(child: Text('${I18n.t('Next')}: ${next['name']} • ${next['due_date']}', style: const TextStyle(fontWeight: FontWeight.w800, color: T.ink, fontSize: 12.5))),
            ]),
          ),
        const SizedBox(height: 10),
        for (final r in (due.isEmpty ? rows.take(6) : due.take(12)))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(children: [
              Icon(r['status'] == 'given' ? Icons.check_circle_rounded : r['status'] == 'overdue' ? Icons.error_rounded : Icons.schedule_rounded, size: 17, color: _col(r['status'] as String?)),
              const SizedBox(width: 9),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${r['name']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: T.ink)),
                Text('${r['dose']} • ${r['status'] == 'given' ? I18n.t('given on') + ' ' + _d(r['given_on']) : I18n.t('due') + ' ' + _d(r['due_date'])}', style: Tx.tiny),
              ])),
              Tag((r['status'] ?? '').toString().toUpperCase(), color: _col(r['status'] as String?), dot: true),
              if (widget.canWrite && r['status'] != 'given')
                IconButton(onPressed: () => _record(Map.from(r)), icon: const Icon(Icons.add_circle_outline_rounded, size: 19), tooltip: I18n.t('Record')),
            ]),
          ),
      ]),
    );
  }
}

// ================================ growth chart ================================
class GrowthCard extends StatefulWidget {
  const GrowthCard({super.key, required this.patientId});
  final int patientId;
  @override
  State<GrowthCard> createState() => _GrowthCardState();
}

class _GrowthCardState extends State<GrowthCard> {
  Map? g;
  bool loading = true;

  @override
  void initState() { super.initState(); load(); }

  Future<void> load() async {
    try {
      final r = Map.from(await Api.get('/api/clinical/growth', {'patient_id': '${widget.patientId}'}));
      if (mounted) setState(() { g = r; loading = false; });
    } on ApiError {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (loading) return const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator()));
    final pts = List.from(g?['points'] ?? []).where((p) => p['weight'] != null).toList();
    if (pts.isEmpty) {
      return Surface(
        title: I18n.t('Growth chart'),
        sub: I18n.t('Weight and height against the WHO reference'),
        child: Blank(title: I18n.t('No growth readings yet'), body: I18n.t('Record weight and height in Triage and the percentile curve appears here.'), icon: Icons.show_chart_rounded),
      );
    }
    final spots = <FlSpot>[];
    for (var i = 0; i < pts.length; i++) {
      final m = pts[i]['months'];
      spots.add(FlSpot(m is num ? m.toDouble() : i.toDouble(), (pts[i]['weight'] as num).toDouble()));
    }
    final last = Map.from(pts.last);
    final pct = last['wfa'] is Map ? (Map.from(last['wfa'])['pct'] as num?) : null;
    final color = pct == null ? T.brand : pct < 3 ? T.red : pct < 15 ? T.amber : T.green;
    return Surface(
      title: I18n.t('Growth chart'),
      sub: pct == null ? I18n.t('Weight over time') : '${I18n.t('Latest weight')} ${last['weight']} kg • ${pct.toStringAsFixed(1)}${I18n.t('th percentile')}',
      child: SizedBox(
        height: 190,
        child: LineChart(LineChartData(
          gridData: const FlGridData(show: true, drawVerticalLine: false),
          titlesData: FlTitlesData(
            topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            leftTitles: const AxisTitles(sideTitles: SideTitles(showTitles: true, reservedSize: 34)),
            bottomTitles: AxisTitles(sideTitles: SideTitles(showTitles: true, reservedSize: 22, getTitlesWidget: (v, m) => Text('${v.toInt()}m', style: const TextStyle(fontSize: 9, color: T.muted)))),
          ),
          borderData: FlBorderData(show: false),
          lineBarsData: [
            LineChartBarData(spots: spots, isCurved: true, color: color, barWidth: 3, dotData: const FlDotData(show: true), belowBarData: BarAreaData(show: true, color: color.withValues(alpha: .12))),
          ],
        )),
      ),
    );
  }
}

// =============================== problem list =================================
class ProblemListCard extends StatefulWidget {
  const ProblemListCard({super.key, required this.patientId, this.canWrite = true});
  final int patientId;
  final bool canWrite;
  @override
  State<ProblemListCard> createState() => _ProblemListCardState();
}

class _ProblemListCardState extends State<ProblemListCard> {
  List rows = [];
  bool loading = true;

  @override
  void initState() { super.initState(); load(); }

  Future<void> load() async {
    try {
      final r = await Api.get('/api/clinical/problems', {'patient_id': '${widget.patientId}'});
      if (mounted) setState(() { rows = List.from(r); loading = false; });
    } on ApiError {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _add() async {
    final title = TextEditingController();
    final code = TextEditingController();
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (c) => Padding(
        padding: EdgeInsets.fromLTRB(20, 18, 20, MediaQuery.of(c).viewInsets.bottom + 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SheetHead(title: I18n.t('Add to problem list'), sub: I18n.t('Active diagnoses travel with the patient')),
          const SizedBox(height: 12),
          Field(label: I18n.t('Problem'), child: TextField(controller: title, decoration: const InputDecoration(hintText: 'Type 2 diabetes'))),
          Field(label: 'ICD-10', child: TextField(controller: code, decoration: const InputDecoration(hintText: 'E11.9'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(I18n.t('Add problem'))),
        ]),
      ),
    );
    if (ok != true || title.text.trim().isEmpty) return;
    try {
      await Api.post('/api/clinical/problems', {'patient_id': widget.patientId, 'title': title.text.trim(), 'code': code.text.trim()});
      await load();
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (loading) return const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator()));
    final active = rows.where((r) => r['status'] == 'active').toList();
    return Surface(
      title: I18n.t('Problem list'),
      sub: '${active.length} ${I18n.t('active')}',
      action: widget.canWrite ? OutlinedButton.icon(onPressed: _add, icon: const Icon(Icons.add_rounded, size: 16), label: Text(I18n.t('Add'))) : null,
      child: rows.isEmpty
          ? Blank(title: I18n.t('No problems recorded'), body: I18n.t('Add diabetes, hypertension or any long-term condition once and it stays on the chart.'), icon: Icons.list_alt_rounded)
          : Column(children: [
              for (final r in rows)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(children: [
                    Icon(r['status'] == 'active' ? Icons.radio_button_checked : Icons.check_circle_outline_rounded, size: 16, color: r['status'] == 'active' ? T.heart : T.green),
                    const SizedBox(width: 9),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${r['title']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: T.ink)),
                      Text('${_d(r['code'])} • ${I18n.t('since')} ${_d(r['since'])}', style: Tx.tiny),
                    ])),
                    if (widget.canWrite && r['status'] == 'active')
                      TextButton(onPressed: () async { await Api.put('/api/clinical/problems/${r['id']}', {'status': 'resolved'}); await load(); }, child: Text(I18n.t('Resolve'))),
                  ]),
                ),
            ]),
    );
  }
}

// ============================ dose calculator sheet ===========================
Future<void> showDoseCalculator(BuildContext c, {num? weight}) async {
  final drugs = List.from(await Api.get('/api/drugs'));
  final w = TextEditingController(text: weight == null ? '' : '$weight');
  final pk = TextEditingController(text: '15');
  Map? picked;
  Map? out;
  await showModalBottomSheet(
    context: c,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
    builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
      Future<void> calc() async {
        if (picked == null) return;
        final r = Map.from(await Api.get('/api/clinical/dose', {'drug_id': '${picked!['id']}', 'weight': w.text, 'per_kg': pk.text}));
        set(() => out = r);
      }
      return Padding(
        padding: EdgeInsets.fromLTRB(20, 18, 20, MediaQuery.of(ctx).viewInsets.bottom + 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SheetHead(title: I18n.t('Dose calculator'), sub: I18n.t('mg/kg se syrup ka ml')),
          const SizedBox(height: 12),
          Field(label: I18n.t('Medicine'), child: DropdownButtonFormField<Map>(
            initialValue: picked,
            isExpanded: true,
            hint: Text(I18n.t('Choose a medicine')),
            items: [for (final d in drugs.take(120)) DropdownMenuItem(value: Map.from(d), child: Text('${d['name']} ${d['strength'] ?? ''}', overflow: TextOverflow.ellipsis))],
            onChanged: (v) => set(() => picked = v),
          )),
          Row(children: [
            Expanded(child: Field(label: I18n.t('Weight (kg)'), child: TextField(controller: w, keyboardType: TextInputType.number))),
            const SizedBox(width: 10),
            Expanded(child: Field(label: I18n.t('mg per kg per dose'), child: TextField(controller: pk, keyboardType: TextInputType.number))),
          ]),
          FilledButton(onPressed: calc, child: Text(I18n.t('Calculate'))),
          if (out != null) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: T.brandSofter, borderRadius: BorderRadius.circular(14)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${out!['given_mg']} mg ${I18n.t('per dose')}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: T.ink)),
                if (out!['amount'] != null) Text('${out!['amount']} ${out!['unit']}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: T.brand)),
                if (out!['note'] != null) Text('${out!['note']}', style: Tx.tiny),
                if (out!['capped'] == true) Text(I18n.t('Capped at the maximum adult dose'), style: Tx.tiny.copyWith(color: T.amber)),
              ]),
            ),
          ],
        ]),
      );
    }),
  );
}
