import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import '../core.dart';
import '../design.dart';
import 'rx.dart';
import 'clinical_cards.dart';
import 'trends.dart';
import 'live.dart';
import '../i18n.dart';
import 'records9.dart';
import 'patient_cards5.dart';
import 'wave5.dart' show MarSheetCard;

/// Patient 360° — one screen that answers "who is this patient, what happened
/// to them, what are they on, and what do we owe or are owed".
class Patient360 extends StatefulWidget {
  final int patientId;
  final Map? seed; // optional patient row already loaded by the caller
  final bool openVisit; // doctor flow: open the consult for today's appointment
  const Patient360({super.key, required this.patientId, this.seed, this.openVisit = false});
  @override
  State<Patient360> createState() => _Patient360State();
}

class _Patient360State extends State<Patient360> {
  Map? d;
  List invoices = [];
  String? err;
  int tab = 0;
  int metric = 0;
  bool _loading = true;

  static const _tabs = ['Overview', 'History', 'Vitals', 'Prescriptions', 'Reports', 'Bills', 'Clinical'];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final t = Map.from(await Api.get('/api/patients/${widget.patientId}/timeline'));
      try {
        final inv = await Api.get('/api/invoices', {'patient_id': '${widget.patientId}'});
        invoices = List.from(inv);
      } on ApiError {
        invoices = [];
      }
      if (mounted) setState(() { d = t; _loading = false; });
    } on ApiError catch (e) {
      if (mounted) setState(() { err = e.message; _loading = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (err != null) {
      return Center(child: Blank(title: I18n.t('Could not open this patient'), body: err, icon: Icons.error_outline_rounded, action: FilledButton(onPressed: _load, child: Text(I18n.t('Try again')))));
    }
    final p = Map.from(d!['patient'] ?? widget.seed ?? {});
    final visits = List.from(d!['visits'] ?? []);
    final vitals = List.from(d!['vitals'] ?? []);
    final labs = List.from(d!['labs'] ?? []);
    final meds = List.from(d!['active_medications'] ?? []);
    final docs = List.from(d!['documents'] ?? []);
    final ecgs = List.from(d!['ecgs'] ?? []);
    final allergies = List.from(p['allergies_list'] ?? []);

    final outstanding = invoices.fold<double>(0, (a, i) => a + ((i['total'] as num? ?? 0) - (i['paid'] as num? ?? 0)));
    final latest = vitals.isEmpty ? null : Map.from(vitals.last);

    return PageScroll(children: [
      _header(p, allergies, visits, outstanding),
      const SizedBox(height: 16),
      PatientCaptures(patientId: widget.patientId),
      PatientCodeBar(patientId: widget.patientId, patient: p),
      const SizedBox(height: 16),
      SegTabs(items: [for (final t in _tabs) I18n.t(t)], index: tab, onChanged: (i) => setState(() => tab = i)),
      const SizedBox(height: 16),
      AnimatedSwitcher(
        duration: const Duration(milliseconds: 220),
        child: KeyedSubtree(
          key: ValueKey(tab),
          child: switch (tab) {
            0 => _overview(p, visits, vitals, labs, meds, latest, outstanding),
            1 => _history(visits, vitals, labs, allergies),
            2 => _vitals(vitals),
            3 => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  PrescriptionsPanel(patientId: widget.patientId),
                  const SizedBox(height: 14),
                  _prescriptions(visits, meds),
                ]),
            4 => _reports(labs, docs, ecgs),
            5 => _bills(invoices, outstanding),
            _ => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  PatientEwsCard(patientId: widget.patientId),
                  const SizedBox(height: 14),
                  PatientTrendsCard(patientId: widget.patientId),
                  const SizedBox(height: 14),
                  PapersCard(patientId: widget.patientId, visitId: visits.isEmpty ? null : (visits.first['id'] as int?)),
                  const SizedBox(height: 14),
                  ConsentCard(patientId: widget.patientId),
                  const SizedBox(height: 14),
                  AncCard(patientId: widget.patientId),
                  const SizedBox(height: 14),
                  CarePlanCard(patientId: widget.patientId),
                  const SizedBox(height: 14),
                  MarSheetCard(patientId: widget.patientId),
                  const SizedBox(height: 14),
                  VaccinationCard(patientId: widget.patientId),
                  const SizedBox(height: 14),
                  GrowthCard(patientId: widget.patientId),
                  const SizedBox(height: 14),
                  ProblemListCard(patientId: widget.patientId),
                ]),
          },
        ),
      ),
    ]);
  }

  // ---------------- header ----------------
  Widget _header(Map p, List allergies, List visits, double outstanding) {
    final name = '${p['name'] ?? 'Patient'}';
    final meta = [
      if (p['age'] != null) '${p['age']} ${I18n.t('yrs')}',
      if ((p['gender'] ?? '').toString().isNotEmpty) '${p['gender']}',
      if ((p['blood_group'] ?? '').toString().isNotEmpty) '${p['blood_group']}',
    ].join(' • ');
    return Container(
      decoration: BoxDecoration(gradient: T.gradDeep, borderRadius: BorderRadius.circular(T.rXl), boxShadow: T.lift),
      padding: const EdgeInsets.all(22),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Avatar(name, size: 66, ring: false),
          const SizedBox(width: 16),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Flexible(child: Text(name, style: const TextStyle(color: Colors.white, fontSize: 25, fontWeight: FontWeight.w900, letterSpacing: -.6), maxLines: 1, overflow: TextOverflow.ellipsis)),
                const SizedBox(width: 10),
                if (p['abha_verified'] == 1) _glassTag('ABHA', Icons.verified_rounded),
              ]),
              const SizedBox(height: 5),
              Wrap(spacing: 8, runSpacing: 6, children: [
                _glassTag('${p['uhid'] ?? ''}', Icons.badge_outlined),
                if (meta.isNotEmpty) _glassTag(meta, Icons.person_outline_rounded),
                if ((p['phone'] ?? '').toString().isNotEmpty) _glassTag('${p['phone']}', Icons.call_outlined),
              ]),
            ]),
          ),
          IconButton(onPressed: _load, icon: const Icon(Icons.refresh_rounded, color: Colors.white70)),
        ]),
        if (allergies.isNotEmpty) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
            decoration: BoxDecoration(color: const Color(0xFFFFE9E7), borderRadius: BorderRadius.circular(12)),
            child: Row(children: [
              const Icon(Icons.warning_amber_rounded, color: Color(0xFFB3261E), size: 19),
              const SizedBox(width: 8),
              Expanded(child: Text('${I18n.t('Allergy')}: ${allergies.join(', ')}', style: const TextStyle(color: Color(0xFFB3261E), fontWeight: FontWeight.w800, fontSize: 12.5))),
            ]),
          ),
        ],
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.symmetric(vertical: 13),
          decoration: BoxDecoration(color: Colors.white.withValues(alpha: .10), borderRadius: BorderRadius.circular(16)),
          child: Row(children: [
            _heroStat('${visits.length}', I18n.t('Visits')),
            _heroDivider(),
            _heroStat('${invoices.length}', I18n.t('Bills')),
            _heroDivider(),
            _heroStat(outstanding <= 0 ? I18n.t('Nil') : inr(outstanding), I18n.t('Due'), danger: outstanding > 0),
          ]),
        ),
      ]),
    );
  }

  Widget _glassTag(String text, IconData icon) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: .16), borderRadius: BorderRadius.circular(30)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 12.5, color: Colors.white.withValues(alpha: .85)),
          const SizedBox(width: 5),
          Text(text, style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w700)),
        ]),
      );

  Widget _heroStat(String value, String label, {bool danger = false}) => Expanded(
        child: Column(children: [
          Text(value, style: TextStyle(color: danger ? const Color(0xFFFFC9C4) : Colors.white, fontSize: 19, fontWeight: FontWeight.w900, letterSpacing: -.4)),
          const SizedBox(height: 2),
          Text(label.toUpperCase(), style: TextStyle(color: Colors.white.withValues(alpha: .62), fontSize: 9.5, fontWeight: FontWeight.w800, letterSpacing: .8)),
        ]),
      );

  Widget _heroDivider() => Container(width: 1, height: 28, color: Colors.white.withValues(alpha: .16));

  // ---------------- overview ----------------
  Widget _overview(Map p, List visits, List vitals, List labs, List meds, Map? latest, double outstanding) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _vitalStrip(latest),
      const SizedBox(height: 14),
      LayoutBuilder(builder: (c, box) {
        final wide = box.maxWidth > 900;
        final left = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Surface(
            title: I18n.t('Clinical summary'),
            sub: I18n.t('The case so far'),
            action: Tag('${visits.length} ${I18n.t('visits')}', color: T.brand),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _summaryRow(I18n.t('Chronic conditions'), (p['chronic'] ?? '').toString().isEmpty ? I18n.t('None recorded') : '${p['chronic']}', Icons.favorite_border_rounded, T.red),
              const SizedBox(height: 10),
              _summaryRow(I18n.t('Allergies'), (p['allergies_list'] as List?)?.isEmpty ?? true ? I18n.t('None known') : '${(p['allergies_list'] as List).join(', ')}', Icons.warning_amber_rounded, T.amber),
              const SizedBox(height: 10),
              _summaryRow(I18n.t('Active medicines'), meds.isEmpty ? I18n.t('None') : '${meds.length} ${I18n.t('on the current list')}', Icons.medication_outlined, T.violet),
              const SizedBox(height: 10),
              _summaryRow(I18n.t('Last visit'), visits.isEmpty ? I18n.t('First visit pending') : '${_date(visits.first['created_at'])} • ${visits.first['doctor_name'] ?? ''}', Icons.event_available_outlined, T.cyan),
              if (visits.isNotEmpty && (visits.first['diagnosis'] ?? '').toString().isNotEmpty) ...[
                const SizedBox(height: 14),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(13),
                  decoration: BoxDecoration(color: T.brandSofter, borderRadius: BorderRadius.circular(T.r), border: Border.all(color: T.line)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(I18n.t('LAST DIAGNOSIS').toUpperCase(), style: Tx.label),
                    const SizedBox(height: 4),
                    Text('${visits.first['diagnosis']}', style: Tx.h3),
                    if ((visits.first['icd10'] ?? '').toString().isNotEmpty) Text('ICD-10 ${visits.first['icd10']}', style: Tx.tiny),
                  ]),
                ),
              ],
            ]),
          ),
          const SizedBox(height: 14),
          Surface(
            title: I18n.t('Recent activity'),
            action: TextButton(onPressed: () => setState(() => tab = 1), child: Text(I18n.t('See all'))),
            child: Timeline(
              dense: true,
              rows: [
                for (final v in visits.take(3))
                  TimelineRow(
                    title: '${I18n.t('Consultation')} • ${v['doctor_name'] ?? ''}',
                    sub: (v['diagnosis'] ?? v['notes'] ?? I18n.t('Visit recorded')).toString(),
                    meta: _date(v['created_at']),
                    icon: Icons.medical_services_outlined,
                    color: T.brand,
                  ),
                for (final l in labs.take(2))
                  TimelineRow(
                    title: '${l['test_name'] ?? I18n.t('Lab test')}',
                    sub: '${l['status'] ?? ''}',
                    meta: _date(l['created_at']),
                    icon: Icons.biotech_outlined,
                    color: T.violet,
                  ),
              ],
            ),
          ),
        ]);
        final right = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Surface(
            title: I18n.t('Care team'),
            child: Column(children: [
              RowTile(leading: Avatar('${visits.isEmpty ? 'Dr' : visits.first['doctor_name'] ?? 'Doctor'}', size: 38, color: T.brand), title: '${visits.isEmpty ? I18n.t('Unassigned') : visits.first['doctor_name']}', sub: I18n.t('Primary doctor')),
              const Divider(height: 18, color: T.line),
              RowTile(leading: const IconChip(Icons.phone_in_talk_outlined, color: T.green), title: '${p['phone'] ?? '—'}', sub: I18n.t('Patient contact')),
              if ((p['address'] ?? '').toString().isNotEmpty) ...[
                const Divider(height: 18, color: T.line),
                RowTile(leading: const IconChip(Icons.location_on_outlined, color: T.cyan), title: '${p['address']}', sub: I18n.t('Address')),
              ],
            ]),
          ),
          const SizedBox(height: 14),
          Surface(
            title: I18n.t('Money'),
            child: Column(children: [
              Row(children: [
                Expanded(child: KV(I18n.t('Billed'), inr(invoices.fold<double>(0, (a, i) => a + (i['total'] as num? ?? 0))))),
                Expanded(child: KV(I18n.t('Due'), inr(outstanding), valueColor: outstanding > 0 ? T.red : T.green)),
              ]),
              const SizedBox(height: 12),
              Meter(label: I18n.t('Collected'), value: inr(invoices.fold<double>(0, (a, i) => a + (i['paid'] as num? ?? 0))), pct: invoices.isEmpty ? 0 : 1 - (outstanding / invoices.fold<double>(0.0001, (a, i) => a + (i['total'] as num? ?? 0))), color: T.green),
            ]),
          ),
          const SizedBox(height: 14),
          Surface(
            title: I18n.t('Quick actions'),
            child: Column(children: [
              _action(Icons.event_available_outlined, I18n.t('Book a follow-up'), T.brand),
              _action(Icons.receipt_long_outlined, I18n.t('Open bills'), T.amber, onTap: () => setState(() => tab = 5)),
              _action(Icons.folder_special_outlined, I18n.t('Reports and documents'), T.violet, onTap: () => setState(() => tab = 4)),
            ]),
          ),
        ]);
        if (!wide) return Column(children: [left, const SizedBox(height: 14), right]);
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(flex: 3, child: left),
          const SizedBox(width: 14),
          Expanded(flex: 2, child: right),
        ]);
      }),
    ]);
  }

  Widget _action(IconData icon, String label, Color color, {VoidCallback? onTap}) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(T.r),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 9),
          child: Row(children: [
            IconChip(icon, color: color, size: 34),
            const SizedBox(width: 11),
            Expanded(child: Text(label, style: Tx.h3)),
            const Icon(Icons.chevron_right_rounded, size: 18, color: T.faint),
          ]),
        ),
      );

  Widget _summaryRow(String label, String value, IconData icon, Color color) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 17, color: color),
        const SizedBox(width: 9),
        SizedBox(width: 116, child: Text(label, style: Tx.small.copyWith(fontWeight: FontWeight.w600))),
        Expanded(child: Text(value, style: Tx.h3.copyWith(fontSize: 13.5))),
      ]);

  Widget _vitalStrip(Map? v) {
    Widget cell(String label, String value, String unit, IconData icon, Color color) => Expanded(
          child: Container(
            padding: const EdgeInsets.all(13),
            decoration: T.card(radius: T.r),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(icon, size: 14, color: color),
                const SizedBox(width: 5),
                Expanded(child: Text(label.toUpperCase(), style: Tx.label.copyWith(fontSize: 9.5), maxLines: 1, overflow: TextOverflow.ellipsis)),
              ]),
              const SizedBox(height: 8),
              Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(value, style: Tx.num.copyWith(fontSize: 20)),
                const SizedBox(width: 3),
                Padding(padding: const EdgeInsets.only(bottom: 3), child: Text(unit, style: Tx.tiny.copyWith(fontSize: 10))),
              ]),
            ]),
          ),
        );
    final sys = v?['bp_sys'], dia = v?['bp_dia'];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Text(I18n.t('Latest vitals').toUpperCase(), style: Tx.label),
        const SizedBox(width: 8),
        if (v != null) Text('${_date(v['created_at'])} • ${v['source'] ?? 'manual'}', style: Tx.tiny),
        const Spacer(),
        if (v == null) Tag(I18n.t('No readings yet'), color: T.amber, icon: Icons.sensors_off_rounded),
      ]),
      const SizedBox(height: 8),
      Row(children: [
        cell('BP', sys == null ? '—' : '$sys/${dia ?? '-'}', 'mmHg', Icons.monitor_heart_outlined, T.red),
        const SizedBox(width: 10),
        cell('Pulse', '${v?['pulse'] ?? '—'}', 'bpm', Icons.favorite_border_rounded, T.violet),
        const SizedBox(width: 10),
        cell('SpO2', '${v?['spo2'] ?? '—'}', '%', Icons.air_rounded, T.cyan),
        const SizedBox(width: 10),
        cell('Temp', '${v?['temp'] ?? '—'}', '°F', Icons.thermostat_outlined, T.amber),
        const SizedBox(width: 10),
        cell('Weight', '${v?['weight'] ?? '—'}', 'kg', Icons.monitor_weight_outlined, T.green),
      ]),
    ]);
  }

  // ---------------- history ----------------
  Widget _history(List visits, List vitals, List labs, List allergies) {
    if (visits.isEmpty) {
      return Surface(child: Blank(title: I18n.t('No visits yet'), body: I18n.t('The first consultation will start this patient file.'), icon: Icons.timeline_rounded));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final v in visits)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Surface(
            padding: EdgeInsets.zero,
            child: Theme(
              data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                tilePadding: const EdgeInsets.fromLTRB(18, 8, 12, 8),
                childrenPadding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
                leading: IconChip(Icons.medical_services_outlined, color: v['status'] == 'completed' ? T.brand : T.amber, size: 42),
                title: Row(children: [
                  Expanded(child: Text('${v['diagnosis'] ?? I18n.t('Consultation')}', style: Tx.h3, maxLines: 1, overflow: TextOverflow.ellipsis)),
                  Tag('${v['status'] ?? ''}', color: v['status'] == 'completed' ? T.green : T.amber, dot: true),
                ]),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text('${_date(v['created_at'])} • ${v['doctor_name'] ?? ''}${(v['icd10'] ?? '').toString().isEmpty ? '' : ' • ICD-10 ${v['icd10']}'}', style: Tx.tiny),
                ),
                children: [
                  _caseBlock(v, allergies),
                ],
              ),
            ),
          ),
        ),
    ]);
  }

  Widget _caseBlock(Map v, List allergies) {
    final items = List.from((v['prescription']?['items'] as List?) ?? []);
    final exam = Map.from(v['exam'] ?? {});
    Widget line(String label, String value) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 120, child: Text(label.toUpperCase(), style: Tx.label.copyWith(fontSize: 9.5))),
            Expanded(child: Text(value, style: Tx.body.copyWith(color: T.ink))),
          ]),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Divider(height: 20, color: T.line),
      if (exam.isNotEmpty) ...[
        Text(I18n.t('Examination').toUpperCase(), style: Tx.label),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final e in exam.entries) Tag('${e.key}: ${e.value}', color: T.cyan),
        ]),
        const SizedBox(height: 14),
      ],
      if ((v['notes'] ?? '').toString().isNotEmpty) line(I18n.t('Notes'), '${v['notes']}'),
      if ((v['advice'] ?? '').toString().isNotEmpty) line(I18n.t('Advice'), '${v['advice']}'),
      if ((v['follow_up_date'] ?? '').toString().isNotEmpty) line(I18n.t('Follow-up'), '${v['follow_up_date']}'),
      if (items.isNotEmpty) ...[
        const SizedBox(height: 6),
        Text(I18n.t('Prescription').toUpperCase(), style: Tx.label),
        const SizedBox(height: 8),
        Container(
          decoration: BoxDecoration(border: Border.all(color: T.line), borderRadius: BorderRadius.circular(T.r)),
          child: Column(children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: const BoxDecoration(color: T.brandSofter, borderRadius: BorderRadius.vertical(top: Radius.circular(T.r))),
              child: Row(children: [
                Expanded(flex: 3, child: Text(I18n.t('Medicine').toUpperCase(), style: Tx.label)),
                Expanded(child: Text(I18n.t('Dose').toUpperCase(), style: Tx.label)),
                Expanded(child: Text(I18n.t('Days').toUpperCase(), style: Tx.label)),
                Expanded(flex: 2, child: Text(I18n.t('Timing').toUpperCase(), style: Tx.label)),
              ]),
            ),
            for (var i = 0; i < items.length; i++)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(color: i.isEven ? Colors.white : T.brandSofter.withValues(alpha: .35), borderRadius: i == items.length - 1 ? const BorderRadius.vertical(bottom: Radius.circular(T.r)) : null),
                child: Row(children: [
                  Expanded(flex: 3, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${items[i]['name'] ?? ''}', style: Tx.h3.copyWith(fontSize: 13)),
                    Text('${items[i]['strength'] ?? ''} ${items[i]['form'] ?? ''}', style: Tx.tiny),
                  ])),
                  Expanded(child: Text('${items[i]['dosage'] ?? ''}', style: Tx.body)),
                  Expanded(child: Text('${items[i]['days'] ?? ''}', style: Tx.body)),
                  Expanded(flex: 2, child: Text('${items[i]['timing'] ?? ''}', style: Tx.small)),
                ]),
              ),
          ]),
        ),
      ],
      if (allergies.isNotEmpty) ...[
        const SizedBox(height: 12),
        Banner2(text: '${I18n.t('Allergy')}: ${allergies.join(', ')} — ${I18n.t('check before prescribing')}', icon: Icons.warning_amber_rounded, color: T.red),
      ],
    ]);
  }

  // ---------------- vitals ----------------
  Widget _vitals(List vitals) {
    if (vitals.length < 2) {
      return Surface(child: Blank(title: I18n.t('Not enough readings'), body: I18n.t('Triage or a connected machine will add vitals here.'), icon: Icons.show_chart_rounded));
    }
    const metrics = [
      ['Systolic BP', 'mmHg', 90.0, 130.0],
      ['Diastolic BP', 'mmHg', 60.0, 85.0],
      ['Pulse', 'bpm', 60.0, 100.0],
      ['SpO2', '%', 95.0, 100.0],
      ['Temperature', '°F', 97.0, 99.0],
      ['Weight', 'kg', 40.0, 90.0],
      ['Glucose', 'mg/dL', 70.0, 140.0],
    ];
    double? val(Map v, int i) {
      final x = switch (i) { 0 => v['bp_sys'], 1 => v['bp_dia'], 2 => v['pulse'], 3 => v['spo2'], 4 => v['temp'], 5 => v['weight'], _ => v['glucose'] };
      return x is num ? x.toDouble() : null;
    }

    final spots = <FlSpot>[];
    for (var i = 0; i < vitals.length; i++) {
      final v = val(Map.from(vitals[i]), metric);
      if (v != null) spots.add(FlSpot(spots.length.toDouble(), v));
    }
    final color = [T.red, T.amber, T.violet, T.cyan, T.amber, T.green, T.violet][metric];

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Surface(
        title: '${I18n.t(metrics[metric][0] as String)} ${I18n.t('trend')}',
        sub: '${spots.length} ${I18n.t('readings')} • ${I18n.t('green band is the healthy range')}',
        action: Tag(metrics[metric][1] as String, color: color),
        child: Column(children: [
          Wrap(spacing: 6, runSpacing: 8, children: [
            for (var i = 0; i < metrics.length; i++)
              GestureDetector(
                onTap: () => setState(() => metric = i),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                  decoration: BoxDecoration(
                    color: metric == i ? T.brand : Colors.white,
                    borderRadius: BorderRadius.circular(30),
                    border: Border.all(color: metric == i ? T.brand : T.line),
                  ),
                  child: Text(I18n.t(metrics[i][0] as String), style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: metric == i ? Colors.white : T.ink2)),
                ),
              ),
          ]),
          const SizedBox(height: 14),
          VitalsChart(spots: spots, color: color, bandLow: metrics[metric][2] as double, bandHigh: metrics[metric][3] as double, unit: ' ${metrics[metric][1]}', height: 210),
        ]),
      ),
      const SizedBox(height: 14),
      Surface(
        title: I18n.t('Reading log'),
        padding: const EdgeInsets.all(10),
        child: Column(children: [
          for (final v0 in vitals.reversed.take(14))
            Builder(builder: (c) {
              final v = Map.from(v0);
              return RowTile(
                leading: const IconChip(Icons.monitor_heart_outlined, color: T.cyan, size: 34),
                title: 'BP ${v['bp_sys'] ?? '—'}/${v['bp_dia'] ?? '—'} • ${v['pulse'] ?? '—'} bpm • SpO2 ${v['spo2'] ?? '—'}%',
                sub: '${_date(v['created_at'])} • ${v['source'] ?? 'manual'}${v['temp'] == null ? '' : ' • ${v['temp']}°F'}${v['weight'] == null ? '' : ' • ${v['weight']} kg'}',
                trailing: (v['source'] == 'device' || v['device_id'] != null) ? Tag(I18n.t('Machine'), color: T.violet, icon: Icons.sensors_rounded) : null,
              );
            }),
        ]),
      ),
    ]);
  }

  // ---------------- prescriptions ----------------
  Widget _prescriptions(List visits, List meds) {
    final rows = <Map>[];
    for (final v in visits) {
      final items = List.from((v['prescription']?['items'] as List?) ?? []);
      for (final it in items) {
        rows.add({...Map.from(it), 'date': v['created_at'], 'doctor': v['doctor_name'], 'visit_id': v['id']});
      }
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Surface(
        title: I18n.t('Medication history'),
        sub: '${rows.length} ${I18n.t('medicines prescribed across')} ${visits.length} ${I18n.t('visits')}',
        child: rows.isEmpty
            ? Blank(title: I18n.t('No prescriptions yet'), icon: Icons.medication_outlined)
            : Column(children: [
                for (final r in rows)
                  RowTile(
                    leading: const IconChip(Icons.medication_outlined, color: T.violet, size: 38),
                    title: '${r['name']} ${r['strength'] ?? ''}',
                    sub: '${r['dosage'] ?? ''} • ${r['days'] ?? ''} ${I18n.t('days')} • ${r['timing'] ?? ''}',
                    trailing: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                      Text(_date(r['date']), style: Tx.tiny),
                      Text('${r['doctor'] ?? ''}', style: Tx.tiny.copyWith(color: T.faint)),
                    ]),
                  ),
              ]),
      ),
      const SizedBox(height: 14),
      Surface(
        title: I18n.t('Currently on'),
        sub: I18n.t('From the last three visits'),
        child: meds.isEmpty
            ? Blank(title: I18n.t('Nothing active'), icon: Icons.check_circle_outline_rounded)
            : Wrap(spacing: 8, runSpacing: 8, children: [
                for (final m in meds) Tag('${m['name']} • ${m['dosage'] ?? ''}', color: T.brand),
              ]),
      ),
    ]);
  }

  // ---------------- reports ----------------
  Widget _reports(List labs, List docs, List ecgs) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Surface(
        title: I18n.t('Lab reports'),
        sub: '${labs.length} ${I18n.t('orders')}',
        child: labs.isEmpty
            ? Blank(title: I18n.t('No lab orders'), icon: Icons.biotech_outlined)
            : Column(children: [
                for (final l in labs)
                  RowTile(
                    leading: IconChip(Icons.science_outlined, color: l['status'] == 'reported' ? T.green : T.amber, size: 38),
                    title: '${l['test_name'] ?? I18n.t('Test')}',
                    sub: '${l['barcode'] ?? ''} • ${_date(l['created_at'])}',
                    trailing: Tag('${l['status'] ?? ''}', color: l['status'] == 'reported' ? T.green : T.amber, dot: true),
                  ),
              ]),
      ),
      if (ecgs.isNotEmpty) ...[
        const SizedBox(height: 14),
        Surface(
          title: I18n.t('ECG and machine documents'),
          child: Column(children: [
            for (final e in ecgs)
              RowTile(
                leading: const IconChip(Icons.monitor_heart_outlined, color: T.red, size: 38),
                title: '${e['title'] ?? I18n.t('ECG')}',
                sub: '${_date(e['created_at'])}${(e['content'] as Map?)?['bpm'] == null ? '' : ' • ${(e['content'] as Map)['bpm']} bpm'}',
                trailing: const Icon(Icons.chevron_right_rounded, color: T.faint),
              ),
          ]),
        ),
      ],
      const SizedBox(height: 14),
      Surface(
        title: I18n.t('Documents'),
        sub: '${docs.length} ${I18n.t('files')}',
        child: docs.isEmpty
            ? Blank(title: I18n.t('No documents'), body: I18n.t('Consent forms, certificates and scans land here.'), icon: Icons.folder_open_rounded)
            : Column(children: [
                for (final doc in docs)
                  RowTile(
                    leading: const IconChip(Icons.description_outlined, color: T.cyan, size: 38),
                    title: '${doc['title'] ?? doc['kind'] ?? I18n.t('Document')}',
                    sub: '${doc['kind'] ?? ''} • ${_date(doc['created_at'])}',
                    trailing: const Icon(Icons.download_rounded, size: 18, color: T.faint),
                  ),
              ]),
      ),
    ]);
  }

  // ---------------- bills ----------------
  Widget _bills(List inv, double outstanding) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Surface(child: KV(I18n.t('Total billed'), inr(inv.fold<double>(0, (a, i) => a + (i['total'] as num? ?? 0)))))),
        const SizedBox(width: 12),
        Expanded(child: Surface(child: KV(I18n.t('Collected'), inr(inv.fold<double>(0, (a, i) => a + (i['paid'] as num? ?? 0))), valueColor: T.green))),
        const SizedBox(width: 12),
        Expanded(child: Surface(child: KV(I18n.t('Outstanding'), inr(outstanding), valueColor: outstanding > 0 ? T.red : T.green))),
      ]),
      const SizedBox(height: 14),
      Surface(
        title: I18n.t('Bills'),
        padding: const EdgeInsets.all(10),
        child: inv.isEmpty
            ? Blank(title: I18n.t('No bills yet'), icon: Icons.receipt_long_outlined)
            : Column(children: [
                for (final i in inv)
                  RowTile(
                    leading: IconChip(i['status'] == 'paid' ? Icons.check_circle_outline_rounded : Icons.receipt_long_outlined, color: i['status'] == 'paid' ? T.green : T.amber, size: 38),
                    title: '${i['invoice_no'] ?? '#${i['id']}'} • ${i['kind'] ?? 'bill'}',
                    sub: '${_date(i['created_at'])} • ${i['items'] is List ? (i['items'] as List).length : 0} ${I18n.t('items')}',
                    trailing: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                      Text(inr(i['total']), style: Tx.h3),
                      Tag('${i['status'] ?? ''}', color: i['status'] == 'paid' ? T.green : T.amber),
                    ]),
                  ),
              ]),
      ),
    ]);
  }

  static String _date(dynamic v) {
    final s = v?.toString() ?? '';
    if (s.length < 10) return s;
    return s.substring(0, 10);
  }
}
