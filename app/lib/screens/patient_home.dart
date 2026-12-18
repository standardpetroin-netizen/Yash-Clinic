import 'dart:async';
import 'package:flutter/material.dart';
import '../i18n.dart';
import 'records9.dart';
import '../core.dart';
import '../design.dart';
import 'rx.dart';
import 'patient.dart' show BookScreen, HealthLocker, PatientBills;
import 'live.dart';

/// Patient home, rebuilt to the reference layout: a light greeting header, search,
/// one clear upcoming appointment, a speciality grid, popular doctors, health
/// updates and past visits. No gradients behind text, no dense tables.
class PatientHome extends StatefulWidget {
  const PatientHome({super.key});
  @override
  State<PatientHome> createState() => _PatientHomeState();
}

class _PatientHomeState extends State<PatientHome> {
  final key = GlobalKey<LoaderState<List>>();
  Timer? t;
  @override
  void initState() {
    super.initState();
    t = Timer.periodic(const Duration(seconds: 15), (_) => key.currentState?.reload());
  }

  @override
  void dispose() {
    t?.cancel();
    super.dispose();
  }

  Future<List> _load() async => List.from(await Api.get('/api/appointments'));

  void _book(BuildContext c, {int? doctorId}) =>
      sheet(c, (x) => BookScreen(doctorId: doctorId), full: true);

  @override
  Widget build(BuildContext context) => Loader<List>(
        key: key,
        load: _load,
        builder: (c, l, reload) {
          final upcoming = l.where((a) => !['completed', 'cancelled'].contains(a['status'])).toList();
          final past = l.where((a) => a['status'] == 'completed').toList();
          final first = Api.user!['name'].toString().trim().split(' ').first;
          return PageScroll(maxWidth: 960, children: [
            _Greeting(name: first),
            const SizedBox(height: 14),
            PhotoBanner(
              asset: 'assets/images/app-doctor.jpg',
              height: 158,
              chip: I18n.t('SAME-DAY OPD').toUpperCase(),
              title: I18n.t('Your file, your readings, your doctor'),
              sub: I18n.t('See the doctor, the prescription and every machine reading that was taken on you today.'),
              action: I18n.t('Book a slot'),
              onAction: () => _book(c),
            ),
            const SizedBox(height: 14),
            _SearchBar(onTap: () => _book(c)),
            const SizedBox(height: 16),
            const MyLiveReadings(),
            const SizedBox(height: 14),
            const PrescriptionsPanel(patientId: 0, compact: true),
            const SizedBox(height: 14),
            const MyRecordsCard(),
            const SizedBox(height: 14),
            if (upcoming.isEmpty)
              _NoApptCard(onBook: () => _book(c))
            else
              _UpcomingCard(a: Map.from(upcoming.first), onChanged: reload, onBook: () => _book(c)),
            SecBar(I18n.t('Specialities'), action: I18n.t('View details'), onAction: () => _book(c)),
            LayoutBuilder(builder: (c3, box) {
              // Enough room for a whole word: a phone gets three tiles across
              // instead of four, so Cardiology, Paediatrics and Pharmacy each
              // read on one line.
              final cols = (box.maxWidth / 108).floor().clamp(3, 6);
              return GridView.count(
              crossAxisCount: cols,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisSpacing: 9,
              mainAxisSpacing: 9,
              childAspectRatio: cols >= 6 ? .92 : (cols == 5 ? .95 : 1.02),
              children: [
                SpecialityTile(icon: Icons.medical_services_outlined, label: I18n.t('General'), tint: T.brand, onTap: () => _book(c)),
                SpecialityTile(icon: Icons.favorite_border_rounded, label: I18n.t('Cardiology'), tint: T.red, onTap: () => _book(c)),
                SpecialityTile(icon: Icons.child_care_rounded, label: I18n.t('Paediatrics'), tint: T.violet, onTap: () => _book(c)),
                SpecialityTile(icon: Icons.accessibility_new_rounded, label: I18n.t('Ortho'), tint: T.amber, onTap: () => _book(c)),
                SpecialityTile(icon: Icons.biotech_outlined, label: I18n.t('Lab tests'), tint: T.cyan, onTap: () => _book(c)),
                SpecialityTile(icon: Icons.medication_outlined, label: I18n.t('Pharmacy'), tint: T.green, onTap: () => _book(c)),
              ],
              );
            }),
            SecBar(I18n.t('Popular doctors'), action: I18n.t('View all'), onAction: () => _book(c)),
            SizedBox(
              height: 200,
              child: Loader<List>(
                load: () async => List.from(await Api.get('/api/doctors')),
                builder: (c2, docs, r2) {
                  if (docs.isEmpty) {
                    return const Blank(title: 'Doctors appear here after login', icon: Icons.person_search_rounded);
                  }
                  return ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: docs.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 11),
                    itemBuilder: (c3, i) => DoctorCard(
                      doctor: Map.from(docs[i]),
                      compact: true,
                      onTap: () => _book(c3, doctorId: int.tryParse('${docs[i]['id']}')),
                    ),
                  );
                },
              ),
            ),
            SecBar(I18n.t('Health updates')),
            _UpdateCard(
              icon: Icons.assignment_turned_in_outlined,
              tint: T.green,
              title: I18n.t('Reports and prescriptions'),
              body: past.isEmpty
                  ? I18n.t('After your first visit, prescriptions and lab reports land here automatically.')
                  : '$past ${I18n.t('past visits saved with prescriptions and reports')}',
              action: I18n.t('Open locker'),
              onTap: () => sheet(c, (x) => const HealthLocker(), full: true),
            ),
            _UpdateCard(
              icon: Icons.receipt_long_outlined,
              tint: T.amber,
              title: I18n.t('Bills and payments'),
              body: I18n.t('See what is paid, what is due, and pay by UPI without standing at the counter.'),
              action: I18n.t('View bills'),
              onTap: () => sheet(c, (x) => const PatientBills(), full: true),
            ),
            if (upcoming.isNotEmpty)
              _UpdateCard(
                icon: Icons.notifications_active_outlined,
                tint: T.brand,
                title: I18n.t('Next appointment'),
                body: '${upcoming.first['doctor_name']} • ${upcoming.first['date']} ${upcoming.first['time']}',
                action: I18n.t('Manage'),
                onTap: () => _book(c),
              ),
            SecBar(I18n.t('Past visits'), action: past.isEmpty ? null : I18n.t('All records'), onAction: () => sheet(c, (x) => const HealthLocker(), full: true)),
            if (past.isEmpty)
              Surface(child: Blank(title: I18n.t('No records yet'), body: I18n.t('Your visit history appears here after the first consultation.'), icon: Icons.folder_open_rounded))
            else
              for (final a in past.take(4)) Padding(padding: const EdgeInsets.only(bottom: 9), child: _PastRow(a: Map.from(a))),
            if (past.isNotEmpty) ...[
              const SizedBox(height: 18),
              const _FeedbackCard(),
            ],
            const SizedBox(height: 24),
          ]);
        },
      );
}

class _Greeting extends StatelessWidget {
  final String name;
  const _Greeting({required this.name});
  @override
  Widget build(BuildContext context) => Row(children: [
        Avatar(Api.user!['name'].toString(), size: 46, ring: false),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${I18n.t('Namaste')}, $name',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: T.ink, letterSpacing: -.4)),
            const SizedBox(height: 2),
            Row(children: [
              const Icon(Icons.place_outlined, size: 13, color: T.muted),
              const SizedBox(width: 3),
              Text('Indore • Main branch', style: const TextStyle(fontSize: 11.5, color: T.muted, fontWeight: FontWeight.w600)),
            ]),
          ]),
        ),
        Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: T.line)),
          child: const Icon(Icons.notifications_none_rounded, size: 21, color: T.ink2),
        ),
      ]);
}

class _SearchBar extends StatelessWidget {
  final VoidCallback onTap;
  const _SearchBar({required this.onTap});
  @override
  Widget build(BuildContext context) => InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: T.line)),
          child: Row(children: [
            const Icon(Icons.search_rounded, size: 19, color: T.faint),
            const SizedBox(width: 10),
            Expanded(
              child: Text(I18n.t('Search doctors, specialities'),
                  style: const TextStyle(fontSize: 12.5, color: T.faint, fontWeight: FontWeight.w600)),
            ),
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(color: T.brandSofter, borderRadius: BorderRadius.circular(9)),
              child: const Icon(Icons.tune_rounded, size: 15, color: T.brand),
            ),
          ]),
        ),
      );
}

class _NoApptCard extends StatelessWidget {
  final VoidCallback onBook;
  const _NoApptCard({required this.onBook});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          gradient: LinearGradient(colors: [T.brandSofter, Colors.white]),
          borderRadius: BorderRadius.circular(T.rLg),
          border: Border.all(color: T.brand.withValues(alpha: .18)),
        ),
        child: Row(children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(color: T.brand, borderRadius: BorderRadius.circular(14)),
            child: const Icon(Icons.event_available_rounded, color: Colors.white, size: 23),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(I18n.t('No appointment yet'), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: T.ink)),
              const SizedBox(height: 2),
              Text(I18n.t('Book a slot and your live token shows here.'),
                  style: const TextStyle(fontSize: 11.5, color: T.muted, height: 1.3)),
            ]),
          ),
          const SizedBox(width: 8),
          ElevatedButton(
            onPressed: onBook,
            style: ElevatedButton.styleFrom(
              backgroundColor: T.brand,
              foregroundColor: Colors.white,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: Text(I18n.t('Book'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
          ),
        ]),
      );
}

class _UpcomingCard extends StatelessWidget {
  final Map a;
  final VoidCallback onChanged, onBook;
  const _UpcomingCard({required this.a, required this.onChanged, required this.onBook});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(T.rLg),
          border: Border.all(color: T.line),
          boxShadow: T.soft,
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(gradient: T.grad, borderRadius: BorderRadius.circular(13)),
              alignment: Alignment.center,
              child: Text(_initials(a['doctor_name'].toString()),
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 13)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(a['doctor_name'].toString(),
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: T.ink)),
                Text('${a['specialty'] ?? 'Consultation'}',
                    style: const TextStyle(fontSize: 11, color: T.muted, fontWeight: FontWeight.w600)),
              ]),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(color: T.greenSoft, borderRadius: BorderRadius.circular(8)),
              child: Text(a['status'] == 'in-consult' ? I18n.t('Your turn') : I18n.t('Confirmed'),
                  style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: T.green)),
            ),
          ]),
          const SizedBox(height: 13),
          Container(
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(color: T.brandSofter, borderRadius: BorderRadius.circular(13)),
            child: Row(children: [
              _mini(Icons.calendar_today_rounded, '${a['date']}'),
              Container(width: 1, height: 26, color: T.line, margin: const EdgeInsets.symmetric(horizontal: 12)),
              _mini(Icons.schedule_rounded, '${a['time']}'),
              const Spacer(),
              Column(children: [
                Text(I18n.t('TOKEN'),
                    style: const TextStyle(fontSize: 8, letterSpacing: .8, fontWeight: FontWeight.w800, color: T.muted)),
                Text('#${a['token']}', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: T.brand)),
              ]),
            ]),
          ),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () async {
                  try {
                    await Api.post('/api/appointments/${a['id']}/cancel');
                    onChanged();
                  } on ApiError catch (e) {
                    if (context.mounted) toast(context, e.message, error: true);
                  }
                },
                style: OutlinedButton.styleFrom(
                  foregroundColor: T.ink2,
                  side: const BorderSide(color: T.line),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                child: Text(I18n.t('Cancel'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
              ),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () async {
                  // Move the same appointment instead of cancelling and re-booking.
                  final date = TextEditingController(text: '${a['date']}');
                  final time = TextEditingController(text: '${a['time']}');
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: Text(I18n.t('Move this appointment')),
                      content: Column(mainAxisSize: MainAxisSize.min, children: [
                        TextField(controller: date, decoration: InputDecoration(labelText: I18n.t('New date (YYYY-MM-DD)'))),
                        const SizedBox(height: 8),
                        TextField(controller: time, decoration: InputDecoration(labelText: I18n.t('New time (HH:MM)'))),
                      ]),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(I18n.t('Cancel'))),
                        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(I18n.t('Move'))),
                      ],
                    ),
                  );
                  if (ok != true) return;
                  try {
                    await Api.post('/api/my/appointments/${a['id']}/reschedule', {'date': date.text.trim(), 'time': time.text.trim()});
                    onChanged();
                    if (context.mounted) toast(context, I18n.t('Appointment moved'));
                  } on ApiError catch (e) {
                    if (context.mounted) toast(context, e.message, error: true);
                  }
                },
                style: OutlinedButton.styleFrom(
                  foregroundColor: T.brand,
                  side: BorderSide(color: T.brand.withValues(alpha: .35)),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                label: Text(I18n.t('Reschedule'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
              ),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: ElevatedButton.icon(
                onPressed: onBook,
                icon: const Icon(Icons.add_rounded, size: 16),
                label: Text(I18n.t('Book another'),
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: T.brand,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ),
          ]),
        ]),
      );

  Widget _mini(IconData i, String t) => Row(children: [
        Icon(i, size: 14, color: T.brand),
        const SizedBox(width: 5),
        Text(t, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: T.ink2)),
      ]);
}

String _initials(String n) {
  final p = n.replaceAll(RegExp(r'[^A-Za-z ]'), '').trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (p.isEmpty) return 'D';
  return (p.first.substring(0, 1) + (p.length > 1 ? p.last.substring(0, 1) : '')).toUpperCase();
}

class _UpdateCard extends StatelessWidget {
  final IconData icon;
  final Color tint;
  final String title, body, action;
  final VoidCallback onTap;
  const _UpdateCard({required this.icon, required this.tint, required this.title, required this.body, required this.action, required this.onTap});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 9),
        child: InkWell(
          borderRadius: BorderRadius.circular(T.rLg),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: T.card(),
            child: Row(children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(color: tint.withValues(alpha: .12), borderRadius: BorderRadius.circular(13)),
                child: Icon(icon, size: 20, color: tint),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: T.ink)),
                  const SizedBox(height: 2),
                  Text(body, style: const TextStyle(fontSize: 11, color: T.muted, height: 1.35)),
                ]),
              ),
              const SizedBox(width: 8),
              Column(children: [
                Text(action, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: T.brand)),
                const SizedBox(height: 2),
                const Icon(Icons.arrow_forward_rounded, size: 14, color: T.brand),
              ]),
            ]),
          ),
        ),
      );
}

class _PastRow extends StatelessWidget {
  final Map a;
  const _PastRow({required this.a});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(13),
        decoration: T.card(),
        child: Row(children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(color: T.greenSoft, borderRadius: BorderRadius.circular(12)),
            child: const Icon(Icons.check_circle_outline_rounded, size: 19, color: T.green),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(a['doctor_name'].toString(),
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: T.ink)),
              Text('${a['date']} • ${a['specialty'] ?? 'OPD'}',
                  style: const TextStyle(fontSize: 10.5, color: T.muted)),
            ]),
          ),
          const Icon(Icons.chevron_right_rounded, color: T.faint),
        ]),
      );
}


/// Two-tap visit feedback. A low score goes straight to the owner as an SMS,
/// so an unhappy patient is a phone call, not a review on Google.
class _FeedbackCard extends StatefulWidget {
  const _FeedbackCard();
  @override
  State<_FeedbackCard> createState() => _FeedbackCardState();
}

class _FeedbackCardState extends State<_FeedbackCard> {
  int score = 0;
  bool sent = false;
  final comment = TextEditingController();

  @override
  Widget build(BuildContext context) => Surface(
        title: I18n.t('How was your last visit?'),
        sub: I18n.t('Your answer goes to the clinic owner, not to a public review page.'),
        child: sent
            ? Row(children: [
                const Icon(Icons.check_circle_rounded, color: T.green),
                const SizedBox(width: 8),
                Expanded(child: Text(I18n.t('Thank you, your feedback is with the clinic.'), style: Tx.small)),
              ])
            : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  for (var i = 1; i <= 5; i++)
                    IconButton(
                      onPressed: () => setState(() => score = i),
                      icon: Icon(i <= score ? Icons.star_rounded : Icons.star_outline_rounded, color: T.amber, size: 30),
                    ),
                ]),
                const SizedBox(height: 4),
                TextField(controller: comment, maxLines: 2, decoration: InputDecoration(hintText: I18n.t('Anything we should fix? (optional)'))),
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.icon(
                    onPressed: score == 0
                        ? null
                        : () async {
                            try {
                              await Api.post('/api/feedback', {'score': score, 'comment': comment.text.trim()});
                              if (mounted) setState(() => sent = true);
                            } catch (e) {
                              if (mounted) toast(context, '$e', error: true);
                            }
                          },
                    icon: const Icon(Icons.send_rounded, size: 16),
                    label: Text(I18n.t('Send feedback')),
                  ),
                ),
              ]),
      );
}
