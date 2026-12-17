import 'dart:async';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../core.dart';
import 'common.dart';
import 'reception.dart' show BookingSheet;

Future<List> _family() async {
  final me = await Api.get('/api/appointments'); // forces auth check
  final all = <Map>[];
  final pats = await Api.get('/api/patients/lookup', {'q': Api.user!['phone']});
  for (final p in pats) { all.add(Map.from(p)); }
  if (all.isEmpty && me is List) {}
  return all;
}

class PatientHome extends StatefulWidget {
  const PatientHome({super.key});
  @override
  State<PatientHome> createState() => _PatientHomeState();
}

class _PatientHomeState extends State<PatientHome> {
  final key = GlobalKey<LoaderState<List>>(); Timer? t;
  @override
  void initState() { super.initState(); t = Timer.periodic(const Duration(seconds: 12), (_) => key.currentState?.reload()); }
  @override
  void dispose() { t?.cancel(); super.dispose(); }
  Future<List> _load() async => List.from(await Api.get('/api/appointments'));
  @override
  Widget build(BuildContext context) => Loader<List>(key: key, load: _load, builder: (c, l, reload) {
        final upcoming = l.where((a) => !['completed', 'cancelled'].contains(a['status'])).toList(); final past = l.where((a) => a['status'] == 'completed').toList();
        return ListView(padding: const EdgeInsets.all(14), children: [
          Text('Namaste, ${Api.user!['name'].toString().split(' ').first} 👋', style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
          const Text('Aapki sehat, hamari zimmedari', style: TextStyle(color: kMuted)), const SizedBox(height: 14),
          if (upcoming.isEmpty) Card(color: kBrand, child: Padding(padding: const EdgeInsets.all(18), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: const [Text('Koi upcoming appointment nahi', style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800)), SizedBox(height: 4), Text('"Book" tab se doctor ka time chuniye', style: TextStyle(color: Colors.white70))]))),
          for (final a in upcoming) _LiveToken(a: Map.from(a), onChanged: reload),
          Section('Pichli visits', [
            if (past.isEmpty) const Card(child: Padding(padding: EdgeInsets.all(16), child: Text('Abhi koi record nahi', style: TextStyle(color: kMuted)))),
            for (final a in past) Card(child: ListTile(leading: const Icon(Icons.check_circle, color: Color(0xFF1E8E3E)), title: Text(a['doctor_name'], style: const TextStyle(fontWeight: FontWeight.w700)), subtitle: Text('${a['date']} • ${a['reason'] ?? ''}'), trailing: TextButton(onPressed: () => _review(c, a), child: const Text('Rate')))),
          ]),
        ]);
      });
  Future<void> _review(BuildContext c, Map a) async {
    int rating = 5; final comment = TextEditingController();
    await showDialog(context: c, builder: (ctx) => StatefulBuilder(builder: (ctx, set) => AlertDialog(title: const Text('Experience kaisa raha?'), content: Column(mainAxisSize: MainAxisSize.min, children: [
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [for (var i = 1; i <= 5; i++) IconButton(onPressed: () => set(() => rating = i), icon: Icon(i <= rating ? Icons.star : Icons.star_border, color: kAccent, size: 32))]),
      TextField(controller: comment, decoration: const InputDecoration(labelText: 'Comment (optional)')),
    ]), actions: [FilledButton(onPressed: () async {
      try { final r = await Api.post('/api/reviews', {'rating': rating, 'comment': comment.text, 'patient_id': a['patient_id']}); if (ctx.mounted) Navigator.pop(ctx); if (r['google_url'] != null) { await launchUrl(Uri.parse(r['google_url']), mode: LaunchMode.externalApplication); } else if (c.mounted) { toast(c, 'Feedback ke liye shukriya: hum sudhar karenge'); } } on ApiError catch (e) { if (ctx.mounted) toast(ctx, e.message, error: true); }
    }, child: const Text('Submit'))])));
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
            Expanded(child: live ? const Text('Aapka number aa gaya hai.\nKripya doctor ke cabin mein jayein.', style: TextStyle(fontWeight: FontWeight.w700)) : room != null ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('Abhi chal raha: ${room['current'] == null ? '--' : '#${room['current']}'}', style: const TextStyle(fontWeight: FontWeight.w700)), Text('Is room mein ${room['waiting']} intezaar mein • ~${room['eta_min']} min', style: const TextStyle(color: kMuted, fontSize: 12.5))]) : const Text('Appointment confirmed. Din par live queue yahan dikhegi.', style: TextStyle(color: kMuted))),
          ]),
          const SizedBox(height: 10),
          Row(children: [
            if (a['status'] != 'in-consult') TextButton.icon(onPressed: () async { try { await Api.post('/api/appointments/${a['id']}/cancel'); onChanged(); } on ApiError catch (e) { if (c.mounted) toast(c, e.message, error: true); } }, icon: const Icon(Icons.cancel_outlined, size: 18), label: const Text('Cancel')),
            const Spacer(),
            if (a['channel'] == 'app' || a['channel'] == 'website') OutlinedButton.icon(onPressed: () async { try { final r = await Api.post('/api/telemedicine/rooms', {'appointment_id': a['id']}); await launchUrl(Uri.parse(r['join_url'] ?? 'https://meet.jit.si/${r['room']}'), mode: LaunchMode.externalApplication); } on ApiError catch (e) { if (c.mounted) toast(c, e.message, error: true); } }, icon: const Icon(Icons.videocam, size: 18), label: const Text('Video consult')),
          ]),
        ])));
      });
}

// ======================= Book =======================
class BookScreen extends StatelessWidget {
  const BookScreen({super.key});
  @override
  Widget build(BuildContext context) => Loader<List>(load: _family, builder: (c, fam, r) => ListView(padding: const EdgeInsets.all(14), children: [
        const Text('Kiske liye appointment?', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        const Text('Aapke number par jude saare family members', style: TextStyle(color: kMuted)), const SizedBox(height: 8),
        if (fam.isEmpty) const Padding(padding: EdgeInsets.all(30), child: Empty('Pehle clinic reception par ek baar registration karwayein, phir yahan se book kar sakte hain.', icon: Icons.person_add_alt)),
        for (final p in fam) Card(child: ListTile(leading: CircleAvatar(backgroundColor: kBrand.withValues(alpha: .12), child: Text(p['name'][0], style: const TextStyle(color: kBrand, fontWeight: FontWeight.w800))), title: Text(p['name'], style: const TextStyle(fontWeight: FontWeight.w700)), subtitle: Text('${p['uhid']} • ${p['age'] ?? '-'}y'), trailing: const Icon(Icons.arrow_forward_ios, size: 16), onTap: () => sheet(c, (x) => BookingSheet(patient: Map.from(p), selfService: true), full: true))),
      ]));
}

// ======================= Health locker =======================
class HealthLocker extends StatelessWidget {
  const HealthLocker({super.key});
  @override
  Widget build(BuildContext context) => Loader<List>(load: _family, builder: (c, fam, r) => ListView(padding: const EdgeInsets.all(14), children: [
        const Text('Digital Health Locker', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)), const Text('Prescriptions, lab, ECG aur visit history', style: TextStyle(color: kMuted)), const SizedBox(height: 8),
        for (final p in fam) Card(child: ListTile(leading: const Icon(Icons.folder_special, color: kBrand), title: Text(p['name'], style: const TextStyle(fontWeight: FontWeight.w700)), subtitle: Text(p['uhid']), trailing: const Icon(Icons.chevron_right), onTap: () => Navigator.push(c, MaterialPageRoute(builder: (_) => PatientTimeline(patientId: p['id']))))),
        if (fam.isEmpty) const Empty('Abhi koi record nahi', icon: Icons.folder_open),
      ]));
}

class PatientBills extends StatelessWidget {
  const PatientBills({super.key});
  @override
  Widget build(BuildContext context) => Loader<List>(load: () async {
        final fam = await _family(); final out = <Map>[];
        for (final p in fam) { try { final t = await Api.get('/api/patients/${p['id']}/timeline'); for (final v in (t['visits'] as List)) { out.add({'name': p['name'], 'date': v['created_at'].toString().substring(0, 10), 'dx': v['diagnosis'], 'doctor': v['doctor_name'], 'items': v['prescription']?['items'] ?? []}); } } catch (_) {} }
        return out;
      }, builder: (c, l, r) => ListView(padding: const EdgeInsets.all(14), children: [
        const Text('Visit summary', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        if (l.isEmpty) const Padding(padding: EdgeInsets.all(30), child: Empty('Abhi koi visit nahi', icon: Icons.receipt_long)),
        for (final v in l) Card(child: ListTile(title: Text('${v['dx'] ?? 'Visit'}'), subtitle: Text('${v['name']} • ${v['date']} • ${v['doctor']}\n${(v['items'] as List).map((i) => i['name']).join(', ')}'), isThreeLine: true)),
      ]));
}
