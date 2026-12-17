import 'dart:async';
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:signature/signature.dart';
import '../i18n.dart';
import '../core.dart';
import 'common.dart';

// ================= Reception home: live queue + quick actions =================
class ReceptionHome extends StatefulWidget {
  const ReceptionHome({super.key});
  @override
  State<ReceptionHome> createState() => _ReceptionHomeState();
}

class _ReceptionHomeState extends State<ReceptionHome> {
  final key = GlobalKey<LoaderState<Map>>(); Timer? t;
  @override
  void initState() { super.initState(); t = Timer.periodic(const Duration(seconds: 12), (_) => key.currentState?.reload()); }
  @override
  void dispose() { t?.cancel(); super.dispose(); }
  Future<Map> _load() async => {'appts': await Api.get('/api/appointments', {'date': todayStr()}), 'dash': await Api.get('/api/dashboard')};

  Future<void> _register() async {
    final r = await sheet<Map>(context, (c) => const RegisterPatientSheet(), full: true);
    if (r != null && mounted) { toast(context, '${r['name']} register ho gaye • ${r['uhid']}'); final book = await sheet<bool>(context, (c) => BookingSheet(patient: r), full: true); if (book == true) key.currentState?.reload(); }
  }
  Future<void> _walkin() async {
    Map? picked;
    await sheet(context, (c) => SizedBox(height: MediaQuery.of(c).size.height * .8, child: Column(children: [
      Padding(padding: EdgeInsets.all(16), child: Text(I18n.t('Select patient'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
      Expanded(child: PatientSearchScreen(onPick: (p) { picked = p; Navigator.pop(c); })),
    ])));
    if (picked != null && mounted) { final ok = await sheet<bool>(context, (c) => BookingSheet(patient: picked!), full: true); if (ok == true) key.currentState?.reload(); }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.transparent,
        floatingActionButton: FloatingActionButton.extended(onPressed: _register, backgroundColor: kAccent, foregroundColor: Colors.white, icon: Icon(Icons.person_add), label: Text(I18n.t('New patient'))),
        body: Loader<Map>(key: key, load: _load, builder: (c, d, reload) {
          final appts = (d['appts'] as List).where((a) => a['status'] != 'cancelled').toList(); final dash = d['dash'] as Map;
          return ListView(padding: const EdgeInsets.fromLTRB(14, 10, 14, 90), children: [
            GridView.count(crossAxisCount: 3, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), crossAxisSpacing: 10, mainAxisSpacing: 10, childAspectRatio: 1.05, children: [
              StatCard(I18n.t('Patients today'), '${dash['patients_today']}', Icons.groups), StatCard(I18n.t('In the queue'), '${dash['waiting']}', Icons.hourglass_bottom, color: kAccent), StatCard('Ho chuke', '${dash['completed']}', Icons.check_circle, color: const Color(0xFF1E8E3E)),
            ]),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(child: OutlinedButton.icon(onPressed: _walkin, icon: Icon(Icons.event_available), label: Text(I18n.t('Booking / Token')))),
              const SizedBox(width: 10),
              Expanded(child: OutlinedButton.icon(onPressed: () => sheet(context, (c) => const WalletSheet(), full: true), icon: const Icon(Icons.account_balance_wallet_outlined), label: const Text('Wallet'))),
            ]),
            Section(I18n.t('Queue today'), [
              if (appts.isEmpty) const Card(child: Padding(padding: EdgeInsets.all(20), child: Empty('Aaj abhi koi appointment nahi.\nt("New patient") se shuru karein.', icon: Icons.event_busy))),
              for (final a in appts) ApptTile(a: a, onChanged: reload),
            ]),
          ]);
        }),
      );
}

class ApptTile extends StatelessWidget {
  final Map a; final VoidCallback onChanged;
  const ApptTile({super.key, required this.a, required this.onChanged});
  Future<void> _act(BuildContext c, String path, [Map? body]) async {
    try { await Api.post(path, body ?? {}); onChanged(); } on ApiError catch (e) { if (c.mounted) toast(c, e.message, error: true); }
  }
  @override
  Widget build(BuildContext context) {
    final st = a['status'] as String;
    return Card(child: Padding(padding: const EdgeInsets.all(12), child: Row(children: [
      Container(width: 50, height: 50, decoration: BoxDecoration(color: kBrand.withValues(alpha: .1), borderRadius: BorderRadius.circular(14)), alignment: Alignment.center, child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [const Text('TOKEN', style: TextStyle(fontSize: 8, color: kMuted, fontWeight: FontWeight.w700)), Text('${a['token']}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: kBrand))])),
      const SizedBox(width: 12),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [Flexible(child: Text(a['patient_name'], style: const TextStyle(fontWeight: FontWeight.w800), overflow: TextOverflow.ellipsis)), const SizedBox(width: 6), Priority(a['priority'])]),
        Text('${a['doctor_name']} • ${a['time']} • ${a['channel']}', style: const TextStyle(color: kMuted, fontSize: 12)),
        const SizedBox(height: 4), Pill(st),
      ])),
      if (st == 'booked') FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(0, 38), padding: const EdgeInsets.symmetric(horizontal: 14)), onPressed: () => _act(context, '/api/appointments/${a['id']}/checkin'), child: Text(I18n.t('Check-in'))),
      if (st == 'booked' || st == 'waiting' || st == 'triaged') PopupMenuButton<String>(
        onSelected: (v) { if (v == 'cancel') { _act(context, '/api/appointments/${a['id']}/cancel'); } else if (v == 'delay') { _act(context, '/api/appointments/${a['id']}/delay-alert', {'minutes': 15}); toast(context, 'Queue ko delay alert bhej diya'); } else { _act(context, '/api/appointments/${a['id']}/priority', {'priority': v}); } },
        itemBuilder: (_) => const [
          PopupMenuItem(value: 'emergency', child: Text('Priority: Emergency')), PopupMenuItem(value: 'senior', child: Text('Priority: Senior citizen')), PopupMenuItem(value: 'vip', child: Text('Priority: VIP')), PopupMenuItem(value: 'followup', child: Text('Priority: Follow-up')), PopupMenuItem(value: 'normal', child: Text('Priority: Normal')),
          PopupMenuDivider(), PopupMenuItem(value: 'delay', child: Text('Doctor delay alert (sabko)')), PopupMenuItem(value: 'cancel', child: Text('Cancel appointment')),
        ],
      ),
    ])));
  }
}

// ================= 1-click quick registration =================
class RegisterPatientSheet extends StatefulWidget {
  const RegisterPatientSheet({super.key});
  @override
  State<RegisterPatientSheet> createState() => _RegisterPatientSheetState();
}

class _RegisterPatientSheetState extends State<RegisterPatientSheet> {
  final phone = TextEditingController(), name = TextEditingController(), age = TextEditingController(), addr = TextEditingController();
  String gender = 'Male'; List existing = []; bool busy = false; Map? picked;
  Future<void> _lookup(String v) async {
    if (v.length != 10) { setState(() => existing = []); return; }
    try { final r = await Api.get('/api/patients/lookup', {'q': v}); if (mounted) setState(() => existing = r); } catch (_) {}
  }
  Future<void> _save() async {
    if (phone.text.length != 10 || name.text.trim().isEmpty) { toast(context, I18n.t('Name and a 10-digit mobile are required'), error: true); return; }
    setState(() => busy = true);
    try {
      final p = await Api.post('/api/patients', {'name': name.text.trim(), 'phone': phone.text, 'age': int.tryParse(age.text), 'gender': gender, 'address': addr.text.trim()});
      if (mounted) Navigator.pop(context, p);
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
          TextField(controller: addr, decoration: const InputDecoration(labelText: 'Address (optional)', prefixIcon: Icon(Icons.home_outlined))),
          const SizedBox(height: 22),
          FilledButton(onPressed: busy ? null : _save, child: busy ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white)) : Text(I18n.t('Register, then continue to booking'))),
        ]),
      );
}

// ================= Booking sheet: doctor -> slot/walk-in -> priority -> token =================
class BookingSheet extends StatefulWidget {
  final Map patient; final bool selfService;
  const BookingSheet({super.key, required this.patient, this.selfService = false});
  @override
  State<BookingSheet> createState() => _BookingSheetState();
}

class _BookingSheetState extends State<BookingSheet> {
  List doctors = []; Map? doc; List slots = []; String? slot; String priority = 'normal'; String date = todayStr(); final reason = TextEditingController(); bool busy = false, walkin = true;
  @override
  void initState() {
    super.initState();
    Api.get('/api/doctors').then((r) { if (mounted) setState(() { doctors = r; if (r.isNotEmpty) _pick(r.first); }); }).catchError((_) {});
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
      final a = await Api.post('/api/appointments', {'patient_id': widget.patient['id'], 'doctor_id': doc!['id'], 'date': date, 'time': walkin ? null : slot, 'priority': priority, 'reason': reason.text, 'channel': widget.selfService ? 'app' : 'walk-in'});
      if (!mounted) return;
      await showDialog(context: context, builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.check_circle, color: Color(0xFF1E8E3E), size: 54), const SizedBox(height: 8),
          const Text('Token mil gaya', style: TextStyle(fontSize: 14, color: kMuted)), Text('#${a['token']}', style: const TextStyle(fontSize: 56, fontWeight: FontWeight.w900, color: kBrand, height: 1.1)),
          Text('${a['doctor_name']}\n${a['date']} • ${a['time']} • ${a['room']}', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 6), const Text('WhatsApp/SMS confirmation bhej diya gaya', style: TextStyle(fontSize: 12, color: kMuted)),
        ]),
        actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Done'))],
      ));
      if (mounted) Navigator.pop(context, true);
    } on ApiError catch (e) { if (mounted) toast(context, e.message, error: true); }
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
  Future<Map> _load() async => {'inv': await Api.get('/api/invoices', {'date': todayStr()}), 'rec': await Api.get('/api/billing/reconciliation'), 'claims': await Api.get('/api/upi-claims')};
  @override
  Widget build(BuildContext context) => Loader<Map>(key: key, load: _load, builder: (c, d, reload) {
        final inv = d['inv'] as List; final rec = d['rec'] as Map; final modes = (rec['by_mode'] as Map); final claims = List.from(d['claims'] ?? []);
        return ListView(padding: const EdgeInsets.all(14), children: [
          if (claims.isNotEmpty) Card(color: const Color(0xFFFFF4E5), child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [const Icon(Icons.qr_code_scanner, color: Color(0xFFE37400)), const SizedBox(width: 8), Text('${claims.length} UPI payment verify karni hai', style: const TextStyle(fontWeight: FontWeight.w800))]),
            Text(I18n.t('The patient says they paid. Match the UTR in the bank app before confirming.'), style: TextStyle(fontSize: 12, color: kMuted)),
            for (final cl in claims) Padding(padding: const EdgeInsets.only(top: 8), child: Row(children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('${cl['patient_name']} • ${inr(cl['amount'])}', style: const TextStyle(fontWeight: FontWeight.w700)), Text('Bill #${cl['invoice_id']} • UTR ${cl['utr']}', style: const TextStyle(fontSize: 12, color: kMuted))])),
              IconButton(tooltip: 'Reject', onPressed: () async { await Api.post('/api/upi-claims/${cl['id']}/decide', {'approve': false}); reload(); }, icon: const Icon(Icons.close, color: Color(0xFFB3261E))),
              FilledButton(onPressed: () async { await Api.post('/api/upi-claims/${cl['id']}/decide', {'approve': true}); if (c.mounted) toast(c, 'Payment confirm: bill paid'); reload(); }, child: const Text('Confirm')),
            ])),
          ]))),
          Card(color: kBrand, child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(I18n.t('Collected today'), style: TextStyle(color: Colors.white70)), Text(inr(rec['collected']), style: const TextStyle(color: Colors.white, fontSize: 34, fontWeight: FontWeight.w900)),
            Text('Billed ${inr(rec['billed'])} • Baaki ${inr(rec['outstanding'])} • ${rec['invoices']} bills', style: const TextStyle(color: Colors.white70, fontSize: 12)),
            if (modes.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Wrap(spacing: 8, children: [for (final e in modes.entries) Chip(label: Text('${e.key}: ${inr(e.value)}'), backgroundColor: Colors.white, visualDensity: VisualDensity.compact)])),
          ]))),
          Row(children: [
            Expanded(child: OutlinedButton.icon(onPressed: () async { try { await Api.post('/api/billing/close-shift', {}); if (c.mounted) toast(c, I18n.t('Shift closed')); reload(); } on ApiError catch (e) { if (c.mounted) toast(c, e.message, error: true); } }, icon: const Icon(Icons.lock_clock), label: Text(rec['closed'] == true ? 'Shift closed' : 'Close shift'))),
            const SizedBox(width: 10),
            Expanded(child: OutlinedButton.icon(onPressed: () => sheet(c, (x) => const ExportSheet()), icon: const Icon(Icons.file_download_outlined), label: const Text('Tally / Excel'))),
          ]),
          Section(I18n.t('Bills today'), [
            if (inv.isEmpty) Card(child: Padding(padding: EdgeInsets.all(20), child: Empty(I18n.t('No bills yet'), icon: Icons.receipt_long))),
            for (final i in inv) Card(child: ListTile(
              onTap: () async { await sheet(c, (x) => InvoiceSheet(id: i['id']), full: true); reload(); },
              leading: CircleAvatar(backgroundColor: kBrand.withValues(alpha: .1), child: Icon(i['kind'] == 'pharmacy' ? Icons.medication : Icons.receipt, color: kBrand, size: 20)),
              title: Text('#${i['id']} • ${i['patient_name'] ?? 'Walk-in'}', style: const TextStyle(fontWeight: FontWeight.w700)), subtitle: Text('${i['kind']} • ${inr(i['total'])}${i['paid'] > 0 && i['status'] != 'paid' ? ' • paid ${inr(i['paid'])}' : ''}'), trailing: Pill(i['status']))),
          ]),
        ]);
      });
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
