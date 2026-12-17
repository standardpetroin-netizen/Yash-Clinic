// Patient-scoped wave-five cards: the antenatal card, the chronic care plan, the
// papers a patient walks out with, and the QR that proves a prescription is ours.
import 'package:flutter/material.dart';
import '../core.dart';
import '../design.dart';
import '../i18n.dart';
import 'ops.dart' show openDocUrl;

// =============================== antenatal ==================================
class AncCard extends StatefulWidget {
  const AncCard({super.key, required this.patientId});
  final int patientId;
  @override
  State<AncCard> createState() => _AncCardState();
}

class _AncCardState extends State<AncCard> {
  Future<Map> _load() async => Map.from(await Api.get('/api/patients/${widget.patientId}/anc'));

  void _start(BuildContext c, Future<void> Function() reload) {
    final lmp = TextEditingController();
    final gravida = TextEditingController(text: '1');
    final para = TextEditingController(text: '0');
    showModalBottomSheet(
      context: c, isScrollControlled: true, backgroundColor: Colors.transparent,
      builder: (c2) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(c2).viewInsets.bottom),
        child: Surface(
          title: I18n.t('Start the antenatal card'),
          sub: I18n.t('EDD is counted from the first day of the last period'),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Field(label: I18n.t('Last menstrual period'), hint: 'YYYY-MM-DD', child: TextField(controller: lmp)),
            Row(children: [
              Expanded(child: Field(label: I18n.t('Gravida'), child: TextField(controller: gravida, keyboardType: TextInputType.number))),
              const SizedBox(width: 10),
              Expanded(child: Field(label: I18n.t('Para'), child: TextField(controller: para, keyboardType: TextInputType.number))),
            ]),
            FilledButton.icon(
              onPressed: () async {
                try {
                  await Api.post('/api/anc', {
                    'patient_id': widget.patientId,
                    'lmp': lmp.text.trim(),
                    'gravida': int.tryParse(gravida.text) ?? 1,
                    'para': int.tryParse(para.text) ?? 0,
                  });
                  if (c2.mounted) Navigator.pop(c2);
                  await reload();
                } catch (e) { if (c2.mounted) toast(c2, '$e', error: true); }
              },
              icon: const Icon(Icons.check_rounded, size: 18),
              label: Text(I18n.t('Save')),
            ),
          ]),
        ),
      ),
    );
  }

  void _visit(BuildContext c, int cardId, Future<void> Function() reload) {
    final weight = TextEditingController();
    final sys = TextEditingController();
    final dia = TextEditingController();
    final hb = TextEditingController();
    final next = TextEditingController();
    showModalBottomSheet(
      context: c, isScrollControlled: true, backgroundColor: Colors.transparent,
      builder: (c2) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(c2).viewInsets.bottom),
        child: Surface(
          title: I18n.t('ANC visit'),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              Expanded(child: Field(label: I18n.t('Weight'), child: TextField(controller: weight, keyboardType: TextInputType.number))),
              const SizedBox(width: 10),
              Expanded(child: Field(label: I18n.t('BP systolic'), child: TextField(controller: sys, keyboardType: TextInputType.number))),
              const SizedBox(width: 10),
              Expanded(child: Field(label: I18n.t('BP diastolic'), child: TextField(controller: dia, keyboardType: TextInputType.number))),
            ]),
            Row(children: [
              Expanded(child: Field(label: I18n.t('Haemoglobin'), child: TextField(controller: hb, keyboardType: TextInputType.number))),
              const SizedBox(width: 10),
              Expanded(child: Field(label: I18n.t('Next visit'), hint: 'YYYY-MM-DD', child: TextField(controller: next))),
            ]),
            FilledButton.icon(
              onPressed: () async {
                try {
                  await Api.post('/api/anc/$cardId/visit', {
                    'weight': double.tryParse(weight.text),
                    'bp_sys': int.tryParse(sys.text),
                    'bp_dia': int.tryParse(dia.text),
                    'hb': double.tryParse(hb.text),
                    'next_visit': next.text.trim().isEmpty ? null : next.text.trim(),
                  });
                  if (c2.mounted) Navigator.pop(c2);
                  await reload();
                } catch (e) { if (c2.mounted) toast(c2, '$e', error: true); }
              },
              icon: const Icon(Icons.check_rounded, size: 18),
              label: Text(I18n.t('Save visit')),
            ),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Loader<Map>(load: _load, builder: (c, m, reload) {
    final card = m['card'] == null ? null : Map.from(m['card']);
    final visits = List.from(m['visits'] ?? []);
    final schedule = List.from(m['schedule'] ?? []);
    if (card == null) {
      return Surface(
        title: I18n.t('Antenatal card'),
        sub: I18n.t('Not started for this patient'),
        action: FilledButton.icon(onPressed: () => _start(c, reload), icon: const Icon(Icons.add_rounded, size: 16), label: Text(I18n.t('Start card'))),
        child: Blank(title: I18n.t('No ANC card'), body: I18n.t('Register the pregnancy and the card keeps EDD, visits, TT and danger signs in one place.'), icon: Icons.pregnant_woman_outlined),
      );
    }
    final high = card['risk'] == 'high';
    final lines = <Widget>[];
    for (final s in schedule) {
      final done = s['done'] == true;
      lines.add(Row(children: [
        Icon(done ? Icons.check_circle_outline : Icons.radio_button_unchecked, size: 15, color: done ? T.green : T.muted),
        const SizedBox(width: 6),
        Expanded(child: Text('${I18n.t('Week')} ${s['week']} • ${s['due_on'] ?? '—'}', style: Tx.tiny)),
      ]));
    }
    return Surface(
      title: I18n.t('Antenatal card'),
      sub: 'EDD ${card['edd'] ?? '—'} • ${card['weeks'] ?? '—'} ${I18n.t('weeks')} • ${I18n.t('trimester')} ${card['trimester'] ?? '—'} • G${card['gravida'] ?? '—'} P${card['para'] ?? '—'}',
      action: Row(mainAxisSize: MainAxisSize.min, children: [
        if (high) Tag(I18n.t('High risk'), color: T.red),
        const SizedBox(width: 8),
        FilledButton.icon(onPressed: () => _visit(c, card['id'], reload), icon: const Icon(Icons.add_rounded, size: 16), label: Text(I18n.t('Add visit'))),
      ]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (high) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text('${card['high_risk_reason'] ?? ''}', style: Tx.small.copyWith(color: T.red))),
        Text('${visits.length} ${I18n.t('visits recorded')}', style: Tx.small),
        const SizedBox(height: 6),
        Wrap(spacing: 14, runSpacing: 4, children: lines),
      ]),
    );
  });
}

// ============================== care plan ===================================
class CarePlanCard extends StatefulWidget {
  const CarePlanCard({super.key, required this.patientId});
  final int patientId;
  @override
  State<CarePlanCard> createState() => _CarePlanCardState();
}

class _CarePlanCardState extends State<CarePlanCard> {
  Future<List> _load() async => List.from(await Api.get('/api/patients/${widget.patientId}/care-plans'));

  void _newPlan(BuildContext c, Future<void> Function() reload) {
    String condition = 'dm';
    showModalBottomSheet(
      context: c, backgroundColor: Colors.transparent,
      builder: (c2) => Surface(
        title: I18n.t('Start a care plan'),
        sub: I18n.t('Targets come from the standard protocol and can be edited later'),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Field(
            label: I18n.t('Condition'),
            child: DropdownButtonFormField<String>(
              initialValue: condition,
              items: const [
                DropdownMenuItem(value: 'dm', child: Text('Diabetes')),
                DropdownMenuItem(value: 'htn', child: Text('Hypertension')),
                DropdownMenuItem(value: 'both', child: Text('Diabetes + hypertension')),
                DropdownMenuItem(value: 'thyroid', child: Text('Thyroid')),
                DropdownMenuItem(value: 'ckd', child: Text('Kidney disease')),
              ],
              onChanged: (v) => condition = v ?? 'dm',
            ),
          ),
          FilledButton.icon(
            onPressed: () async {
              try {
                await Api.post('/api/care-plans', {'patient_id': widget.patientId, 'condition': condition});
                if (c2.mounted) Navigator.pop(c2);
                await reload();
              } catch (e) { if (c2.mounted) toast(c2, '$e', error: true); }
            },
            icon: const Icon(Icons.check_rounded, size: 18),
            label: Text(I18n.t('Start plan')),
          ),
        ]),
      ),
    );
  }

  void _checkin(BuildContext c, int planId, Future<void> Function() reload) {
    final hba1c = TextEditingController();
    final sys = TextEditingController();
    final dia = TextEditingController();
    final weight = TextEditingController();
    showModalBottomSheet(
      context: c, isScrollControlled: true, backgroundColor: Colors.transparent,
      builder: (c2) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(c2).viewInsets.bottom),
        child: Surface(
          title: I18n.t('Today\'s check-in'),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              Expanded(child: Field(label: 'HbA1c', child: TextField(controller: hba1c, keyboardType: TextInputType.number))),
              const SizedBox(width: 10),
              Expanded(child: Field(label: I18n.t('Systolic'), child: TextField(controller: sys, keyboardType: TextInputType.number))),
              const SizedBox(width: 10),
              Expanded(child: Field(label: I18n.t('Diastolic'), child: TextField(controller: dia, keyboardType: TextInputType.number))),
            ]),
            Field(label: I18n.t('Weight'), child: TextField(controller: weight, keyboardType: TextInputType.number)),
            FilledButton.icon(
              onPressed: () async {
                try {
                  final r = Map.from(await Api.post('/api/care-plans/$planId/checkin', {
                    'hba1c': double.tryParse(hba1c.text),
                    'bp_sys': int.tryParse(sys.text),
                    'bp_dia': int.tryParse(dia.text),
                    'weight': double.tryParse(weight.text),
                  }));
                  final v = Map.from(r['verdict'] ?? {});
                  if (c2.mounted) Navigator.pop(c2);
                  await reload();
                  final ok = v['in_control'] == true;
                  if (c.mounted) toast(c, ok ? I18n.t('In control') : '${I18n.t('Out of target')}: ${List.from(v['misses'] ?? []).join(', ')}', error: !ok);
                } catch (e) { if (c2.mounted) toast(c2, '$e', error: true); }
              },
              icon: const Icon(Icons.check_rounded, size: 18),
              label: Text(I18n.t('Save check-in')),
            ),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Loader<List>(load: _load, builder: (c, plans, reload) {
    if (plans.isEmpty) {
      return Surface(
        title: I18n.t('Chronic care plan'),
        sub: I18n.t('No plan for this patient'),
        action: FilledButton.icon(onPressed: () => _newPlan(c, reload), icon: const Icon(Icons.add_rounded, size: 16), label: Text(I18n.t('Start plan'))),
        child: Blank(title: I18n.t('No care plan yet'), body: I18n.t('A plan keeps the target, the review date and every check-in in one line.'), icon: Icons.favorite_border_rounded),
      );
    }
    final lines = <Widget>[];
    for (final p in plans.take(4)) {
      final last = p['last'] == null ? null : Map.from(p['last']);
      final verdict = p['verdict'] == null ? null : Map.from(p['verdict']);
      final ok = verdict != null && verdict['in_control'] == true;
      lines.add(Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(children: [
          Icon(verdict == null ? Icons.remove_circle_outline : (ok ? Icons.check_circle_outline : Icons.error_outline),
              size: 17, color: verdict == null ? T.muted : (ok ? T.green : T.red)),
          const SizedBox(width: 8),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${(p['condition'] ?? '').toString().toUpperCase()} • ${I18n.t('review')} ${p['next_review'] ?? '—'}', style: Tx.small),
              Text(
                last == null
                    ? I18n.t('No check-in yet')
                    : 'HbA1c ${last['hba1c'] ?? '—'} • BP ${last['bp_sys'] ?? '—'}/${last['bp_dia'] ?? '—'}${ok ? '' : ' • ' + List.from(verdict?['misses'] ?? []).join(', ')}',
                style: Tx.tiny, overflow: TextOverflow.ellipsis,
              ),
            ]),
          ),
          TextButton(onPressed: () => _checkin(c, p['id'], reload), child: Text(I18n.t('Check-in'))),
        ]),
      ));
    }
    return Surface(
      title: I18n.t('Chronic care plan'),
      sub: '${plans.length} ${I18n.t('plans')}',
      action: FilledButton.icon(onPressed: () => _newPlan(c, reload), icon: const Icon(Icons.add_rounded, size: 16), label: Text(I18n.t('New plan'))),
      child: Column(children: lines),
    );
  });
}

// ===================== papers and the prescription QR =======================
class PapersCard extends StatefulWidget {
  const PapersCard({super.key, required this.patientId, this.visitId});
  final int patientId;
  final int? visitId;
  @override
  State<PapersCard> createState() => _PapersCardState();
}

class _PapersCardState extends State<PapersCard> {
  Future<Map> _load() async => {
        'sums': widget.visitId == null ? <dynamic>[] : await Api.get('/api/visits/${widget.visitId}/summary'),
        'code': widget.visitId == null ? null : await Api.get('/api/visits/${widget.visitId}/verify-code'),
      };

  void _write(BuildContext c, String kind, Future<void> Function() reload) {
    final diag = TextEditingController();
    final to = TextEditingController();
    final reason = TextEditingController();
    final advice = TextEditingController();
    showModalBottomSheet(
      context: c, isScrollControlled: true, backgroundColor: Colors.transparent,
      builder: (c2) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(c2).viewInsets.bottom),
        child: Surface(
          title: kind == 'referral' ? I18n.t('Referral letter') : I18n.t('Discharge summary'),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Field(label: I18n.t('Diagnosis'), child: TextField(controller: diag)),
            if (kind == 'referral') ...[
              Field(label: I18n.t('Referred to'), child: TextField(controller: to)),
              Field(label: I18n.t('Reason'), child: TextField(controller: reason)),
            ],
            Field(label: I18n.t('Advice'), child: TextField(controller: advice, maxLines: 2)),
            FilledButton.icon(
              onPressed: () async {
                try {
                  final s = Map.from(await Api.post('/api/visits/${widget.visitId}/summary', {
                    'kind': kind, 'diagnosis': diag.text.trim(), 'referred_to': to.text.trim(),
                    'reason': reason.text.trim(), 'advice': advice.text.trim(),
                  }));
                  if (c2.mounted) Navigator.pop(c2);
                  await reload();
                  if (c.mounted) await openDocUrl(c, '/api/summaries/${s['id']}/pdf');
                } catch (e) { if (c2.mounted) toast(c2, '$e', error: true); }
              },
              icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
              label: Text(I18n.t('Write and print')),
            ),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Loader<Map>(load: _load, builder: (c, m, reload) {
    final sums = List.from(m['sums'] ?? []);
    final code = m['code'] == null ? null : Map.from(m['code']);
    final lines = <Widget>[];
    for (final s in sums.take(5)) {
      lines.add(Row(children: [
        Icon(Icons.description_outlined, size: 17, color: T.brand),
        const SizedBox(width: 8),
        Expanded(child: Text('${s['kind'] == 'referral' ? I18n.t('Referral') : I18n.t('Discharge')} • ${s['discharged_on'] ?? ''}', style: Tx.small)),
        IconButton(onPressed: () => openDocUrl(c, '/api/summaries/${s['id']}/pdf'), icon: const Icon(Icons.picture_as_pdf_outlined, size: 18)),
      ]));
    }
    return Surface(
      title: I18n.t('Papers for this visit'),
      sub: widget.visitId == null ? I18n.t('Open a consultation to write these') : I18n.t('Discharge, referral and the QR that proves the prescription'),
      action: widget.visitId == null
          ? null
          : Wrap(spacing: 6, children: [
              OutlinedButton.icon(onPressed: () => _write(c, 'discharge', reload), icon: const Icon(Icons.logout_rounded, size: 15), label: Text(I18n.t('Discharge'))),
              OutlinedButton.icon(onPressed: () => _write(c, 'referral', reload), icon: const Icon(Icons.forward_to_inbox_outlined, size: 15), label: Text(I18n.t('Refer'))),
            ]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ...lines,
        if (code != null) ...[
          const Divider(height: 18),
          Row(children: [
            Text('${I18n.t('Verify code')}: ', style: Tx.small),
            SelectableText('${code['code']}', style: Tx.small.copyWith(fontWeight: FontWeight.w800, color: T.brand)),
            const Spacer(),
            TextButton.icon(
              onPressed: () => openDocUrl(c, '/api/verify/${code['code']}/qr.png'),
              icon: const Icon(Icons.qr_code_2_rounded, size: 18),
              label: Text(I18n.t('QR')),
            ),
          ]),
          Text('${code['url'] ?? ''}', style: Tx.tiny),
        ],
      ]),
    );
  });
}
