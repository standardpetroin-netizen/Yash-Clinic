import 'dart:async';
import 'waitlist.dart';
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:signature/signature.dart';
import '../i18n.dart';
import '../offline.dart';
import 'bedboard.dart';
import '../core.dart';
import '../design.dart';
import 'ops.dart';
import 'common.dart';

// ================= Reception home: live queue + quick actions =================
class ReceptionHome extends StatefulWidget {
  const ReceptionHome({super.key});
  @override
  State<ReceptionHome> createState() => _ReceptionHomeState();
}

class _ReceptionHomeState extends State<ReceptionHome> {
  final key = GlobalKey<LoaderState<Map>>(); Timer? t; String filter = 'queue';
  @override
  void initState() { super.initState(); t = Timer.periodic(const Duration(seconds: 12), (_) => key.currentState?.reload()); }
  @override
  void dispose() { t?.cancel(); super.dispose(); }
  Future<Map> _load() async => {'appts': await Api.get('/api/appointments', {'date': todayStr()}), 'dash': await Api.get('/api/dashboard')};

  Future<void> _register() async {
    final r = await sheet<Map>(context, (c) => const RegisterPatientSheet(), full: true);
    if (r != null && mounted) {
      toast(context, '${r['name']} ${I18n.t('registered')} • ${r['uhid']}');
      final book = await sheet<bool>(context, (c) => BookingSheet(patient: r), full: true);
      if (book == true) key.currentState?.reload();
    }
  }

  Future<void> _walkin() async {
    Map? picked;
    await sheet(context, (c) => SizedBox(
          height: MediaQuery.of(c).size.height * .8,
          child: Column(children: [
            SheetHead(title: I18n.t('Select patient'), sub: I18n.t('Search by name, phone or UHID')),
            Expanded(child: PatientSearchScreen(onPick: (p) { picked = p; Navigator.pop(c); })),
          ]),
        ));
    if (picked != null && mounted) {
      final ok = await sheet<bool>(context, (c) => BookingSheet(patient: picked!), full: true);
      if (ok == true) key.currentState?.reload();
    }
  }

  @override
  Widget build(BuildContext context) => Loader<Map>(key: key, load: _load, builder: (c, d, reload) {
        final all = (d['appts'] as List).where((a) => a['status'] != 'cancelled').toList();
        final dash = d['dash'] as Map;
        final queue = all.where((a) => ['booked', 'waiting', 'triaged'].contains(a['status'])).toList();
        final done = all.where((a) => a['status'] == 'completed').toList();
        final shown = filter == 'queue' ? queue : filter == 'done' ? done : all;

        return PageScroll(maxWidth: 1120, children: [
          PageHead(
            crumb: I18n.t('Front desk'),
            title: I18n.t('Today\'s queue'),
            sub: '${all.length} ${I18n.t('appointments')} • ${queue.length} ${I18n.t('waiting')} • ${done.length} ${I18n.t('done')}',
            actions: [
              OutlinedButton.icon(onPressed: _walkin, icon: const Icon(Icons.confirmation_number_outlined, size: 18), label: Text(I18n.t('Token / booking'))),
              OutlinedButton.icon(onPressed: () => sheet(context, (x) => const WalletSheet(), full: true), icon: const Icon(Icons.account_balance_wallet_outlined, size: 18), label: Text(I18n.t('Wallet'))),
              FilledButton.icon(onPressed: _register, icon: const Icon(Icons.person_add_alt_1_rounded, size: 18), label: Text(I18n.t('New patient'))),
            ],
          ),
          const OfflineBanner(),
          const WaitlistCard(),
          const SizedBox(height: 16),
          const BedBoardCard(),
          const SizedBox(height: 16),
          LayoutBuilder(builder: (c, box) {
            final cols = box.maxWidth > 900 ? 4 : 2;
            return GridView.count(
              crossAxisCount: cols, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
              crossAxisSpacing: 12, mainAxisSpacing: 12, childAspectRatio: cols == 4 ? 1.5 : 1.35,
              children: [
                StatTile(label: I18n.t('Patients today'), value: '${dash['patients_today']}', icon: Icons.groups_2_outlined, color: T.brand, sub: '${I18n.t('booked and walk-in')}'),
                StatTile(label: I18n.t('In the queue'), value: '${dash['waiting']}', icon: Icons.hourglass_bottom_rounded, color: T.violet, sub: I18n.t('waiting to be seen')),
                StatTile(label: I18n.t('Completed'), value: '${dash['completed']}', icon: Icons.check_circle_outline_rounded, color: T.green, sub: I18n.t('consultations closed')),
                StatTile(label: I18n.t('Collected'), value: inr(dash['revenue_today']), icon: Icons.currency_rupee_rounded, color: T.amber, sub: I18n.t('cash, UPI and card')),
              ],
            );
          }),
          const SizedBox(height: 18),
          Row(children: [
            Expanded(child: SegTabs(items: [I18n.t('Waiting'), I18n.t('Completed'), I18n.t('All')], index: const ['queue', 'done', 'all'].indexOf(filter), onChanged: (i) => setState(() => filter = const ['queue', 'done', 'all'][i]))),
            IconButton(onPressed: () => key.currentState?.reload(), icon: const Icon(Icons.refresh_rounded, color: T.muted)),
          ]),
          const SizedBox(height: 12),
          if (shown.isEmpty)
            Surface(child: Blank(title: I18n.t('Nobody in this list'), body: I18n.t('New patients and walk-ins appear here as soon as they are booked.'), icon: Icons.event_available_outlined))
          else
            for (final a in shown) Padding(padding: const EdgeInsets.only(bottom: 10), child: ApptTile(a: a, onChanged: reload)),
        ]);
      });
}

class ApptTile extends StatelessWidget {
  final Map a; final VoidCallback onChanged;
  const ApptTile({super.key, required this.a, required this.onChanged});
  Future<void> _act(BuildContext c, String path, [Map? body]) async {
    try { await Api.post(path, body ?? {}); onChanged(); } on ApiError catch (e) { if (c.mounted) toast(c, e.message, error: true); }
  }

  static Color _c(String? s) => switch (s) {
        'completed' => T.green,
        'triaged' => T.cyan,
        'in_consult' => T.violet,
        'waiting' => T.amber,
        _ => T.brand,
      };

  @override
  Widget build(BuildContext context) {
    final st = '${a['status']}';
    final color = _c(st);
    return Surface(
      padding: const EdgeInsets.all(14),
      child: Row(children: [
        Container(
          width: 62, height: 62,
          decoration: BoxDecoration(gradient: LinearGradient(colors: [color.withValues(alpha: .16), color.withValues(alpha: .07)], begin: Alignment.topLeft, end: Alignment.bottomRight), borderRadius: BorderRadius.circular(16), border: Border.all(color: color.withValues(alpha: .22))),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Text('TOKEN', style: Tx.label.copyWith(fontSize: 8, color: color)),
            Text('${a['token']}', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: color, height: 1.05)),
          ]),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Flexible(child: Text('${a['patient_name']}', style: Tx.h2, overflow: TextOverflow.ellipsis)),
              const SizedBox(width: 8),
              if (a['priority'] != null) Priority(a['priority']),
              const SizedBox(width: 8),
              Tag(st.replaceAll('_', ' '), color: color, dot: true),
            ]),
            const SizedBox(height: 4),
            Row(children: [
              const Icon(Icons.medical_services_outlined, size: 13, color: T.faint), const SizedBox(width: 4),
              Flexible(child: Text('${a['doctor_name'] ?? ''}', style: Tx.tiny, overflow: TextOverflow.ellipsis)),
              const SizedBox(width: 10),
              const Icon(Icons.schedule_rounded, size: 13, color: T.faint), const SizedBox(width: 4),
              Text('${a['time'] ?? '—'}', style: Tx.tiny),
              const SizedBox(width: 10),
              Text('${a['uhid'] ?? ''}', style: Tx.tiny.copyWith(fontFamily: 'monospace', fontSize: 10.5)),
            ]),
            if ((a['reason'] ?? '').toString().isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text('${a['reason']}', style: Tx.small.copyWith(fontSize: 12))),
          ]),
        ),
        if (st == 'booked')
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 40), padding: const EdgeInsets.symmetric(horizontal: 16)),
            onPressed: () => _act(context, '/api/appointments/${a['id']}/checkin'),
            child: Text(I18n.t('Check-in')),
          ),
        const SizedBox(width: 4),
        if (['booked', 'waiting', 'triaged'].contains(st))
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_horiz_rounded, color: T.muted),
            onSelected: (v) {
              if (v == 'cancel') {
                _act(context, '/api/appointments/${a['id']}/cancel');
              } else if (v == 'delay') {
                _act(context, '/api/appointments/${a['id']}/delay-alert', {'minutes': 15});
                toast(context, I18n.t('Delay alert sent to the queue'));
              } else {
                _act(context, '/api/appointments/${a['id']}/priority', {'priority': v});
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'emergency', child: Text(I18n.t('Priority: Emergency'))),
              PopupMenuItem(value: 'senior', child: Text(I18n.t('Priority: Senior citizen'))),
              PopupMenuItem(value: 'vip', child: Text(I18n.t('Priority: VIP'))),
              PopupMenuItem(value: 'followup', child: Text(I18n.t('Priority: Follow-up'))),
              PopupMenuItem(value: 'normal', child: Text(I18n.t('Priority: Normal'))),
              const PopupMenuDivider(),
              PopupMenuItem(value: 'delay', child: Text(I18n.t('Doctor delay alert'))),
              PopupMenuItem(value: 'cancel', child: Text(I18n.t('Cancel appointment'))),
            ],
          ),
      ]),
    );
  }
}

// ================= 1-click quick registration =================
class RegisterPatientSheet extends StatefulWidget {
  const RegisterPatientSheet({super.key});
  @override
  State<RegisterPatientSheet> createState() => _RegisterPatientSheetState();
}

class _RegisterPatientSheetState extends State<RegisterPatientSheet> {
  final phone = TextEditingController(), name = TextEditingController(), age = TextEditingController(), addr = TextEditingController(), aadhaar = TextEditingController();
  String gender = 'Male'; List existing = []; bool busy = false; Map? picked;
  Future<void> _lookup(String v) async {
    if (v.length != 10) { setState(() => existing = []); return; }
    try { final r = await Api.get('/api/patients/lookup', {'q': v}); if (mounted) setState(() => existing = r); } catch (_) {}
  }
  Future<void> _save() async {
    if (phone.text.length != 10 || name.text.trim().isEmpty) { toast(context, I18n.t('Name and a 10-digit mobile are required'), error: true); return; }
    setState(() => busy = true);
    try {
      final p = await Api.post('/api/patients', {'name': name.text.trim(), 'phone': phone.text, 'age': int.tryParse(age.text), 'gender': gender, 'address': addr.text.trim(), 'aadhaar': aadhaar.text.trim()});
      if (mounted) {
        try {
          final c = await Api.get('/api/patients/${p['id']}/login-code');
          if (c['code'] != null && mounted) toast(context, '${I18n.t('Patient login code')}: ${c['code']}');
        } catch (_) {}
        Navigator.pop(context, p);
      }
    } on ApiError catch (e) { if (mounted) toast(context, e.message, error: true); }
    if (mounted) setState(() => busy = false);
  }
  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.white,
        appBar: AppBar(title: Text(I18n.t('Quick registration')), leading: IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context))),
        body: ListView(padding: const EdgeInsets.all(18), children: [
          TextField(controller: phone, keyboardType: TextInputType.phone, maxLength: 10, autofocus: true, onChanged: _lookup, decoration: const InputDecoration(labelText: 'Mobile number *', prefixIcon: Icon(Icons.phone), counterText: '', helperText: '10 digit dalte hi purane patient dikh jayenge')),
          if (existing.isNotEmpty) Card(color: const Color(0xFFE8F6EE), child: Padding(padding: const EdgeInsets.all(10), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(I18n.t('Already registered on this number:'), style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
            for (final p in existing) ListTile(dense: true, contentPadding: EdgeInsets.zero, leading: const Icon(Icons.person, color: Color(0xFF1E8E3E)), title: Text('${p['name']} (${p['uhid']})'), subtitle: Text('${p['age'] ?? '-'}y ${p['gender'] ?? ''}'), trailing: TextButton(onPressed: () => Navigator.pop(context, p), child: const Text('Yahi hai'))),
            Text(I18n.t('If this is a new family member, fill the details below.'), style: TextStyle(fontSize: 12, color: kMuted)),
          ]))),
          const SizedBox(height: 12),
          TextField(controller: name, textCapitalization: TextCapitalization.words, decoration: const InputDecoration(labelText: 'Poora naam *', prefixIcon: Icon(Icons.person))),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: TextField(controller: age, keyboardType: TextInputType.number, maxLength: 3, decoration: const InputDecoration(labelText: 'Age', counterText: ''))),
            const SizedBox(width: 12),
            Expanded(flex: 2, child: SegmentedButton<String>(segments: const [ButtonSegment(value: 'Male', label: Text('M')), ButtonSegment(value: 'Female', label: Text('F')), ButtonSegment(value: 'Other', label: Text('O'))], selected: {gender}, onSelectionChanged: (s) => setState(() => gender = s.first))),
          ]),
          const SizedBox(height: 12),
          TextField(controller: aadhaar, keyboardType: TextInputType.number, maxLength: 12, decoration: InputDecoration(labelText: I18n.t('Aadhaar (optional, sets the login code)'), counterText: '', prefixIcon: const Icon(Icons.badge_outlined), helperText: I18n.t('Last 4 digits make the 10-character patient login code'))),
          TextField(controller: addr, decoration: const InputDecoration(labelText: 'Address (optional)', prefixIcon: Icon(Icons.home_outlined))),
          const SizedBox(height: 22),
          FilledButton(onPressed: busy ? null : _save, child: busy ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white)) : Text(I18n.t('Register, then continue to booking'))),
        ]),
      );
}

// ================= Booking sheet: doctor -> slot/walk-in -> priority -> token =================
class BookingSheet extends StatefulWidget {
  final Map patient; final bool selfService; final int? doctorId;
  const BookingSheet({super.key, required this.patient, this.selfService = false, this.doctorId});
  @override
  State<BookingSheet> createState() => _BookingSheetState();
}

class _BookingSheetState extends State<BookingSheet> {
  List doctors = []; Map? doc; List slots = []; String? slot; String priority = 'normal'; String date = todayStr(); final reason = TextEditingController(); bool busy = false, walkin = true, video = false;
  @override
  void initState() {
    super.initState();
    Api.get('/api/doctors').then((r) { if (mounted) setState(() { doctors = r; if (r.isEmpty) return; final want = widget.doctorId; final match = want == null ? null : r.firstWhere((d) => d['id'] == want, orElse: () => null); _pick(Map.from(match ?? r.first)); }); }).catchError((_) {});
    if ((widget.patient['age'] ?? 99) >= 60) priority = 'senior';
    if (widget.selfService) walkin = false;
  }
  Future<void> _pick(Map d) async {
    setState(() { doc = d; slot = null; });
    try { final s = await Api.get('/api/doctors/${d['id']}/slots', {'date': date}); if (mounted) setState(() => slots = s); } catch (_) {}
  }
  Future<void> _book() async {
    if (doc == null) return;
    if (!walkin && slot == null) { toast(context, 'Ek slot chuniye', error: true); return; }
    setState(() => busy = true);
    try {
      final bookingBody = {'patient_id': widget.patient['id'], 'doctor_id': doc!['id'], 'date': date, 'time': walkin ? null : slot, 'priority': priority, 'reason': reason.text,
        'channel': video ? 'video' : (widget.selfService ? 'app' : 'walk-in')};
      final wentNow = await OfflineQueue.instance.post('/api/appointments', bookingBody, label: 'booking');
      if (!wentNow) {
        if (mounted) toast(context, I18n.t('Offline: the booking is saved on this device and will go as soon as the internet is back'));
        if (mounted) Navigator.pop(context);
        return;
      }
      final rows = await Api.get('/api/appointments', {'patient_id': '${widget.patient['id']}', 'date': date});
      // the list endpoint returns a LIST; indexing it with a name threw and left
      // the sheet hanging, so reception never saw the token it had just made.
      final booked = (rows is List && rows.isNotEmpty) ? Map<String, dynamic>.from(rows.first as Map) : <String, dynamic>{'token': '—'};
      if (!mounted) return;
      await showDialog(context: context, builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.check_circle, color: Color(0xFF1E8E3E), size: 54), const SizedBox(height: 8),
          const Text('Token mil gaya', style: TextStyle(fontSize: 14, color: kMuted)), Text('#${booked['token'] ?? '—'}', style: const TextStyle(fontSize: 56, fontWeight: FontWeight.w900, color: kBrand, height: 1.1)),
          Text('${booked['doctor_name'] ?? ''}\n${booked['date'] ?? date} • ${booked['time'] ?? ''} • ${booked['room'] ?? ''}', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Text(video ? 'Video consult: the doctor opens the room at this time, the patient joins from the app.' : 'Confirmation patient ke app par chala jayega.', textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, color: kMuted)),
          if (video) const SizedBox(height: 4),
          if (video) const Text('Room link reception ke video button se milta hai.', textAlign: TextAlign.center, style: TextStyle(fontSize: 11.5, color: kMuted)),
        ]),
        actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Done'))],
      ));
      if (mounted) Navigator.pop(context, true);
    } on ApiError catch (e) { if (mounted) toast(context, e.message, error: true); }
    catch (e) { if (mounted) toast(context, '${I18n.t('Could not finish the booking')}: $e', error: true); }
    if (mounted) setState(() => busy = false);
  }
  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.white,
        appBar: AppBar(title: Text('Booking: ${widget.patient['name']}'), leading: IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context))),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          const Text('Doctor', style: TextStyle(fontWeight: FontWeight.w800)), const SizedBox(height: 8),
          for (final d in doctors) Card(color: doc?['id'] == d['id'] ? kBrand.withValues(alpha: .08) : null, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: doc?['id'] == d['id'] ? kBrand : const Color(0xFFE2E9F7), width: doc?['id'] == d['id'] ? 2 : 1)),
            child: ListTile(onTap: () => _pick(d), leading: const CircleAvatar(backgroundColor: kBrand, child: Icon(Icons.medical_services, color: Colors.white, size: 18)), title: Text(d['name'], style: const TextStyle(fontWeight: FontWeight.w700)), subtitle: Text('${d['specialty']}'), trailing: Text(inr(d['fee']), style: const TextStyle(fontWeight: FontWeight.w800, color: kBrand)))),
          const SizedBox(height: 10),
          if (!widget.selfService) SegmentedButton<bool>(segments: [ButtonSegment(value: true, label: Text(I18n.t('Walk-in (now)')), icon: Icon(Icons.directions_walk)), ButtonSegment(value: false, label: Text('Slot book'), icon: Icon(Icons.schedule))], selected: {walkin}, onSelectionChanged: (s) => setState(() => walkin = s.first)),
          const SizedBox(height: 10),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('At the clinic'), icon: Icon(Icons.local_hospital_outlined)),
              ButtonSegment(value: true, label: Text('Video consult'), icon: Icon(Icons.videocam_outlined)),
            ],
            selected: {video},
            onSelectionChanged: (s) => setState(() { video = s.first; if (video) walkin = false; }),
          ),
          if (video) Padding(padding: const EdgeInsets.only(top: 6), child: Text(I18n.t('A video visit needs a slot, so the doctor knows when to open the room.'), style: const TextStyle(fontSize: 12, color: kMuted))),
          if (!walkin) ...[
            const SizedBox(height: 12),
            Row(children: [const Text('Date: ', style: TextStyle(fontWeight: FontWeight.w800)), TextButton(onPressed: () async { final d = await showDatePicker(context: context, initialDate: DateTime.parse(date), firstDate: DateTime.now(), lastDate: DateTime.now().add(const Duration(days: 60))); if (d != null) { date = d.toIso8601String().substring(0, 10); if (doc != null) _pick(doc!); } }, child: Text(date))]),
            if (slots.isEmpty) Padding(padding: EdgeInsets.all(12), child: Text(I18n.t('Doctor is not available that day (leave / off day).'), style: TextStyle(color: kMuted))),
            Wrap(spacing: 8, runSpacing: 8, children: [for (final s in slots) ChoiceChip(label: Text(s['time']), selected: slot == s['time'], onSelected: s['available'] == true ? (_) => setState(() => slot = s['time']) : null)]),
          ],
          const SizedBox(height: 16), Text(I18n.t('Priority'), style: TextStyle(fontWeight: FontWeight.w800)),
          Wrap(spacing: 8, children: [for (final p in const ['normal', 'followup', 'senior', 'vip', 'emergency']) ChoiceChip(label: Text(p), selected: priority == p, onSelected: (_) => setState(() => priority = p))]),
          const SizedBox(height: 14), TextField(controller: reason, decoration: InputDecoration(labelText: I18n.t('Reason for the visit (optional)'))),
          const SizedBox(height: 20), FilledButton(onPressed: busy ? null : _book, child: busy ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white)) : Text(walkin ? I18n.t('Generate the token') : I18n.t('Confirm the appointment'))),
        ]),
      );
}

// ================= Patient profile tools: ABHA, consent, family =================
class PatientToolsSheet extends StatelessWidget {
  final Map patient; const PatientToolsSheet({super.key, required this.patient});
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.all(18), child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(patient['name'], style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)), Text('${patient['uhid']} • ${patient['phone']}', style: const TextStyle(color: kMuted)), const SizedBox(height: 14),
        ListTile(leading: const Icon(Icons.verified_user, color: kBrand), title: const Text('ABHA link / verify'), subtitle: Text(patient['abha_id'] ?? I18n.t('Not linked yet')), onTap: () => sheet(context, (c) => AbhaSheet(patient: patient))),
        ListTile(leading: const Icon(Icons.draw, color: kBrand), title: const Text('Digital consent signature'), subtitle: Text(patient['consent_signed'] == 1 ? 'Signed' : 'Pending'), onTap: () => sheet(context, (c) => ConsentSheet(patient: patient), full: true)),
        ListTile(leading: const Icon(Icons.family_restroom, color: kBrand), title: Text(I18n.t('Family members')), onTap: () => sheet(context, (c) => FamilySheet(patient: patient))),
        ListTile(leading: const Icon(Icons.timeline, color: kBrand), title: const Text('Patient 360° timeline'), onTap: () { Navigator.pop(context); Navigator.push(context, MaterialPageRoute(builder: (_) => PatientTimeline(patientId: patient['id']))); }),
      ]));
}

class AbhaSheet extends StatefulWidget {
  final Map patient; const AbhaSheet({super.key, required this.patient});
  @override
  State<AbhaSheet> createState() => _AbhaSheetState();
}

class _AbhaSheetState extends State<AbhaSheet> {
  final id = TextEditingController(), otp = TextEditingController(); String mode = 'aadhaar'; String? txn, hint, abha; bool busy = false;
  Future<void> _go() async {
    setState(() => busy = true);
    try {
      if (txn == null) { final r = await Api.post('/api/abha/send-otp', {'id_value': id.text, 'mode': mode}); txn = r['txn']; hint = r['demo_otp'] != null ? 'Demo OTP: ${r['demo_otp']}' : r['message']; }
      else { final r = await Api.post('/api/abha/verify', {'txn': txn, 'otp': otp.text, 'patient_id': widget.patient['id']}); abha = r['abha_id']; }
    } on ApiError catch (e) { if (mounted) toast(context, e.message, error: true); }
    if (mounted) setState(() => busy = false);
  }
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.all(18), child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('ABHA (ABDM)', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)), const SizedBox(height: 12),
        if (abha != null) Container(padding: const EdgeInsets.all(16), decoration: BoxDecoration(color: const Color(0xFFE8F6EE), borderRadius: BorderRadius.circular(14)), child: Column(children: [const Icon(Icons.verified, color: Color(0xFF1E8E3E), size: 40), const Text('ABHA linked'), Text(abha!, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800))]))
        else ...[
          SegmentedButton<String>(segments: const [ButtonSegment(value: 'aadhaar', label: Text('Aadhaar OTP')), ButtonSegment(value: 'mobile', label: Text('Mobile OTP'))], selected: {mode}, onSelectionChanged: txn != null ? null : (s) => setState(() => mode = s.first)),
          const SizedBox(height: 12), TextField(controller: id, enabled: txn == null, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: mode == 'aadhaar' ? 'Aadhaar number' : 'Mobile number')),
          if (txn != null) ...[const SizedBox(height: 10), if (hint != null) Text(hint!, style: const TextStyle(color: kAccent, fontWeight: FontWeight.w700)), TextField(controller: otp, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'OTP'))],
          const SizedBox(height: 14), FilledButton(onPressed: busy ? null : _go, child: Text(txn == null ? 'OTP bhejein' : 'Verify & link')),
        ],
      ]));
}

class ConsentSheet extends StatefulWidget {
  final Map patient; const ConsentSheet({super.key, required this.patient});
  @override
  State<ConsentSheet> createState() => _ConsentSheetState();
}

class _ConsentSheetState extends State<ConsentSheet> {
  final ctl = SignatureController(penStrokeWidth: 3, penColor: Colors.black); bool agree = false;
  @override
  Widget build(BuildContext context) => Scaffold(backgroundColor: Colors.white, appBar: AppBar(title: const Text('Consent & signature'), leading: IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context))), body: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Main ${''}Yash Clinic mein apne ilaaj, medical records ke upyog aur privacy policy (DPDP Act 2023) ke liye apni sahmati deta/deti hoon.', style: TextStyle(height: 1.5)),
        CheckboxListTile(value: agree, onChanged: (v) => setState(() => agree = v ?? false), title: Text(I18n.t('I have read and agree')), controlAffinity: ListTileControlAffinity.leading, contentPadding: EdgeInsets.zero),
        Text(I18n.t('Sign here'), style: TextStyle(fontWeight: FontWeight.w700)), const SizedBox(height: 6),
        Expanded(child: Container(decoration: BoxDecoration(border: Border.all(color: kBrand, width: 2), borderRadius: BorderRadius.circular(12)), child: ClipRRect(borderRadius: BorderRadius.circular(10), child: Signature(controller: ctl, backgroundColor: const Color(0xFFFAFCFF))))),
        Row(children: [TextButton(onPressed: ctl.clear, child: const Text('Clear')), const Spacer()]),
        FilledButton(onPressed: !agree ? null : () async {
          if (ctl.isEmpty) { toast(context, I18n.t('Sign first'), error: true); return; }
          try { await Api.post('/api/patients/${widget.patient['id']}/consent', {'signature': 'strokes:${ctl.points.length}'}); if (context.mounted) { toast(context, I18n.t('Consent saved')); Navigator.pop(context); } } on ApiError catch (e) { if (context.mounted) toast(context, e.message, error: true); }
        }, child: const Text('Save consent')),
      ])));
}

class FamilySheet extends StatelessWidget {
  final Map patient; const FamilySheet({super.key, required this.patient});
  @override
  Widget build(BuildContext context) => SizedBox(height: 360, child: Loader<List>(load: () async => List.from(await Api.get('/api/patients/${patient['id']}/family')), builder: (c, l, r) => ListView(padding: const EdgeInsets.all(16), children: [
        Text(I18n.t('Same mobile, family members'), style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)), const SizedBox(height: 8),
        for (final m in l) Card(child: ListTile(leading: const Icon(Icons.person), title: Text(m['name']), subtitle: Text('${m['uhid']} • ${m['age'] ?? '-'}y ${m['gender'] ?? ''}'))),
        Text(I18n.t('To add a new member, register with this same mobile number.'), style: TextStyle(color: kMuted, fontSize: 12)),
      ])));
}

// ================= Wallet =================
class WalletSheet extends StatefulWidget {
  const WalletSheet({super.key});
  @override
  State<WalletSheet> createState() => _WalletSheetState();
}

class _WalletSheetState extends State<WalletSheet> {
  Map? p; double? bal; final amt = TextEditingController();
  Future<void> _pick(Map x) async { final b = await Api.get('/api/wallet/${x['id']}'); setState(() { p = x; bal = (b['balance'] as num).toDouble(); }); }
  @override
  Widget build(BuildContext context) => Scaffold(backgroundColor: Colors.white, appBar: AppBar(title: const Text('Patient advance wallet'), leading: IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context))),
        body: p == null ? PatientSearchScreen(onPick: _pick) : Padding(padding: const EdgeInsets.all(18), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(p!['name'], style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)), Text(p!['uhid'], style: const TextStyle(color: kMuted)),
          const SizedBox(height: 16), Container(padding: const EdgeInsets.all(20), decoration: BoxDecoration(color: kBrand, borderRadius: BorderRadius.circular(18)), child: Column(children: [const Text('Balance', style: TextStyle(color: Colors.white70)), Text(inr(bal), style: const TextStyle(color: Colors.white, fontSize: 38, fontWeight: FontWeight.w900))])),
          const SizedBox(height: 16), TextField(controller: amt, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Top-up amount (₹)')),
          const SizedBox(height: 12), FilledButton(onPressed: () async { final v = double.tryParse(amt.text); if (v == null || v <= 0) { toast(context, 'Sahi amount dalein', error: true); return; } await Api.post('/api/wallet/${p!['id']}/topup', {'amount': v}); amt.clear(); await _pick(p!); if (context.mounted) toast(context, I18n.t('Wallet topped up')); }, child: const Text('Add money')),
        ])),
      );
}

// ================= Billing =================
class BillingScreen extends StatefulWidget {
  const BillingScreen({super.key});
  @override
  State<BillingScreen> createState() => _BillingScreenState();
}

class _BillingScreenState extends State<BillingScreen> {
  final key = GlobalKey<LoaderState<Map>>();
  String filter = 'all';
  Future<Map> _load() async => {'inv': await Api.get('/api/invoices', {'date': todayStr()}), 'rec': await Api.get('/api/billing/reconciliation'), 'claims': await Api.get('/api/upi-claims')};

  @override
  Widget build(BuildContext context) => Loader<Map>(key: key, load: _load, builder: (c, d, reload) {
        final inv = List.from(d['inv'] as List);
        final rec = d['rec'] as Map;
        final modes = Map.from(rec['by_mode'] ?? {});
        final claims = List.from(d['claims'] ?? []);
        final shown = filter == 'all' ? inv : inv.where((i) => i['status'] == filter).toList();
        final paid = inv.where((i) => i['status'] == 'paid').length;

        return PageScroll(maxWidth: 1120, children: [
          PageHead(
            crumb: I18n.t('Money'),
            title: I18n.t('Billing'),
            sub: '${inv.length} ${I18n.t('bills today')} • ${paid} ${I18n.t('paid')}',
            actions: [
              OutlinedButton.icon(onPressed: () => sheet(c, (x) => const ExportSheet(), full: true), icon: const Icon(Icons.download_rounded, size: 18), label: Text(I18n.t('Export'))),
              FilledButton.icon(
                onPressed: () async {
                  try {
                    await Api.post('/api/billing/close-shift', {});
                    if (c.mounted) toast(c, I18n.t('Shift closed'));
                    reload();
                  } on ApiError catch (e) { if (c.mounted) toast(c, e.message, error: true); }
                },
                icon: const Icon(Icons.lock_clock_rounded, size: 18),
                label: Text(rec['closed'] == true ? I18n.t('Shift closed') : I18n.t('Close shift')),
              ),
            ],
          ),

          // money hero
          Container(
            decoration: BoxDecoration(gradient: T.gradDeep, borderRadius: BorderRadius.circular(T.rXl), boxShadow: T.lift),
            padding: const EdgeInsets.all(22),
            child: LayoutBuilder(builder: (c, box) {
              final wide = box.maxWidth > 720;
              final money = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(I18n.t('COLLECTED TODAY').toUpperCase(), style: Tx.label.copyWith(color: Colors.white.withValues(alpha: .7))),
                const SizedBox(height: 6),
                Text(inr(rec['collected']), style: const TextStyle(color: Colors.white, fontSize: 38, fontWeight: FontWeight.w900, letterSpacing: -1.4, height: 1.05)),
                const SizedBox(height: 6),
                Text('${I18n.t('Billed')} ${inr(rec['billed'])}  •  ${I18n.t('Outstanding')} ${inr(rec['outstanding'])}', style: TextStyle(color: Colors.white.withValues(alpha: .78), fontSize: 12.5)),
                if (modes.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final e in modes.entries)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                        decoration: BoxDecoration(color: Colors.white.withValues(alpha: .14), borderRadius: BorderRadius.circular(30)),
                        child: Text('${e.key}: ${inr(e.value)}', style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w700)),
                      ),
                  ]),
                ],
              ]);
              final ring = Row(mainAxisSize: MainAxisSize.min, children: [
                SizedBox(
                  width: 118, height: 118,
                  child: Stack(alignment: Alignment.center, children: [
                    SizedBox(width: 118, height: 118, child: CircularProgressIndicator(value: (rec['billed'] as num? ?? 0) == 0 ? 0 : ((rec['collected'] as num) / (rec['billed'] as num)).clamp(0, 1), strokeWidth: 11, backgroundColor: Colors.white.withValues(alpha: .18), color: const Color(0xFF7CE3B6), strokeCap: StrokeCap.round)),
                    Column(mainAxisSize: MainAxisSize.min, children: [
                      Text('${(rec['billed'] as num? ?? 0) == 0 ? 0 : (((rec['collected'] as num) / (rec['billed'] as num)) * 100).round()}%', style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w900)),
                      Text(I18n.t('COLLECTED').toUpperCase(), style: TextStyle(color: Colors.white.withValues(alpha: .6), fontSize: 8.5, fontWeight: FontWeight.w800, letterSpacing: .8)),
                    ]),
                  ]),
                ),
                const SizedBox(width: 16),
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  _heroLine(I18n.t('Bills'), '${rec['invoices'] ?? inv.length}'),
                  _heroLine(I18n.t('Average bill'), inr((rec['billed'] as num? ?? 0) == 0 ? 0 : (rec['billed'] as num) / ((rec['invoices'] as num? ?? 1) == 0 ? 1 : (rec['invoices'] as num)))),
                  _heroLine(I18n.t('Pending UPI'), '${claims.length}'),
                ]),
              ]);
              if (!wide) return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [money, const SizedBox(height: 18), ring]);
              return Row(children: [Expanded(child: money), ring]);
            }),
          ),

          if (claims.isNotEmpty) ...[
            SectionHead(I18n.t('UPI payments to verify'), sub: I18n.t('The patient says they paid. Match the UTR in the bank app before confirming.')),
            Surface(
              padding: const EdgeInsets.all(10),
              child: Column(children: [
                for (final cl in claims)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(color: T.amberSoft, borderRadius: BorderRadius.circular(T.r), border: Border.all(color: T.amber.withValues(alpha: .22))),
                      child: Row(children: [
                        const IconChip(Icons.qr_code_scanner_rounded, color: T.amber, size: 38),
                        const SizedBox(width: 11),
                        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('${cl['patient_name']} • ${inr(cl['amount'])}', style: Tx.h3),
                          Text('${I18n.t('Bill')} #${cl['invoice_id']} • UTR ${cl['utr']}', style: Tx.tiny),
                        ])),
                        IconButton(onPressed: () async { await Api.post('/api/upi-claims/${cl['id']}/decide', {'approve': false}); reload(); }, icon: const Icon(Icons.close_rounded, color: T.red)),
                        FilledButton(
                          onPressed: () async {
                            await Api.post('/api/upi-claims/${cl['id']}/decide', {'approve': true});
                            if (c.mounted) toast(c, I18n.t('Payment confirmed, bill paid'));
                            reload();
                          },
                          child: Text(I18n.t('Confirm')),
                        ),
                      ]),
                    ),
                  ),
              ]),
            ),
          ],

          SectionHead(I18n.t('Bills today')),
          SegTabs(items: [I18n.t('All'), I18n.t('paid'), I18n.t('unpaid'), I18n.t('partial')], index: const ['all', 'paid', 'unpaid', 'partial'].indexOf(filter), onChanged: (i) => setState(() => filter = const ['all', 'paid', 'unpaid', 'partial'][i])),
          const SizedBox(height: 12),
          if (shown.isEmpty)
            Surface(child: Blank(title: I18n.t('No bills in this list'), icon: Icons.receipt_long_outlined))
          else
            for (final i in shown)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Surface(
                  padding: const EdgeInsets.all(14),
                  child: InkWell(
                    onTap: () async {
                      await sheet(c, (x) => InvoiceSheet(id: i['id']), full: true);
                      reload();
                    },
                    child: Row(children: [
                      IconChip(i['kind'] == 'pharmacy' ? Icons.medication_outlined : i['kind'] == 'lab' ? Icons.biotech_outlined : Icons.receipt_long_outlined, color: i['status'] == 'paid' ? T.green : T.amber, size: 42),
                      const SizedBox(width: 12),
                      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Flexible(child: Text('${i['patient_name'] ?? I18n.t('Walk-in')}', style: Tx.h2, overflow: TextOverflow.ellipsis)),
                          const SizedBox(width: 8),
                          Tag('${i['status']}', color: i['status'] == 'paid' ? T.green : i['status'] == 'partial' ? T.amber : T.red, dot: true),
                        ]),
                        Text('#${i['invoice_no'] ?? i['id']} • ${i['kind'] ?? 'opd'} • ${(i['created_at'] ?? '').toString().substring(0, 10)}${(i['paid'] as num? ?? 0) > 0 && i['status'] != 'paid' ? ' • ${I18n.t('paid')} ${inr(i['paid'])}' : ''}', style: Tx.tiny),
                      ])),
                      Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                        Text(inr(i['total']), style: Tx.num.copyWith(fontSize: 19)),
                        Text(i['status'] == 'paid' ? I18n.t('Settled') : '${I18n.t('Due')} ${inr((i['total'] as num? ?? 0) - (i['paid'] as num? ?? 0))}', style: Tx.tiny.copyWith(color: i['status'] == 'paid' ? T.green : T.red)),
                      ]),
                      const SizedBox(width: 4),
                      PopupMenuButton<String>(
                        tooltip: I18n.t('Print'),
                        icon: const Icon(Icons.print_outlined, color: T.brand),
                        onSelected: (v) => openDoc(context, v == 'thermal'
                            ? '/api/invoices/${i['id']}/receipt.pdf?width=80'
                            : '/api/invoices/${i['id']}/pdf'),
                        itemBuilder: (c) => [
                          PopupMenuItem(value: 'a4', child: Text(I18n.t('GST invoice (A4)'))),
                          PopupMenuItem(value: 'thermal', child: Text(I18n.t('Thermal receipt (80mm)'))),
                        ],
                      ),
                      const Icon(Icons.chevron_right_rounded, color: T.faint),
                    ]),
                  ),
                ),
              ),
        ]);
      });

  Widget _heroLine(String label, String value) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(children: [
          SizedBox(width: 96, child: Text(label.toUpperCase(), style: TextStyle(color: Colors.white.withValues(alpha: .62), fontSize: 9.5, fontWeight: FontWeight.w800, letterSpacing: .7))),
          Text(value, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w800)),
        ]),
      );
}

class ExportSheet extends StatelessWidget {
  const ExportSheet({super.key});
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.all(18), child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Accounting export', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)), const SizedBox(height: 10),
        Text('Is mahine ka GST ledger:\n\nExcel (CSV):\n${Api.base}/api/billing/export?format=csv&token=<login token>\n\nTally XML:\n${Api.base}/api/billing/export?format=tally&token=<login token>\n\nWeb portal se ek click mein download hota hai.', style: const TextStyle(height: 1.5)),
      ]));
}

class InvoiceSheet extends StatefulWidget {
  final int id; const InvoiceSheet({super.key, required this.id});
  @override
  State<InvoiceSheet> createState() => _InvoiceSheetState();
}

class _InvoiceSheetState extends State<InvoiceSheet> {
  final key = GlobalKey<LoaderState<Map>>(); String mode = 'cash'; final amt = TextEditingController(), ref = TextEditingController(); bool busy = false;
  Future<void> _pay(Map i) async {
    final v = double.tryParse(amt.text); if (v == null || v <= 0) { toast(context, I18n.t('Enter amount'), error: true); return; }
    setState(() => busy = true);
    try { await Api.post('/api/invoices/${i['id']}/pay', {'payments': [{'mode': mode, 'amount': v, 'ref': ref.text}]}); amt.clear(); ref.clear(); key.currentState?.reload(); if (mounted) toast(context, I18n.t('Payment recorded')); }
    on ApiError catch (e) { if (mounted) toast(context, e.message, error: true); }
    if (mounted) setState(() => busy = false);
  }
  Future<void> _discount(Map i) async {
    final a = TextEditingController(), o = TextEditingController(); String? hint;
    await showDialog(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) => AlertDialog(title: const Text('Discount (OTP approval)'), content: Column(mainAxisSize: MainAxisSize.min, children: [
      TextField(controller: a, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Discount ₹')),
      if (hint != null) ...[const SizedBox(height: 8), Text(hint!, style: const TextStyle(color: kAccent, fontWeight: FontWeight.w700)), TextField(controller: o, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Admin OTP'))],
    ]), actions: [FilledButton(onPressed: () async {
      try {
        if (hint == null) { final r = await Api.post('/api/invoices/${i['id']}/discount-otp', {'amount': double.tryParse(a.text) ?? 0}); set(() => hint = r['demo_otp'] != null ? 'Demo OTP: ${r['demo_otp']}' : r['message']); }
        else { await Api.post('/api/invoices/${i['id']}/discount', {'otp': o.text}); if (ctx.mounted) Navigator.pop(ctx); key.currentState?.reload(); }
      } on ApiError catch (e) { if (ctx.mounted) toast(ctx, e.message, error: true); }
    }, child: Text(hint == null ? 'OTP maangein' : 'Apply'))])));
  }
  @override
  Widget build(BuildContext context) => Scaffold(backgroundColor: Colors.white, appBar: AppBar(title: Text('Invoice #${widget.id}'), leading: IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context))),
        body: Loader<Map>(key: key, load: () async => Map.from(await Api.get('/api/invoices/${widget.id}')), builder: (c, i, r) {
          final items = i['items'] as List; final due = (i['total'] as num) - (i['paid'] as num);
          return ListView(padding: const EdgeInsets.all(16), children: [
            Row(children: [Expanded(child: Text(i['patient_name'] ?? 'Walk-in', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800))), Pill(i['status'])]),
            Text(i['clinic']?['name'] ?? '', style: const TextStyle(color: kMuted)), const Divider(height: 24),
            for (final x in items) Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Row(children: [Expanded(child: Text('${x['desc']}  x${x['qty']}')), Text(inr(x['amount']), style: const TextStyle(fontWeight: FontWeight.w700))])),
            const Divider(height: 24),
            kv('Subtotal', inr(i['subtotal'])), kv('GST', inr(i['gst'])), if ((i['discount'] as num) > 0) kv('Discount', '-${inr(i['discount'])}'),
            Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Row(children: [const Text('Total', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)), const Spacer(), Text(inr(i['total']), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: kBrand))])),
            kv('Paid', inr(i['paid'])), kv('Baaki', inr(due)),
            for (final p in (i['payments'] as List)) Text('  • ${p['mode']} ${inr(p['amount'])}${p['ref'] != null && p['ref'] != '' ? ' (${p['ref']})' : ''}', style: const TextStyle(color: kMuted, fontSize: 12)),
            if (due > 0.5) ...[
              const SizedBox(height: 14),
              Wrap(spacing: 8, children: [for (final m in const ['cash', 'upi', 'card', 'wallet']) ChoiceChip(label: Text(m.toUpperCase()), selected: mode == m, onSelected: (_) => setState(() { mode = m; if (amt.text.isEmpty) amt.text = due.toStringAsFixed(2); }))]),
              if (mode == 'upi') FutureBuilder(future: Api.get('/api/upi-qr/${i['id']}'), builder: (c, s) => s.hasData ? Center(child: Padding(padding: const EdgeInsets.all(12), child: Column(children: [QrImageView(data: (s.data as Map)['upi_uri'], size: 170), Text(I18n.t('Scan and pay with UPI'), style: TextStyle(fontSize: 12, color: kMuted))]))) : const SizedBox()),
              const SizedBox(height: 8),
              Row(children: [Expanded(child: TextField(controller: amt, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: I18n.t('Amount (enter less to split)'), hintText: due.toStringAsFixed(2)))), if (mode != 'cash') ...[const SizedBox(width: 10), Expanded(child: TextField(controller: ref, decoration: const InputDecoration(labelText: 'Ref / UTR')))]]),
              const SizedBox(height: 12), FilledButton(onPressed: busy ? null : () => _pay(i), child: Text(I18n.t('Take payment'))),
              if (Api.role == 'reception') TextButton(onPressed: () => _discount(i), child: const Text('Discount (OTP)')),
            ],
          ]);
        }),
      );
}
