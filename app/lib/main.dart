import 'package:flutter/material.dart';
import 'core.dart';
import 'screens/reception.dart';
import 'screens/nurse.dart';
import 'screens/doctor.dart';
import 'screens/pharmacy_lab.dart';
import 'screens/admin.dart';
import 'screens/liveflow.dart';
import 'screens/patient.dart';
import 'screens/common.dart';
import 'screens/language.dart';
import 'i18n.dart';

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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 26, horizontal: 20),
                  decoration: BoxDecoration(gradient: kGradient, borderRadius: BorderRadius.circular(24)),
                  child: Column(children: [
                    const LogoMark(size: 64, light: true), const SizedBox(height: 12),
                    const Text('Yash Clinic', textAlign: TextAlign.center, style: TextStyle(fontSize: 27, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: -.5)),
                    const SizedBox(height: 2),
                    Text(signup ? t('Create a patient account') : t('Clinic operations, all in one place'), textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70, fontSize: 13)),
                    const SizedBox(height: 10),
                    InkWell(
                      borderRadius: BorderRadius.circular(20),
                      onTap: () async { await showLanguageSheet(context); if (mounted) setState(() {}); },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(20)),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          const Icon(Icons.translate, size: 15, color: Colors.white),
                          const SizedBox(width: 6),
                          Text(I18n.current.native, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
                        ]),
                      ),
                    ),
                  ]),
                ),
                const SizedBox(height: 22),
                if (Api.base.trim().isEmpty) Container(
                  margin: const EdgeInsets.only(top: 18), padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: const Color(0xFFFFF4E5), borderRadius: BorderRadius.circular(12), border: Border.all(color: kAccent)),
                  child: Row(children: [
                    const Icon(Icons.dns_outlined, color: kAccent, size: 20), const SizedBox(width: 8),
                    Expanded(child: Text(t('Set the clinic server address first'), style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600))),
                    TextButton(onPressed: _serverDialog, child: const Text('Set')),
                  ])),
                const SizedBox(height: 28),
                if (signup) ...[TextField(controller: name, decoration: InputDecoration(labelText: t('Full name'), prefixIcon: Icon(Icons.person_outline))), const SizedBox(height: 12)],
                TextField(controller: phone, keyboardType: TextInputType.phone, maxLength: 10, decoration: InputDecoration(labelText: t('Mobile number'), prefixIcon: Icon(Icons.phone_outlined), counterText: '')),
                const SizedBox(height: 12),
                TextField(controller: pass, obscureText: hide, onSubmitted: (_) => _submit(), decoration: InputDecoration(labelText: t('Password'), prefixIcon: const Icon(Icons.lock_outline), suffixIcon: IconButton(icon: Icon(hide ? Icons.visibility_off : Icons.visibility), onPressed: () => setState(() => hide = !hide)))),
                const SizedBox(height: 20),
                FilledButton(onPressed: busy ? null : _submit, child: busy ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white)) : Text(signup ? t('Create account') : t('Login'))),
                TextButton(onPressed: () => setState(() => signup = !signup), child: Text(signup ? t('Already have an account? Login') : t('New patient? Create an account'))),
                if (!signup) ...[
                  const Divider(height: 32),
                  Text(t('DEMO LOGIN (tap to fill)'), textAlign: TextAlign.center, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: kMuted, letterSpacing: 1)),
                  const SizedBox(height: 10),
                  Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
                    for (final d in const [
                      ['Admin', '9000000001', 'admin123', Icons.admin_panel_settings],
                      ['Doctor', '9000000002', 'doctor123', Icons.medical_services],
                      ['Reception', '9000000005', 'desk123', Icons.support_agent],
                      ['Nurse', '9000000006', 'nurse123', Icons.monitor_heart],
                      ['Pharmacy', '9000000007', 'pharma123', Icons.medication],
                      ['Lab', '9000000008', 'lab123', Icons.biotech],
                      ['Patient', '9811111111', 'patient123', Icons.person],
                    ])
                      ActionChip(avatar: Icon(d[3] as IconData, size: 16, color: kBrand), label: Text(d[0] as String), onPressed: busy ? null : () => _quick(d[1] as String, d[2] as String)),
                  ]),
                ],
                const SizedBox(height: 18),
                Center(child: TextButton.icon(onPressed: _serverDialog, icon: const Icon(Icons.dns_outlined, size: 16), label: Text(t('Server settings'), style: TextStyle(fontSize: 12)))),
              ]),
            ),
          ),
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
      return [NavItem(t('Dashboard'), Icons.dashboard_outlined, const AdminDashboard()), NavItem(t('Live flow'), Icons.timeline, const LiveFlowScreen()), NavItem(t('Reception'), Icons.support_agent, const ReceptionHome()), NavItem(t('Staff & HR'), Icons.badge_outlined, const HrScreen()), NavItem(t('Devices'), Icons.sensors, const DevicesScreen()), NavItem(t('CCTV'), Icons.videocam_outlined, const CctvScreen())];
    case 'reception':
      return [NavItem(t('Queue'), Icons.format_list_numbered, const ReceptionHome()), NavItem(t('Live flow'), Icons.timeline, const LiveFlowScreen()), NavItem(t('Billing'), Icons.receipt_long_outlined, const BillingScreen()), NavItem(t('Roster'), Icons.calendar_month_outlined, const MyWorkScreen()), NavItem(t('CCTV'), Icons.videocam_outlined, const CctvScreen())];
    case 'nurse':
      return [NavItem(t('Triage'), Icons.monitor_heart_outlined, const NurseHome()), NavItem(t('Devices'), Icons.sensors, const DevicesScreen()), NavItem(t('My Work'), Icons.checklist, const MyWorkScreen())];
    case 'doctor':
      return [NavItem(t('Consult'), Icons.medical_services_outlined, const DoctorHome()), NavItem(t('Patients'), Icons.search, const PatientSearchScreen()), NavItem(t('Lab Results'), Icons.biotech_outlined, const LabScreen(readOnly: true)), NavItem(t('My Work'), Icons.person_outline, const MyWorkScreen())];
    case 'pharmacy':
      return [NavItem(t('Orders'), Icons.medication_outlined, const PharmacyScreen()), NavItem(t('My Work'), Icons.person_outline, const MyWorkScreen())];
    case 'lab':
      return [NavItem(t('Lab'), Icons.biotech_outlined, const LabScreen()), NavItem(t('Devices'), Icons.sensors, const DevicesScreen()), NavItem(t('My Work'), Icons.person_outline, const MyWorkScreen())];
    case 'patient':
      return [NavItem(t('Home'), Icons.home_outlined, const PatientHome()), NavItem(t('Book'), Icons.event_available_outlined, const BookScreen()), NavItem(t('Health Locker'), Icons.folder_special_outlined, const HealthLocker()), NavItem(t('Bills'), Icons.receipt_long_outlined, const PatientBills())];
    default:
      return [NavItem(t('My Work'), Icons.person_outline, const MyWorkScreen())];
  }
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
    return Scaffold(
      appBar: AppBar(
        title: Row(children: [const LogoMark(size: 30, light: true), const SizedBox(width: 10), Text(t(items[i].label))]),
        actions: [
          IconButton(icon: const Icon(Icons.tv), tooltip: 'Waiting room board', onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const BoardScreen()))),
          IconButton(icon: const Icon(Icons.translate), tooltip: t('Language'), onPressed: () => showLanguageSheet(context)),
          PopupMenuButton<String>(
            icon: CircleAvatar(radius: 15, backgroundColor: kBlueSoft, child: Text((u['name'] ?? '?').toString().substring(0, 1), style: const TextStyle(color: kBrand, fontWeight: FontWeight.w900))),
            onSelected: (v) { if (v == 'out') widget.onLogout(); if (v == 'lang') showLanguageSheet(context); },
            itemBuilder: (_) => [
              PopupMenuItem(enabled: false, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(u['name'] ?? '', style: const TextStyle(fontWeight: FontWeight.w700, color: kInk)), Text(Api.role.toUpperCase(), style: const TextStyle(fontSize: 11, color: kMuted))])),
              const PopupMenuDivider(),
              PopupMenuItem(value: 'lang', child: Row(children: [const Icon(Icons.translate, size: 18), const SizedBox(width: 8), Text(t('Language'))])),
              PopupMenuItem(value: 'out', child: Row(children: [const Icon(Icons.logout, size: 18), const SizedBox(width: 8), Text(t('Logout'))])),
            ],
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: IndexedStack(index: i, children: [for (final n in items) n.page]),
      bottomNavigationBar: items.length < 2 ? null : NavigationBar(
        selectedIndex: i, onDestinationSelected: (v) => setState(() => i = v),
        destinations: [for (final n in items) NavigationDestination(icon: Icon(n.icon), label: n.label)],
      ),
    );
  }
}
