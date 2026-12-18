// What the patient can hold in their own hand: their prescriptions, their lab
// reports, their consent forms and a statement of what they paid. And the
// staff side: write a consent form and hand it over signed.
import 'package:flutter/material.dart';
import '../core.dart';
import '../design.dart';
import '../i18n.dart';
import 'clinical_cards.dart' show printDoc;

class MyRecordsCard extends StatefulWidget {
  const MyRecordsCard({super.key});
  @override
  State<MyRecordsCard> createState() => _MyRecordsCardState();
}

class _MyRecordsCardState extends State<MyRecordsCard> {
  Future<Map> _load() async => Map.from(await Api.get('/api/my/records'));

  Future<void> _open(BuildContext c, String path) => printDoc(c, path);

  @override
  Widget build(BuildContext context) => Loader<Map>(load: _load, builder: (c, m, reload) {
    final rx = List.from(m['prescriptions'] ?? []);
    final labs = List.from(m['labs'] ?? []);
    final st = Map.from(m['statement'] ?? {});
    return Surface(
      title: I18n.t('My papers'),
      sub: '${inr(st['paid'] ?? 0)} ${I18n.t('paid')} • ${inr(st['due'] ?? 0)} ${I18n.t('due')}',
      action: OutlinedButton.icon(
        onPressed: () => _open(c, '/api/my/statement.pdf'),
        icon: const Icon(Icons.receipt_long_outlined, size: 16),
        label: Text(I18n.t('Statement')),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (rx.isEmpty && labs.isEmpty)
          Blank(title: I18n.t('Nothing here yet'), body: I18n.t('After your visit, prescriptions and reports appear here to download.'), icon: Icons.folder_open_rounded)
        else ...[
          for (final r in rx.take(6))
            Row(children: [
              const Icon(Icons.medication_outlined, size: 18, color: T.brand),
              const SizedBox(width: 10),
              Expanded(child: Text('${I18n.t('Prescription')} #${r['id']} • ${(r['at'] ?? '').toString().substring(0, 10)}', style: Tx.small)),
              TextButton(onPressed: () => _open(c, '/api/my/prescriptions/${r['id']}/pdf'), child: Text(I18n.t('Open'))),
            ]),
          for (final l in labs.take(6))
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon((l['impression'] ?? '').toString().isNotEmpty ? Icons.image_search_rounded : Icons.science_outlined, size: 18, color: T.violet),
                  const SizedBox(width: 10),
                  Expanded(child: Text('${l['test'] ?? I18n.t('Test')} • ${l['status']}', style: Tx.small)),
                  if (l['status'] == 'reported')
                    TextButton(onPressed: () => _open(c, '/api/my/lab/${l['id']}/report.pdf'), child: Text(I18n.t('Report'))),
                ]),
                // An X-ray or USG report reads as an impression, not a table.
                if ((l['impression'] ?? '').toString().isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(left: 28, top: 2),
                    child: Text('${l['impression']}', style: Tx.tiny.copyWith(color: T.ink)),
                  ),
                if ((l['findings'] ?? '').toString().isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(left: 28, top: 2),
                    child: Text('${l['findings']}', style: Tx.tiny, maxLines: 3, overflow: TextOverflow.ellipsis),
                  ),
                if ((l['attachment_count'] ?? 0) > 0)
                  Padding(
                    padding: const EdgeInsets.only(left: 20),
                    child: TextButton.icon(
                      onPressed: () async {
                        try {
                          final rows = List.from(await Api.get('/api/my/lab'));
                          final mine = rows.firstWhere((x) => x['id'] == l['id'], orElse: () => null);
                          final atts = mine == null ? [] : List.from(mine['attachments'] ?? []);
                          if (atts.isEmpty) return;
                          _open(c, '/api/lab/attachments/${atts.first['id']}/file');
                        } on ApiError catch (e) {
                          toast(c, e.message, error: true);
                        }
                      },
                      icon: const Icon(Icons.image_outlined, size: 16),
                      label: Text('${l['attachment_count']} ${I18n.t('film(s) attached')}'),
                    ),
                  ),
              ]),
            ),
        ],
      ]),
    );
  });
}

class ConsentCard extends StatefulWidget {
  final int patientId;
  const ConsentCard({super.key, required this.patientId});
  @override
  State<ConsentCard> createState() => _ConsentCardState();
}

class _ConsentCardState extends State<ConsentCard> {
  Future<Map> _load() async => Map.from(await Api.get('/api/consents', {'patient_id': '${widget.patientId}'}));

  Future<void> _new(BuildContext c, Future<void> Function() reload) async {
    List tpl = [];
    try { tpl = List.from(await Api.get('/api/consent-templates')); } catch (_) {}
    if (!c.mounted) return;
    String kind = tpl.isNotEmpty ? '${tpl.first['kind']}' : 'procedure';
    final subject = TextEditingController();
    final sign = TextEditingController();
    showModalBottomSheet(
      context: c, isScrollControlled: true, backgroundColor: Colors.transparent,
      builder: (c2) => StatefulBuilder(builder: (c2, setLocal) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(c2).viewInsets.bottom),
        child: Surface(
          title: I18n.t('Consent form'),
          sub: I18n.t('Written in the clinic, signed on paper, kept in the record'),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Field(
              label: I18n.t('Kind'),
              child: DropdownButtonFormField<String>(
                initialValue: kind,
                items: [for (final t in tpl) DropdownMenuItem(value: '${t['kind']}', child: Text('${t['title']}'))],
                onChanged: (v) => setLocal(() => kind = v ?? kind),
              ),
            ),
            Field(label: I18n.t('For'), child: TextField(controller: subject, decoration: InputDecoration(hintText: I18n.t('Iron infusion'))),
            ),
            Field(label: I18n.t('Signed by'), child: TextField(controller: sign)),
            FilledButton.icon(
              onPressed: () async {
                try {
                  await Api.post('/api/consents', {'patient_id': widget.patientId, 'kind': kind, 'procedure': subject.text.trim(), 'sign_name': sign.text.trim()});
                  if (c2.mounted) Navigator.pop(c2);
                  await reload();
                  if (c.mounted) toast(c, I18n.t('Consent saved'));
                } catch (e) { if (c2.mounted) toast(c2, '$e', error: true); }
              },
              icon: const Icon(Icons.draw_outlined, size: 18),
              label: Text(I18n.t('Write and sign')),
            ),
          ]),
        ),
      )),
    );
  }

  @override
  Widget build(BuildContext context) => Loader<Map>(load: _load, builder: (c, m, reload) {
    final rows = List.from(m['rows'] ?? []);
    return Surface(
      title: I18n.t('Consent forms'),
      sub: '${rows.length} ${I18n.t('on file')}',
      action: FilledButton.icon(onPressed: () => _new(c, reload), icon: const Icon(Icons.add_rounded, size: 16), label: Text(I18n.t('Consent'))),
      child: rows.isEmpty
          ? Blank(title: I18n.t('No consent form yet'), body: I18n.t('Day-care, injections and procedures need a signed consent. Write one here and hand it over.'), icon: Icons.draw_outlined)
          : Column(children: [
              for (final r in rows.take(8))
                Row(children: [
                  Icon(r['signed_at'] != null ? Icons.check_circle_rounded : Icons.pending_outlined,
                      size: 17, color: r['signed_at'] != null ? T.green : T.amber),
                  const SizedBox(width: 10),
                  Expanded(child: Text('${r['title'] ?? r['kind']} • ${(r['created_at'] ?? '').toString().substring(0, 10)}', style: Tx.small)),
                  Text(r['signed_at'] != null ? I18n.t('signed') : I18n.t('unsigned'), style: Tx.tiny),
                ]),
            ]),
    );
  });
}
