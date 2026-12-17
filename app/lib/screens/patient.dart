import 'dart:async';
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import '../i18n.dart';
import '../core.dart';
import '../design.dart';
import 'ops.dart';
import 'live.dart';
import 'reception.dart' show BookingSheet;

Future<List> _family() async {
  final me = await Api.get('/api/appointments'); // forces auth check
  final all = <Map>[];
  final pats = await Api.get('/api/patients/lookup', {'q': Api.user!['phone']});
  for (final p in pats) { all.add(Map.from(p)); }
  if (all.isEmpty && me is List) {}
  return all;
}

class PatientHomeClassic extends StatefulWidget {
  const PatientHomeClassic({super.key});
  @override
  State<PatientHomeClassic> createState() => _PatientHomeClassicState();
}

class _PatientHomeClassicState extends State<PatientHomeClassic> {
  final key = GlobalKey<LoaderState<List>>(); Timer? t;
  @override
  void initState() { super.initState(); t = Timer.periodic(const Duration(seconds: 12), (_) => key.currentState?.reload()); }
  @override
  void dispose() { t?.cancel(); super.dispose(); }
  Future<List> _load() async => List.from(await Api.get('/api/appointments'));

  @override
  Widget build(BuildContext context) => Loader<List>(key: key, load: _load, builder: (c, l, reload) {
        final upcoming = l.where((a) => !['completed', 'cancelled'].contains(a['status'])).toList();
        final past = l.where((a) => a['status'] == 'completed').toList();
        final name = Api.user!['name'].toString().split(' ').first;
        return PageScroll(maxWidth: 900, children: [
          Container(
            decoration: BoxDecoration(gradient: T.gradDeep, borderRadius: BorderRadius.circular(T.rXl), boxShadow: T.lift),
            padding: const EdgeInsets.all(22),
            child: Row(children: [
              Avatar(Api.user!['name'].toString(), size: 56, ring: false),
              const SizedBox(width: 14),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${I18n.t('Namaste')}, $name', style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w900, letterSpacing: -.5)),
                const SizedBox(height: 3),
                Text(I18n.t('Your visits, prescriptions and reports in one place'), style: TextStyle(color: Colors.white.withValues(alpha: .78), fontSize: 12.5)),
              ])),
              if (upcoming.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                  decoration: BoxDecoration(color: Colors.white.withValues(alpha: .16), borderRadius: BorderRadius.circular(14)),
                  child: Column(children: [
                    Text(I18n.t('TOKEN').toUpperCase(), style: TextStyle(color: Colors.white.withValues(alpha: .7), fontSize: 8.5, fontWeight: FontWeight.w800, letterSpacing: .8)),
                    Text('#${upcoming.first['token']}', style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w900)),
                  ]),
                ),
          const SizedBox(height: 14),
          const MyLiveReadings(),
            ]),
          ),
          const SizedBox(height: 16),
          if (upcoming.isEmpty)
            Surface(child: Blank(title: I18n.t('No appointment yet'), body: I18n.t('Pick a slot from the Book tab and your live token shows here.'), icon: Icons.event_available_outlined))
          else ...[
            SectionHead(I18n.t('Your appointments'), sub: I18n.t('Live token and queue position')),
            for (final a in upcoming) _LiveToken(a: Map.from(a), onChanged: reload),
          ],
          SectionHead(I18n.t('Past visits')),
          if (past.isEmpty)
            Surface(child: Blank(title: I18n.t('No records yet'), body: I18n.t('Your visit history appears here after the first consultation.'), icon: Icons.folder_open_rounded))
          else
            for (final a in past)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Surface(
                  padding: const EdgeInsets.all(14),
                  child: Row(children: [
                    const IconChip(Icons.check_circle_outline_rounded, color: T.green, size: 38),
                    const SizedBox(width: 12),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${a['doctor_name']}', style: Tx.h3),
                      Text('${a['date']} • ${a['reason'] ?? ''}', style: Tx.tiny),
                    ])),
                    TextButton.icon(onPressed: () => _review(c, a), icon: const Icon(Icons.star_border_rounded, size: 18), label: Text(I18n.t('Rate'))),
                  ]),
                ),
              ),
        ]);
      });

  Future<void> _review(BuildContext c, Map a) async {
    int rating = 5; final comment = TextEditingController();
    await showDialog(context: c, builder: (ctx) => StatefulBuilder(builder: (ctx, set) => AlertDialog(title: Text(I18n.t('Rate your visit')), content: Column(mainAxisSize: MainAxisSize.min, children: [
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [for (var i = 1; i <= 5; i++) IconButton(onPressed: () => set(() => rating = i), icon: Icon(i <= rating ? Icons.star_rounded : Icons.star_border_rounded, color: T.amber, size: 32))]),
      TextField(controller: comment, decoration: InputDecoration(labelText: I18n.t('Comment (optional)'))),
    ]), actions: [FilledButton(onPressed: () async {
      try {
        final r = await Api.post('/api/reviews', {'rating': rating, 'comment': comment.text, 'patient_id': a['patient_id']});
        if (ctx.mounted) Navigator.pop(ctx);
        if (r['google_url'] != null) { await launchUrl(Uri.parse(r['google_url']), mode: LaunchMode.externalApplication); }
        else if (c.mounted) { toast(c, I18n.t('Thank you for the feedback')); }
      } on ApiError catch (e) { if (ctx.mounted) toast(ctx, e.message, error: true); }
    }, child: Text(I18n.t('Submit')))])));
  }
}

class _LiveToken extends StatelessWidget {
  final Map a; final VoidCallback onChanged;
  const _LiveToken({required this.a, required this.onChanged});
  @override
  Widget build(BuildContext context) => FutureBuilder(future: a['date'] == todayStr() ? Api.get('/api/public/board') : Future.value(null), builder: (c, s) {
        Map? room; if (s.data != null) { for (final r in (s.data as Map)['rooms']) { if (r['doctor'] == a['doctor_name']) room = r; } }
        final live = a['status'] == 'in-consult';
        return Card(color: live ? const Color(0xFFE8F6EE) : Colors.white, child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [Expanded(child: Text(a['doctor_name'], style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800))), Pill(a['status'])]),
          Text('${a['specialty']} • ${a['date']} ${a['time']} • ${a['room']}', style: const TextStyle(color: kMuted)), const SizedBox(height: 12),
          Row(children: [
            Container(padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10), decoration: BoxDecoration(color: kBrand, borderRadius: BorderRadius.circular(14)), child: Column(children: [const Text('TOKEN', style: TextStyle(color: Colors.white70, fontSize: 10, letterSpacing: 1)), Text('#${a['token']}', style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w900))])),
            const SizedBox(width: 14),
            Expanded(child: live ? Text(I18n.t('It is your turn. Please go to the doctor\'s room.'), style: const TextStyle(fontWeight: FontWeight.w700)) : room != null ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('${I18n.t('Now seeing')}: ${room['current'] == null ? '--' : '#${room['current']}'}', style: const TextStyle(fontWeight: FontWeight.w700)), Text('${room['waiting']} ${I18n.t('waiting in this room')} • ~${room['eta_min']} min', style: const TextStyle(color: kMuted, fontSize: 12.5))]) : Text(I18n.t('Appointment confirmed. The live queue shows here that day.'), style: TextStyle(color: kMuted))),
          ]),
          const SizedBox(height: 10),
          Row(children: [
            if (a['status'] != 'in-consult') TextButton.icon(onPressed: () async { try { await Api.post('/api/appointments/${a['id']}/cancel'); onChanged(); } on ApiError catch (e) { if (c.mounted) toast(c, e.message, error: true); } }, icon: const Icon(Icons.cancel_outlined, size: 18), label: const Text('Cancel')),
            const Spacer(),
            if (a['channel'] == 'app' || a['channel'] == 'website' || a['channel'] == 'video') OutlinedButton.icon(onPressed: () async { try { final r = await Api.post('/api/telemedicine/rooms', {'appointment_id': a['id']}); await launchUrl(Uri.parse(r['join_url'] ?? 'https://meet.jit.si/${r['room']}'), mode: LaunchMode.externalApplication); } on ApiError catch (e) { if (c.mounted) toast(c, e.message, error: true); } }, icon: const Icon(Icons.videocam, size: 18), label: const Text('Video consult')),
          ]),
        ])));
      });
}

// ======================= Book =======================
class BookScreen extends StatelessWidget {
  final int? doctorId;
  const BookScreen({super.key, this.doctorId});
  @override
  Widget build(BuildContext context) => Loader<List>(load: _family, builder: (c, fam, r) => ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          Text(I18n.t('Who is this visit for?'), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: T.ink, letterSpacing: -.4)),
          const SizedBox(height: 3),
          Text(I18n.t('Every family member linked to your number'), style: const TextStyle(fontSize: 12, color: T.muted)),
          const SizedBox(height: 16),
          if (fam.isEmpty)
            Surface(child: Blank(title: I18n.t('No family member linked yet'), body: I18n.t('Register once at the clinic reception, then you can book from here.'), icon: Icons.person_add_alt))
          else
            for (final p in fam)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: InkWell(
                  borderRadius: BorderRadius.circular(T.rLg),
                  onTap: () => sheet(c, (x) => BookingSheet(patient: Map.from(p), selfService: true, doctorId: doctorId), full: true),
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: T.card(),
                    child: Row(children: [
                      Avatar(p['name'].toString(), size: 44),
                      const SizedBox(width: 12),
                      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(p['name'].toString(), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: T.ink)),
                        const SizedBox(height: 2),
                        Text('${p['uhid']} • ${p['age'] ?? '-'}y • ${p['gender'] ?? ''}', style: const TextStyle(fontSize: 11, color: T.muted)),
                      ])),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(color: T.brandSofter, borderRadius: BorderRadius.circular(11)),
                        child: Row(children: [
                          Text(I18n.t('Book'), style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: T.brand)),
                          const SizedBox(width: 4),
                          const Icon(Icons.arrow_forward_rounded, size: 14, color: T.brand),
                        ]),
                      ),
                    ]),
                  ),
                ),
              ),
          const SizedBox(height: 6),
          Surface(
            child: Row(children: [
              const IconChip(Icons.info_outline_rounded, color: T.brand, size: 36),
              const SizedBox(width: 12),
              Expanded(child: Text(I18n.t('Pick the person, then choose a doctor, date and slot. Your token appears on Home.'),
                  style: const TextStyle(fontSize: 11.5, color: T.muted, height: 1.4))),
            ]),
          ),
        ],
      ));
}

// ======================= Health locker =======================
class HealthLocker extends StatelessWidget {
  const HealthLocker({super.key});
  @override
  Widget build(BuildContext context) => Loader<List>(load: _family, builder: (c, fam, r) => PageScroll(maxWidth: 900, children: [
        PageHead(
          crumb: I18n.t('My records'),
          title: I18n.t('Health locker'),
          sub: I18n.t('Prescriptions, lab reports, ECG and every past visit, kept safely'),
          actions: [OutlinedButton.icon(onPressed: r, icon: const Icon(Icons.refresh_rounded, size: 18), label: Text(I18n.t('Refresh')))],
        ),
        Row(children: [
          Expanded(child: StatTile(label: I18n.t('Family members'), value: '${fam.length}', icon: Icons.family_restroom_rounded, color: T.brand, sub: I18n.t('linked to your number'))),
          const SizedBox(width: 12),
          Expanded(child: StatTile(label: I18n.t('Records'), value: I18n.t('Always on'), icon: Icons.folder_special_outlined, color: T.violet, sub: I18n.t('nothing is ever lost'))),
          const SizedBox(width: 12),
          Expanded(child: StatTile(label: I18n.t('Shared with'), value: I18n.t('Your doctor'), icon: Icons.lock_outline_rounded, color: T.green, sub: I18n.t('private to you'))),
        ]),
        SecBar(I18n.t('Pick a person')),
        if (fam.isEmpty)
          Surface(child: Blank(title: I18n.t('No records yet'), body: I18n.t('Register once at the clinic reception, then your reports appear here.'), icon: Icons.folder_open))
        else
          for (final p in fam)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Surface(
                padding: const EdgeInsets.all(14),
                child: InkWell(
                  borderRadius: BorderRadius.circular(T.rLg),
                  onTap: () => sheet(c, (x) => BookingSheet(patient: Map.from(p), selfService: true), full: true),
                  child: Row(children: [
                    Avatar('${p['name']}', size: 46),
                    const SizedBox(width: 12),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${p['name']}', style: Tx.h3),
                      const SizedBox(height: 3),
                      Text('${p['uhid'] ?? ''} • ${p['age'] ?? '-'}y • ${p['gender'] ?? ''}', style: Tx.tiny),
                      const SizedBox(height: 8),
                      Wrap(spacing: 6, runSpacing: 6, children: [
                        Tag(I18n.t('Prescriptions'), color: T.brand, icon: Icons.medication_outlined),
                        Tag(I18n.t('Lab reports'), color: T.violet, icon: Icons.biotech_outlined),
                        Tag(I18n.t('ECG'), color: T.cyan, icon: Icons.monitor_heart_outlined),
                      ]),
                      const SizedBox(height: 8),
                      Wrap(spacing: 8, runSpacing: 8, children: [
                        OutlinedButton.icon(
                          onPressed: () => openDoc(c, '/api/patients/${p['id']}/record.pdf'),
                          icon: const Icon(Icons.download_rounded, size: 16),
                          label: Text(I18n.t('Download full record')),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => sheet(c, (x) => _PrescriptionList(patient: Map.from(p)), full: true),
                          icon: const Icon(Icons.medication_outlined, size: 16),
                          label: Text(I18n.t('Prescriptions')),
                        ),
                      ]),
                    ])),
                    const Icon(Icons.chevron_right_rounded, color: T.faint),
                  ]),
                ),
              ),
            ),
      ]));
}

class PatientBills extends StatelessWidget {
  const PatientBills({super.key});

  Future<void> _pay(BuildContext context, Map bill, VoidCallback reload) async {
    try {
      final q = await Api.get('/api/upi-qr/${bill['id']}');
      if (!context.mounted) return;
      final uri = Uri.parse(q['upi_uri']);
      final launched = await canLaunchUrl(uri) && await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!context.mounted) return;
      final utr = TextEditingController();
      final sent = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
        title: Text('UPI se pay: ${inr(q['amount'])}'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (!launched) ...[QrImageView(data: q['upi_uri'], size: 190), const SizedBox(height: 6), Text(I18n.t('Scan with any UPI app.'), style: TextStyle(fontSize: 12, color: kMuted))],
          const SizedBox(height: 10),
          Text(I18n.t('Enter the reference (UTR) shown in your UPI app after payment. Reception will verify it and mark the bill paid.'), style: TextStyle(fontSize: 12.5)),
          const SizedBox(height: 8),
          TextField(controller: utr, textCapitalization: TextCapitalization.characters, decoration: const InputDecoration(labelText: 'UPI reference / UTR')),
        ])),
        actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: Text(I18n.t('Later'))), FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(I18n.t('I have paid')))],
      ));
      if (sent == true) {
        final r = await Api.post('/api/my/bills/${bill['id']}/claim', {'utr': utr.text.trim()});
        if (context.mounted) toast(context, r['message'] ?? 'Reception ko bata diya');
        reload();
      }
    } on ApiError catch (e) { if (context.mounted) toast(context, e.message, error: true); }
  }

  @override
  Widget build(BuildContext context) => Loader<Map>(load: () async => {'b': await Api.get('/api/my/bills'), 'n': await Api.get('/api/my/notifications')}, builder: (c, m, r) {
        final b = m['b'] as Map; final bills = List.from(b['bills']); final notes = List.from(m['n']);
        final due = (b['due'] as num).toDouble();
        final paid = (b['paid'] as num).toDouble();
        final total = due + paid;
        return PageScroll(maxWidth: 900, children: [
          PageHead(
            crumb: I18n.t('My account'),
            title: I18n.t('Bills and payments'),
            sub: I18n.t('Consultations, lab tests and pharmacy, all in one place'),
            actions: [OutlinedButton.icon(onPressed: r, icon: const Icon(Icons.refresh_rounded, size: 18), label: Text(I18n.t('Refresh')))],
          ),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(flex: 3, child: Row(children: [
              Expanded(child: StatTile(label: I18n.t('Due now'), value: inr(due), icon: Icons.pending_actions_rounded, color: due > 0 ? T.red : T.green, sub: due > 0 ? I18n.t('pay by UPI in a tap') : I18n.t('nothing pending'))),
              const SizedBox(width: 12),
              Expanded(child: StatTile(label: I18n.t('Paid so far'), value: inr(paid), icon: Icons.check_circle_outline_rounded, color: T.green, sub: '${bills.where((i) => i['status'] == 'paid').length} ${I18n.t('bills settled')}')),
              const SizedBox(width: 12),
              Expanded(child: StatTile(label: I18n.t('Total billed'), value: inr(total), icon: Icons.receipt_long_outlined, color: T.brand, sub: '${bills.length} ${I18n.t('bills')}')),
            ])),
            if (total > 0) ...[
              const SizedBox(width: 14),
              Surface(
                padding: const EdgeInsets.all(14),
                child: Row(children: [
                  Pie(size: 92, centre: total > 0 ? '${(paid / total * 100).round()}%' : '0%', sub: I18n.t('paid'), slices: [
                    PieSlice(I18n.t('Paid'), paid, T.green),
                    PieSlice(I18n.t('Due'), due, T.red),
                  ]),
                  const SizedBox(width: 14),
                  Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [Container(width: 8, height: 8, decoration: const BoxDecoration(color: T.green, shape: BoxShape.circle)), const SizedBox(width: 6), Text(I18n.t('Paid'), style: Tx.tiny)]),
                    const SizedBox(height: 6),
                    Row(children: [Container(width: 8, height: 8, decoration: const BoxDecoration(color: T.red, shape: BoxShape.circle)), const SizedBox(width: 6), Text(I18n.t('Due'), style: Tx.tiny)]),
                  ]),
                ]),
              ),
            ],
          ]),
          const SizedBox(height: 18),
          SecBar(I18n.t('Your bills'), action: '${bills.length}'),
          if (bills.isEmpty) Padding(padding: EdgeInsets.all(30), child: Empty(I18n.t('No bills yet'), icon: Icons.receipt_long)),
          for (final i in bills) Card(child: Theme(data: Theme.of(c).copyWith(dividerColor: Colors.transparent), child: ExpansionTile(
            leading: Icon(i['status'] == 'paid' ? Icons.check_circle : Icons.receipt_long, color: i['status'] == 'paid' ? const Color(0xFF1E8E3E) : kBrand),
            title: Text('${i['kind'] == 'opd' ? 'Consultation' : i['kind'] == 'lab' ? 'Lab tests' : i['kind'] == 'pharmacy' ? 'Pharmacy' : '${i['kind']}'} • ${inr(i['total'])}', style: const TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Text('${i['patient_name']} • ${'${i['created_at']}'.substring(0, 10)}'),
            trailing: Pill(i['status'] == 'paid' ? 'Paid' : i['status'] == 'partial' ? 'Partial' : 'Baaki', color: i['status'] == 'paid' ? const Color(0xFF1E8E3E) : const Color(0xFFE37400)),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
            children: [
              for (final it in (i['items'] as List)) Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Row(children: [Expanded(child: Text('${it['desc'] ?? it['name']}${(it['qty'] ?? 1) > 1 ? '  x${it['qty']}' : ''}')), Text(inr(it['amount']))])),
              if ((i['discount'] ?? 0) > 0) Row(children: [const Expanded(child: Text('Discount')), Text('- ${inr(i['discount'])}')]),
              const Divider(),
              Row(children: [const Expanded(child: Text('Total', style: TextStyle(fontWeight: FontWeight.w800))), Text(inr(i['total']), style: const TextStyle(fontWeight: FontWeight.w800))]),
              if (i['status'] != 'paid') ...[
                Row(children: [const Expanded(child: Text('Baaki')), Text(inr((i['total'] as num) - (i['paid'] as num)), style: const TextStyle(color: Color(0xFFB3261E), fontWeight: FontWeight.w800))]),
                const SizedBox(height: 10),
                SizedBox(width: double.infinity, child: FilledButton.icon(onPressed: () => _pay(c, i, r), icon: const Icon(Icons.qr_code_2), label: Text(I18n.t('Pay with UPI')))),
              ],
              const SizedBox(height: 8),
              Row(children: [
                Expanded(child: OutlinedButton.icon(onPressed: () => openDoc(c, '/api/invoices/${i['id']}/pdf'), icon: const Icon(Icons.picture_as_pdf_outlined, size: 17), label: Text(I18n.t('Invoice PDF')))),
                const SizedBox(width: 8),
                Expanded(child: OutlinedButton.icon(onPressed: () => openDoc(c, '/api/invoices/${i['id']}/receipt.pdf?width=80'), icon: const Icon(Icons.receipt_outlined, size: 17), label: Text(I18n.t('Receipt')))),
              ]),
            ],
          ))),
          if (notes.isNotEmpty) Section(I18n.t('Messages from the clinic'), [for (final n in notes.take(8)) ListTile(dense: true, contentPadding: EdgeInsets.zero, leading: Icon(n['channel'] == 'sms' ? Icons.sms_outlined : Icons.chat_outlined, size: 18, color: kBrand), title: Text('${n['message']}', style: const TextStyle(fontSize: 13)), subtitle: Text('${n['created_at']}', style: const TextStyle(fontSize: 11)))]),
        ]);
      });
}


// A patient's own prescriptions, each one openable as the printed PDF.
class _PrescriptionList extends StatelessWidget {
  const _PrescriptionList({required this.patient});
  final Map patient;
  @override
  Widget build(BuildContext context) => Loader<List>(
        load: () async => List.from(await Api.get('/api/patients/${patient['id']}/prescriptions')),
        builder: (c, rows, reload) => PageScroll(maxWidth: 820, children: [
          PageHead(crumb: I18n.t('My records'), title: I18n.t('Prescriptions'), sub: '${patient['name']} • ${patient['uhid'] ?? ''}'),
          if (rows.isEmpty)
            Surface(child: Blank(title: I18n.t('Nothing here yet'), body: I18n.t('A prescription appears after your consultation.'), icon: Icons.medication_outlined))
          else
            for (final r in rows)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Surface(
                  padding: const EdgeInsets.all(14),
                  child: Row(children: [
                    IconChip(r['mime'] == 'application/pdf' ? Icons.picture_as_pdf_outlined : Icons.image_outlined, color: T.brand, size: 42),
                    const SizedBox(width: 12),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${r['title'] ?? 'Prescription'}', style: Tx.h3),
                      Text('${r['doctor_name'] ?? ''} • ${'${r['created_at']}'.substring(0, 10)}', style: Tx.tiny),
                    ])),
                    OutlinedButton.icon(
                      onPressed: () => openDoc(c, '/api/prescriptions/${r['id']}/file'),
                      icon: const Icon(Icons.open_in_new_rounded, size: 16),
                      label: Text(I18n.t('Open')),
                    ),
                  ]),
                ),
              ),
        ]),
      );
}
