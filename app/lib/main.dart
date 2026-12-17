import 'package:flutter/material.dart';
import 'core.dart';
import 'screens/reception.dart';
import 'screens/nurse.dart';
import 'screens/doctor.dart';
import 'screens/pharmacy_lab.dart';
import 'screens/admin.dart';
import 'screens/live.dart';
import 'screens/payroll.dart';
import 'screens/liveflow.dart';
import 'screens/patient.dart';
import 'screens/patient_home.dart';
import 'screens/common.dart';
import 'screens/language.dart';
import 'i18n.dart';
import 'design.dart';
import 'package:url_launcher/url_launcher.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Api.load();
  await I18n.load();
  runApp(const YashClinicApp());
}

class YashClinicApp extends StatelessWidget {
  const YashClinicApp({super.key});
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
        valueListenable: I18n.rev,
        builder: (context, _, __) => MaterialApp(
          title: 'Yash Clinic', debugShowCheckedModeBanner: false, theme: buildTheme(),
          // Urdu reads right to left; every other language keeps the LTR layout.
          // The key rebuilds the screens when the language changes, so a switch
          // applies immediately instead of after the next navigation.
          builder: (context, child) => KeyedSubtree(
            key: ValueKey('lang-${I18n.code}'),
            child: Directionality(
              textDirection: I18n.isRtl ? TextDirection.rtl : TextDirection.ltr,
              child: child ?? const SizedBox.shrink(),
            ),
          ),
          home: const Gate(),
        ),
      );
}

class Gate extends StatefulWidget {
  const Gate({super.key});
  @override
  State<Gate> createState() => _GateState();
}

class _GateState extends State<Gate> {
  bool? ok;
  bool pickLang = false;
  bool splashDone = false;
  @override
  void initState() {
    super.initState();
    pickLang = !I18n.chosen; // first launch: ask for the language after the splash
    _check();
    Future.delayed(const Duration(milliseconds: 1400), () { if (mounted) setState(() => splashDone = true); });
  }
  Future<void> _check() async {
    if (Api.token == null) { setState(() => ok = false); return; }
    try { await Api.get('/api/me'); setState(() => ok = true); } on ApiError catch (e) { setState(() => ok = e.status == null ? true : false); }
  }
  void _onLogin() => setState(() => ok = true);
  void _onLogout() async { await Api.logout(); setState(() => ok = false); }
  @override
  Widget build(BuildContext context) {
    if (ok == null || !splashDone) return const Splash();
    if (pickLang) return LanguageScreen(onDone: () => setState(() => pickLang = false));
    if (ok == false) return LoginScreen(onLogin: _onLogin);
    return HomeShell(onLogout: _onLogout);
  }
}

class Splash extends StatelessWidget {
  const Splash({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.white,
        body: Container(decoration: const BoxDecoration(gradient: kGradient), child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: const [
          LogoMark(size: 84, light: true), SizedBox(height: 18),
          Text('Yash Clinic', style: TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w800)),
          SizedBox(height: 22), SizedBox(width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 3, color: Colors.white)),
        ]))),
      );
}

class LogoMark extends StatelessWidget {
  final double size; final bool light;
  const LogoMark({super.key, this.size = 56, this.light = false});
  @override
  Widget build(BuildContext context) => SizedBox(
        width: size, height: size,
        child: CustomPaint(painter: _LogoPainter(light: light)),
      );
}

/// Brand mark: a stethoscope cradling a medical plus, on a rounded blue badge.
class _LogoPainter extends CustomPainter {
  final bool light;
  _LogoPainter({required this.light});
  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 100.0;
    final rect = Offset.zero & size;
    final badge = Paint();
    if (light) {
      badge.color = Colors.white;
    } else {
      badge.shader = kGradient.createShader(rect);
    }
    canvas.drawRRect(RRect.fromRectAndRadius(rect, Radius.circular(27 * s)), badge);

    final mark = light ? kBrand : Colors.white;
    Paint stroke(double w) => Paint()
      ..color = mark
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * s
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // stethoscope earpieces
    canvas.drawLine(Offset(15 * s, 16 * s), Offset(21 * s, 26 * s), stroke(5.5));
    canvas.drawLine(Offset(27 * s, 16 * s), Offset(23 * s, 26 * s), stroke(5.5));
    // tubing
    canvas.drawPath(
        Path()
          ..moveTo(21 * s, 25 * s)
          ..lineTo(21 * s, 31 * s)
          ..cubicTo(21 * s, 52 * s, 24 * s, 64 * s, 37 * s, 71 * s)
          ..cubicTo(49 * s, 77 * s, 62 * s, 74 * s, 69 * s, 66 * s),
        stroke(6.5));
    // chest piece
    canvas.drawCircle(Offset(78 * s, 57 * s), 9 * s, stroke(6.5));
    // medical plus
    final fill = Paint()..color = mark;
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(34 * s, 37 * s, 32 * s, 12 * s), Radius.circular(3.5 * s)), fill);
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(44 * s, 27 * s, 12 * s, 32 * s), Radius.circular(3.5 * s)), fill);
  }
  @override
  bool shouldRepaint(_LogoPainter old) => old.light != light;
}

// ---------- Login ----------
class LoginScreen extends StatefulWidget {
  final VoidCallback onLogin;
  const LoginScreen({super.key, required this.onLogin});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final phone = TextEditingController(), pass = TextEditingController();
  bool busy = false, hide = true, signup = false;
  // patient sign-in without a password: reception code or ABHA
  String patientMode = 'code';
  final codeCtl = TextEditingController();
  final abhaCtl = TextEditingController();
  final abhaLast4 = TextEditingController();

  Future<void> _patientSignIn() async {
    if (Api.base.trim().isEmpty) { _serverDialog(); return; }
    setState(() => busy = true);
    try {
      if (patientMode == 'code') {
        final code = codeCtl.text.replaceAll(RegExp(r'[^0-9A-Za-z]'), '').toUpperCase();
        if (code.length != 10) { toast(context, t('The reception code is 10 characters'), error: true); setState(() => busy = false); return; }
        final r = await Api.post('/api/auth/patient-code', {'code': code});
        Api.token = r['token']; Api.user = Map<String, dynamic>.from(r['user']); await Api.saveSession();
      } else {
        if (abhaCtl.text.trim().length < 4 || abhaLast4.text.trim().length != 4) { toast(context, t('ABHA and the last 4 digits of your mobile'), error: true); setState(() => busy = false); return; }
        final r = await Api.post('/api/auth/abha', {'abha': abhaCtl.text.trim(), 'phone_last4': abhaLast4.text.trim()});
        Api.token = r['token']; Api.user = Map<String, dynamic>.from(r['user']); await Api.saveSession();
      }
      widget.onLogin();
    } on ApiError catch (e) { if (mounted) toast(context, e.message, error: true); }
    if (mounted) setState(() => busy = false);
  }

  final name = TextEditingController();

  @override
  void initState() {
    super.initState();
    if (Api.base.trim().isEmpty) WidgetsBinding.instance.addPostFrameCallback((_) => _serverDialog());
  }

  Future<void> _submit() async {
    if (Api.base.trim().isEmpty) { _serverDialog(); return; }
    if (phone.text.trim().length < 10 || pass.text.isEmpty) { toast(context, t('Mobile number and password required'), error: true); return; }
    setState(() => busy = true);
    try {
      if (signup) {
        if (name.text.trim().isEmpty) { toast(context, t('Enter your name'), error: true); setState(() => busy = false); return; }
        final r = await Api.post('/api/auth/patient-signup', {'name': name.text.trim(), 'phone': phone.text.trim(), 'password': pass.text});
        Api.token = r['token']; Api.user = Map<String, dynamic>.from(r['user']); await Api.saveSession();
      } else { await Api.login(phone.text.trim(), pass.text); }
      widget.onLogin();
    } on ApiError catch (e) { if (mounted) toast(context, e.message, error: true); }
    if (mounted) setState(() => busy = false);
  }

  void _quick(String p, String pw) { phone.text = p; pass.text = pw; _submit(); }

  void _serverDialog() {
    final c = TextEditingController(text: Api.base);
    showDialog(context: context, builder: (ctx) => AlertDialog(
      title: Text(t('Server address')),
      content: TextField(controller: c, decoration: const InputDecoration(hintText: 'https://...')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(t('Cancel'))),
        FilledButton(onPressed: () async {
          final v = c.text.trim().replaceAll(RegExp(r'/+$'), '');
          if (v.isEmpty) { toast(ctx, t('Address cannot be empty'), error: true); return; }
          Api.base = v.startsWith('http') ? v : 'https://$v';
          await Api.saveSession();
          if (ctx.mounted) Navigator.pop(ctx);
          if (mounted) setState(() {});
        }, child: Text(t('Save'))),
      ],
    ));
  }

  Widget _modeChip(String mode, String label) => InkWell(
        onTap: () => setState(() => patientMode = mode),
        borderRadius: BorderRadius.circular(11),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 9),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: patientMode == mode ? T.brand : Colors.white,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: patientMode == mode ? T.brand : T.line),
          ),
          child: Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: patientMode == mode ? Colors.white : T.ink2)),
        ),
      );

  Widget _form(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Text(signup ? t('Create a patient account') : t('Sign in to your clinic'), style: Tx.h1),
        const SizedBox(height: 4),
        Text(signup ? t('Your reports, prescriptions and bills in one place.') : t('Reception, doctors, pharmacy, lab and billing stay in sync.'), style: Tx.small),
        const SizedBox(height: 20),
        // patients: reception code or ABHA, no password to forget
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: T.brandSofter, borderRadius: BorderRadius.circular(18), border: Border.all(color: T.line)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              const IconChip(Icons.person_outline_rounded, color: T.brand, size: 32),
              const SizedBox(width: 10),
              Expanded(child: Text(t('Patient sign in'), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13.5, color: T.ink))),
            ]),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(child: _modeChip('code', t('Reception code'))),
              const SizedBox(width: 8),
              Expanded(child: _modeChip('abha', 'ABHA')),
            ]),
            const SizedBox(height: 10),
            if (patientMode == 'code') ...[
              TextField(controller: codeCtl, textCapitalization: TextCapitalization.characters, maxLength: 10,
                decoration: InputDecoration(hintText: '9876541234', counterText: '', prefixIcon: const Icon(Icons.key_rounded), labelText: t('10-character code')),
                onSubmitted: (_) => _patientSignIn()),
              const SizedBox(height: 4),
              Text(t('First 6 digits of your mobile + last 4 of Aadhaar, printed at reception.'), style: Tx.tiny),
            ] else ...[
              TextField(controller: abhaCtl, decoration: InputDecoration(hintText: '91-2345-6789-0123 or name@abdm', prefixIcon: const Icon(Icons.badge_outlined), labelText: t('ABHA number or address'))),
              const SizedBox(height: 8),
              TextField(controller: abhaLast4, keyboardType: TextInputType.number, maxLength: 4,
                decoration: InputDecoration(hintText: '4321', counterText: '', prefixIcon: const Icon(Icons.phone_iphone_rounded), labelText: t('Mobile last 4')),
                onSubmitted: (_) => _patientSignIn()),
            ],
            const SizedBox(height: 10),
            FilledButton.icon(
              onPressed: busy ? null : _patientSignIn,
              style: FilledButton.styleFrom(minimumSize: const Size(0, 46), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13))),
              icon: const Icon(Icons.login_rounded, size: 18),
              label: Text(t('Open my records'), style: const TextStyle(fontWeight: FontWeight.w800)),
            ),
          ]),
        ),
        const SizedBox(height: 16),
        Row(children: [const Expanded(child: Divider(color: T.line)), Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: Text(t('STAFF LOGIN'), style: Tx.label)), const Expanded(child: Divider(color: T.line))]),
        const SizedBox(height: 12),
        if (signup) ...[
          Field(label: t('Full name'), child: TextField(controller: name, decoration: InputDecoration(hintText: 'Asha Verma', prefixIcon: const Icon(Icons.person_outline)))),
        ],
        Field(label: t('Mobile number'), child: TextField(controller: phone, keyboardType: TextInputType.phone, maxLength: 10, decoration: InputDecoration(hintText: '98765 43210', prefixIcon: const Icon(Icons.phone_outlined), counterText: ''))),
        Field(label: t('Password'), child: TextField(controller: pass, obscureText: hide, onSubmitted: (_) => _submit(), decoration: InputDecoration(hintText: '••••••••', prefixIcon: const Icon(Icons.lock_outline), suffixIcon: IconButton(icon: Icon(hide ? Icons.visibility_off : Icons.visibility, size: 19), onPressed: () => setState(() => hide = !hide))))),
        const SizedBox(height: 6),
        FilledButton(
          onPressed: busy ? null : _submit,
          style: FilledButton.styleFrom(minimumSize: const Size(0, 52), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
          child: busy
              ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
              : Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Text(signup ? t('Create account') : t('Login'), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                  const SizedBox(width: 8), const Icon(Icons.arrow_forward_rounded, size: 18),
                ]),
        ),
        TextButton(onPressed: () => setState(() => signup = !signup), child: Text(signup ? t('Already have an account? Login') : t('New patient? Create an account'))),
        if (!signup) ...[
          const SizedBox(height: 6),
          Row(children: [const Expanded(child: Divider(color: T.line)), Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: Text(t('DEMO LOGIN (tap to fill)'), style: Tx.label)), const Expanded(child: Divider(color: T.line))]),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
            for (final d in const [
              ['Admin', '9000000001', 'admin123', Icons.admin_panel_settings_outlined],
              ['Doctor', '9000000002', 'doctor123', Icons.medical_services_outlined],
              ['Reception', '9000000005', 'desk123', Icons.support_agent],
              ['Nurse', '9000000006', 'nurse123', Icons.monitor_heart_outlined],
              ['Pharmacy', '9000000007', 'pharma123', Icons.medication_outlined],
              ['Lab', '9000000008', 'lab123', Icons.biotech_outlined],
              ['Patient', '9811111111', 'patient123', Icons.person_outline],
            ])
              _demoChip(d[0] as String, d[1] as String, d[2] as String, d[3] as IconData),
          ]),
        ],
        const SizedBox(height: 14),
        Center(child: TextButton.icon(onPressed: _serverDialog, icon: const Icon(Icons.dns_outlined, size: 16), label: Text(Api.base.isEmpty ? t('Set the clinic server address first') : Api.base.replaceFirst('https://', ''), style: const TextStyle(fontSize: 12)))),
      ]);

  Widget _demoChip(String label, String p, String pw, IconData icon) => InkWell(
        onTap: busy ? null : () => _quick(p, pw),
        borderRadius: BorderRadius.circular(30),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(color: T.brandSofter, borderRadius: BorderRadius.circular(30), border: Border.all(color: T.line)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(icon, size: 14, color: T.brand), const SizedBox(width: 6), Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: T.ink))]),
        ),
      );

  Widget _brandPanel() => Stack(fit: StackFit.expand, children: [
        Image.asset('assets/doctor-hero.png', fit: BoxFit.cover, alignment: Alignment.topCenter),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter, end: Alignment.bottomCenter,
              colors: [const Color(0xFF0B2C74).withValues(alpha: .82), const Color(0xFF0B2C74).withValues(alpha: .92), const Color(0xFF071E52)],
              stops: const [0, .45, 1],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(46),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.end, children: [
            Row(children: [
              const LogoMark(size: 44, light: true), const SizedBox(width: 13),
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Yash Clinic', style: TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w900, letterSpacing: -.4)),
                Text(t('OPD, diagnostics and billing'), style: TextStyle(color: Colors.white.withValues(alpha: .74), fontSize: 12)),
              ]),
            ]),
            const SizedBox(height: 34),
            Text(t('One clinic, one record.'), style: const TextStyle(color: Colors.white, fontSize: 42, height: 1.06, fontWeight: FontWeight.w900, letterSpacing: -1.6)),
            const SizedBox(height: 14),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Text(t('Every visit, prescription, lab report, bill and machine reading stays attached to the same patient file.'),
                  style: TextStyle(color: Colors.white.withValues(alpha: .82), fontSize: 15, height: 1.6)),
            ),
            const SizedBox(height: 30),
            for (final f in const [
              [Icons.timeline_rounded, 'Patient 360° history', 'Visits, vitals, reports and bills on one timeline'],
              [Icons.sensors_rounded, 'Machines write straight into the file', 'ECG, BP, analyzers, biometric, CCTV'],
              [Icons.verified_user_outlined, 'Clinical safety built in', 'Allergy checks, drug interaction warnings'],
            ])
              Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Row(children: [
                  Container(width: 38, height: 38, decoration: BoxDecoration(color: Colors.white.withValues(alpha: .14), borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.white.withValues(alpha: .18))), child: Icon(f[0] as IconData, color: Colors.white, size: 19)),
                  const SizedBox(width: 13),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(t(f[1] as String), style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w700)),
                    Text(t(f[2] as String), style: TextStyle(color: Colors.white.withValues(alpha: .64), fontSize: 11.5)),
                  ])),
                ]),
              ),
          ]),
        ),
      ]);

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 980;
    if (wide) {
      return Scaffold(
        backgroundColor: Colors.white,
        body: Row(children: [
          Expanded(flex: 11, child: _brandPanel()),
          Expanded(
            flex: 9,
            child: Container(
              color: Colors.white,
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 46, vertical: 40),
                  child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 400), child: _form(context)),
                ),
              ),
            ),
          ),
        ]),
      );
    }
    return Scaffold(
      backgroundColor: T.page,
      body: SafeArea(
        bottom: false,
        child: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SizedBox(
              height: 290,
              child: Stack(fit: StackFit.expand, children: [
                Image.asset('assets/doctor-hero.png', fit: BoxFit.cover, alignment: Alignment.topCenter),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter, end: Alignment.bottomCenter,
                      colors: [const Color(0xFF0B2C74).withValues(alpha: .55), const Color(0xFF0B2C74).withValues(alpha: .28), const Color(0xFF0B2C74).withValues(alpha: .88)],
                      stops: const [0, .5, 1],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          const LogoMark(size: 24, light: true), const SizedBox(width: 8),
                          const Text('Yash Clinic', style: TextStyle(color: T.ink, fontSize: 13.5, fontWeight: FontWeight.w900, letterSpacing: -.2)),
                        ]),
                      ),
                      const Spacer(),
                      InkWell(
                        borderRadius: BorderRadius.circular(20),
                        onTap: () async { await showLanguageSheet(context); if (mounted) setState(() {}); },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                          decoration: BoxDecoration(color: Colors.white.withValues(alpha: .22), borderRadius: BorderRadius.circular(20), border: Border.all(color: Colors.white.withValues(alpha: .3))),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            const Icon(Icons.translate, size: 13, color: Colors.white), const SizedBox(width: 5),
                            Text(I18n.current.native, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
                          ]),
                        ),
                      ),
                    ]),
                    const Spacer(),
                    Text(t('See a doctor today.'), style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w900, letterSpacing: -1, height: 1.08)),
                    const SizedBox(height: 6),
                    Text(t('One clinic, one patient record.'), style: TextStyle(color: Colors.white.withValues(alpha: .84), fontSize: 12.5, fontWeight: FontWeight.w600)),
                  ]),
                ),
              ]),
            ),
            Transform.translate(
              offset: const Offset(0, -22),
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 14),
                padding: const EdgeInsets.fromLTRB(18, 22, 18, 20),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(26), boxShadow: [BoxShadow(color: T.ink.withValues(alpha: .10), blurRadius: 30, offset: const Offset(0, 12))]),
                child: _form(context),
              ),
            ),
            const SizedBox(height: 10),
          ]),
        ),
      ),
    );
  }
}

// ---------- Role-based shell ----------
class NavItem {
  final String label; final IconData icon; final Widget page;
  NavItem(this.label, this.icon, this.page);
}

List<NavItem> navFor(String role) {
  switch (role) {
    case 'admin':
      return [NavItem(t('Dashboard'), Icons.dashboard_outlined, const AdminDashboard()), NavItem(t('Live flow'), Icons.timeline, const LiveFlowScreen()), NavItem(t('Reception'), Icons.support_agent, const ReceptionHome()), NavItem(t('Billing'), Icons.receipt_long_outlined, const BillingScreen()), NavItem(t('Staff & HR'), Icons.badge_outlined, const HrScreen()), NavItem(t('Payroll'), Icons.payments_outlined, const PayrollScreen()), NavItem(t('Devices'), Icons.sensors, const DeviceFleetScreen()), NavItem(t('CCTV'), Icons.videocam_outlined, const CctvScreen())];
    case 'reception':
      return [NavItem(t('Queue'), Icons.format_list_numbered, const ReceptionHome()), NavItem(t('Live flow'), Icons.timeline, const LiveFlowScreen()), NavItem(t('Billing'), Icons.receipt_long_outlined, const BillingScreen()), NavItem(t('Roster'), Icons.calendar_month_outlined, const MyWorkScreen()), NavItem(t('My pay'), Icons.account_balance_wallet_outlined, const MyPayScreen()), NavItem(t('CCTV'), Icons.videocam_outlined, const CctvScreen())];
    case 'nurse':
      return [NavItem(t('Triage'), Icons.monitor_heart_outlined, const NurseHome()), NavItem(t('Devices'), Icons.sensors, const DeviceFleetScreen()), NavItem(t('My Work'), Icons.checklist, const MyWorkScreen()), NavItem(t('My pay'), Icons.account_balance_wallet_outlined, const MyPayScreen())];
    case 'doctor':
      return [NavItem(t('Consult'), Icons.medical_services_outlined, const DoctorHome()), NavItem(t('Patients'), Icons.search, const PatientSearchScreen()), NavItem(t('Lab Results'), Icons.biotech_outlined, const LabScreen(readOnly: true)), NavItem(t('My Work'), Icons.person_outline, const MyWorkScreen()), NavItem(t('My pay'), Icons.account_balance_wallet_outlined, const MyPayScreen())];
    case 'pharmacy':
      return [NavItem(t('Orders'), Icons.medication_outlined, const PharmacyScreen()), NavItem(t('My Work'), Icons.person_outline, const MyWorkScreen()), NavItem(t('My pay'), Icons.account_balance_wallet_outlined, const MyPayScreen())];
    case 'lab':
      return [NavItem(t('Lab'), Icons.biotech_outlined, const LabScreen()), NavItem(t('Devices'), Icons.sensors, const DeviceFleetScreen()), NavItem(t('My Work'), Icons.person_outline, const MyWorkScreen()), NavItem(t('My pay'), Icons.account_balance_wallet_outlined, const MyPayScreen())];
    case 'patient':
      return [NavItem(t('Home'), Icons.home_outlined, const PatientHome()), NavItem(t('Book'), Icons.event_available_outlined, const BookScreen()), NavItem(t('Health Locker'), Icons.folder_special_outlined, const HealthLocker()), NavItem(t('Bills'), Icons.receipt_long_outlined, const PatientBills())];
    default:
      return [NavItem(t('My Work'), Icons.person_outline, const MyWorkScreen()), NavItem(t('My pay'), Icons.account_balance_wallet_outlined, const MyPayScreen())];
  }
}

String _today() {
  const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final n = DateTime.now();
  return '${n.day} ${m[n.month - 1]} ${n.year}';
}

class HomeShell extends StatefulWidget {
  final VoidCallback onLogout;
  const HomeShell({super.key, required this.onLogout});
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int i = 0;
  @override
  Widget build(BuildContext context) {
    final items = navFor(Api.role);
    final u = Api.user ?? {};
    final name = (u['name'] ?? 'User').toString();
    final wide = MediaQuery.sizeOf(context).width >= 1020;

    if (wide) {
      return Scaffold(
        backgroundColor: T.page,
        body: Row(children: [
          Container(
            width: 250,
            decoration: const BoxDecoration(color: Colors.white, border: Border(right: BorderSide(color: T.line))),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 22, 18, 18),
                child: Row(children: [
                  const LogoMark(size: 38, light: true), const SizedBox(width: 11),
                  const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Yash Clinic', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: T.ink, letterSpacing: -.3)),
                    Text('Indore • Main branch', style: TextStyle(fontSize: 10.5, color: T.muted)),
                  ])),
                ]),
              ),
              const Divider(height: 1, color: T.line),
              Padding(padding: const EdgeInsets.fromLTRB(18, 16, 18, 8), child: Text(Api.role.toUpperCase(), style: Tx.label)),
              Expanded(
                child: ListView(padding: const EdgeInsets.symmetric(horizontal: 12), children: [
                  for (var k = 0; k < items.length; k++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => setState(() => i = k),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                          decoration: BoxDecoration(
                            color: i == k ? T.brandSofter : Colors.transparent,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: i == k ? T.brand.withValues(alpha: .22) : Colors.transparent),
                          ),
                          child: Row(children: [
                            Icon(items[k].icon, size: 19, color: i == k ? T.brand : T.muted),
                            const SizedBox(width: 11),
                            Expanded(child: Text(items[k].label, style: TextStyle(fontSize: 13.5, fontWeight: i == k ? FontWeight.w800 : FontWeight.w600, color: i == k ? T.brandDark : T.ink2))),
                            if (i == k) Container(width: 6, height: 6, decoration: const BoxDecoration(color: T.brand, shape: BoxShape.circle)),
                          ]),
                        ),
                      ),
                    ),
                  const SizedBox(height: 10),
                  const Divider(height: 24, color: T.line),
                  _railAction(Icons.tv_rounded, t('Waiting room board'), () => Navigator.push(context, MaterialPageRoute(builder: (_) => const BoardScreen()))),
                  _railAction(Icons.translate_rounded, t('Language'), () => showLanguageSheet(context)),
                  _railAction(Icons.open_in_new_rounded, t('Admin console on the web'), () => launchUrl(Uri.parse('${Api.base}/admin'), mode: LaunchMode.externalApplication)),
                ]),
              ),
              const Divider(height: 1, color: T.line),
              Padding(
                padding: const EdgeInsets.all(14),
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: T.brandSofter, borderRadius: BorderRadius.circular(14), border: Border.all(color: T.line)),
                  child: Row(children: [
                    Avatar(name, size: 34),
                    const SizedBox(width: 10),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(name, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: T.ink), maxLines: 1, overflow: TextOverflow.ellipsis),
                      Text(Api.role, style: Tx.tiny),
                    ])),
                    IconButton(tooltip: t('Logout'), onPressed: widget.onLogout, icon: const Icon(Icons.logout_rounded, size: 18, color: T.muted)),
                  ]),
                ),
              ),
            ]),
          ),
          Expanded(
            child: Column(children: [
              Container(
                height: 66,
                padding: const EdgeInsets.symmetric(horizontal: 22),
                decoration: const BoxDecoration(color: Colors.white, border: Border(bottom: BorderSide(color: T.line))),
                child: Row(children: [
                  Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                    Text(items[i].label, style: Tx.h2),
                    Text('Yash Clinic • Indore • ${_today()}', style: Tx.tiny),
                  ]),
                  const Spacer(),
                  InkWell(
                    borderRadius: BorderRadius.circular(30),
                    onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PatientSearchScreen())),
                    child: Container(
                      width: 280, height: 38,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(color: T.page, borderRadius: BorderRadius.circular(30), border: Border.all(color: T.line)),
                      child: Row(children: [
                        const Icon(Icons.search_rounded, size: 17, color: T.faint),
                        const SizedBox(width: 8),
                        Text(t('Search patient, UHID, phone'), style: Tx.tiny),
                        const Spacer(),
                        Container(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(5), border: Border.all(color: T.line)), child: Text('⌘K', style: Tx.tiny.copyWith(fontSize: 10))),
                      ]),
                    ),
                  ),
                  const SizedBox(width: 12),
                  IconButton(tooltip: t('Waiting room board'), onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const BoardScreen())), icon: const Icon(Icons.tv_rounded, size: 20, color: T.muted)),
                  IconButton(tooltip: t('Language'), onPressed: () => showLanguageSheet(context), icon: const Icon(Icons.translate_rounded, size: 20, color: T.muted)),
                  const SizedBox(width: 4),
                  PopupMenuButton<String>(
                    onSelected: (v) { if (v == 'out') widget.onLogout(); if (v == 'lang') showLanguageSheet(context); },
                    itemBuilder: (_) => [
                      PopupMenuItem(enabled: false, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(name, style: const TextStyle(fontWeight: FontWeight.w800, color: T.ink)), Text(Api.role.toUpperCase(), style: Tx.tiny)])),
                      const PopupMenuDivider(),
                      PopupMenuItem(value: 'lang', child: Row(children: [const Icon(Icons.translate, size: 18), const SizedBox(width: 8), Text(t('Language'))])),
                      PopupMenuItem(value: 'out', child: Row(children: [const Icon(Icons.logout, size: 18), const SizedBox(width: 8), Text(t('Logout'))])),
                    ],
                    child: Row(children: [
                      Avatar(name, size: 34),
                      const SizedBox(width: 8),
                      const Icon(Icons.expand_more_rounded, size: 18, color: T.muted),
                    ]),
                  ),
                ]),
              ),
              Expanded(child: IndexedStack(index: i, children: [for (final n in items) n.page])),
            ]),
          ),
        ]),
      );
    }

    return Scaffold(
      backgroundColor: T.page,
      appBar: AppBar(
        backgroundColor: Api.role == 'patient' ? T.page : null,
        elevation: 0, scrolledUnderElevation: 0,
        toolbarHeight: Api.role == 'patient' ? 52 : kToolbarHeight,
        title: Api.role == 'patient' ? const SizedBox.shrink() : Row(children: [const LogoMark(size: 30, light: true), const SizedBox(width: 10), Text(items[i].label)]),
        actions: [
          if (Api.role != 'patient') ...[
            IconButton(icon: const Icon(Icons.search), tooltip: t('Search patient'), onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PatientSearchScreen()))),
            IconButton(icon: const Icon(Icons.tv), tooltip: 'Waiting room board', onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const BoardScreen()))),
          ],
          IconButton(icon: const Icon(Icons.translate), tooltip: t('Language'), onPressed: () => showLanguageSheet(context)),
          PopupMenuButton<String>(
            icon: Avatar(name, size: 30, ring: false),
            onSelected: (v) { if (v == 'out') widget.onLogout(); if (v == 'lang') showLanguageSheet(context); },
            itemBuilder: (_) => [
              PopupMenuItem(enabled: false, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(name, style: const TextStyle(fontWeight: FontWeight.w800, color: T.ink)), Text(Api.role.toUpperCase(), style: Tx.tiny)])),
              const PopupMenuDivider(),
              PopupMenuItem(value: 'lang', child: Row(children: [const Icon(Icons.translate, size: 18), const SizedBox(width: 8), Text(t('Language'))])),
              PopupMenuItem(value: 'out', child: Row(children: [const Icon(Icons.logout, size: 18), const SizedBox(width: 8), Text(t('Logout'))])),
            ],
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: IndexedStack(index: i, children: [for (final n in items) n.page]),
      bottomNavigationBar: items.length < 2 ? null : NavigationBar(
        selectedIndex: i, onDestinationSelected: (v) => setState(() => i = v),
        destinations: [for (final n in items) NavigationDestination(icon: Icon(n.icon), label: n.label)],
      ),
    );
  }

  Widget _railAction(IconData icon, String label, VoidCallback onTap) => InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(children: [Icon(icon, size: 17, color: T.faint), const SizedBox(width: 10), Expanded(child: Text(label, style: Tx.small.copyWith(fontSize: 12), maxLines: 1, overflow: TextOverflow.ellipsis))]),
        ),
      );
}
