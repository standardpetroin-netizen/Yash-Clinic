import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'i18n.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

// ---------- Brand ----------
const kBrand = Color(0xFF0C4EA2); // royal blue, the reference palette
const kBlueSoft = Color(0xFFE3EEFB);
const kGradient = LinearGradient(colors: [Color(0xFF0C4EA2), Color(0xFF2E7BE6)], begin: Alignment.topLeft, end: Alignment.bottomRight);
const kBrandDark = Color(0xFF083A7A);
const kHeart = Color(0xFFE31C2D); // the crimson that carries the heart
const kAccent = Color(0xFFE31C2D); // the crimson that carries the heart
const kBg = Color(0xFFF4F8FF);
const kInk = Color(0xFF0A204B);
const kMuted = Color(0xFF6B7A99);
const kLine = Color(0xFFDCE8F7);

// Server URL: production default, overridable at build time or from the login screen.
/// Clinic server baked into the build. Overridable at login / in settings.
const String kDefaultServer = String.fromEnvironment('API_BASE', defaultValue: 'https://justdeal24x7.com');

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(seedColor: kBrand, primary: kBrand, secondary: kAccent, surface: Colors.white);
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    // Bundled Noto script fonts, so Hindi, Urdu, Tamil and the other languages
    // render on every device instead of falling back to empty boxes.
    fontFamilyFallback: const ['NotoDevanagari', 'NotoArabic', 'NotoBengali', 'NotoTamil', 'NotoTelugu', 'NotoKannada', 'NotoMalayalam', 'NotoGujarati', 'NotoGurmukhi', 'NotoOriya'],
    scaffoldBackgroundColor: kBg,
    appBarTheme: const AppBarTheme(
        backgroundColor: Colors.white, foregroundColor: kInk, elevation: 0, scrolledUnderElevation: 0, centerTitle: false,
        titleTextStyle: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: kInk),
        shape: Border(bottom: BorderSide(color: Color(0xFFE2E9F7)))),
    cardTheme: CardThemeData(
        color: Colors.white, elevation: 0, margin: const EdgeInsets.symmetric(vertical: 6),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: const BorderSide(color: Color(0xFFE2E9F7)))),
    inputDecorationTheme: InputDecorationTheme(
        filled: true, fillColor: Colors.white,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Color(0xFFD3DDF2))),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Color(0xFFD3DDF2))),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: kBrand, width: 2)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14)),
    filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
            backgroundColor: kBrand, minimumSize: const Size(0, 50),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15))),
    outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, 48), foregroundColor: kBrand, side: const BorderSide(color: kBrand),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)))),
    navigationBarTheme: NavigationBarThemeData(
        backgroundColor: Colors.white, indicatorColor: kBlueSoft, elevation: 0,
        surfaceTintColor: Colors.white,
        labelTextStyle: WidgetStateProperty.all(const TextStyle(fontSize: 11, fontWeight: FontWeight.w600))),
    chipTheme: ChipThemeData(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20))),
  );
}

// ---------- API ----------
class ApiError implements Exception {
  final String message;
  final int? status;
  final dynamic body;
  ApiError(this.message, {this.status, this.body});
  @override
  String toString() => message;
}

class Api {
  static String base = kDefaultServer;
  static String? token;
  static Map<String, dynamic>? user;
  static Map<String, dynamic>? clinic;

  /// On the web portal the API is same-origin, so prefer the page origin
  /// unless someone explicitly saved a different server.
  static String get _sameOrigin {
    if (!kIsWeb) return kDefaultServer;
    final o = Uri.base.origin;
    if (o.isEmpty || o.contains('localhost') || o.contains('127.0.0.1')) return kDefaultServer;
    return o;
  }

  static Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    base = p.getString('server') ?? _sameOrigin;
    token = p.getString('token');
    final u = p.getString('user');
    if (u != null) user = jsonDecode(u);
    final c = p.getString('clinic');
    if (c != null) clinic = jsonDecode(c);
  }

  static Future<void> saveSession() async {
    final p = await SharedPreferences.getInstance();
    await p.setString('server', base);
    if (token != null) await p.setString('token', token!);
    if (user != null) await p.setString('user', jsonEncode(user));
    if (clinic != null) await p.setString('clinic', jsonEncode(clinic));
  }

  static Future<void> logout() async {
    token = null; user = null;
    final p = await SharedPreferences.getInstance();
    await p.remove('token'); await p.remove('user');
  }

  /// Headers for authenticated image loads (captured readings, documents).
  static Map<String, String> get imageHeaders => {if (token != null) 'authorization': 'Bearer $token'};
  static Map<String, String> get _h => {'content-type': 'application/json', if (token != null) 'authorization': 'Bearer $token'};

  /// Swappable transport so tests can render real payload shapes offline.
  static http.Client httpClient = http.Client();

  static Future<dynamic> _handle(http.Response r) async {
    dynamic body;
    try { body = r.body.isEmpty ? null : jsonDecode(r.body); } catch (_) { body = r.body; }
    if (r.statusCode >= 200 && r.statusCode < 300) return body;
    if (r.statusCode == 401 && token != null) { await logout(); }
    final msg = body is Map && body['error'] != null ? body['error'].toString() : 'Server error (${r.statusCode})';
    throw ApiError(msg, status: r.statusCode, body: body);
  }

  /// Reads the clinic clock once and remembers the offset, so a phone whose own
  /// date is wrong still books into the real day. Silent on any failure.
  static Future<void> syncClinicClock() async {
    try {
      final r = await get('/api/public/time');
      if (r is! Map) return;
      final epoch = r['epoch'];
      if (epoch is num) {
        final skew = Duration(milliseconds: epoch.toInt() - DateTime.now().millisecondsSinceEpoch);
        if (skew.abs() > const Duration(minutes: 2)) clinicClockSkew = skew;
      }
      // The clinic's calendar day is India time. If this phone sits in another
      // timezone (or a wrong one), line the day up too, not just the clock.
      final serverDay = r['date'];
      if (serverDay is String && serverDay.length == 10) {
        final mine = DateTime.now().add(clinicClockSkew).toIso8601String().substring(0, 10);
        if (mine != serverDay) {
          final diff = DateTime.parse(serverDay).difference(DateTime.parse(mine));
          clinicClockSkew += Duration(days: diff.inDays);
        }
      }
    } catch (_) {}
  }

  static Future<dynamic> get(String path, [Map<String, String>? q]) async {
    try {
      final r = await httpClient.get(Uri.parse('$base$path').replace(queryParameters: q), headers: _h).timeout(const Duration(seconds: 20));
      return await _handle(r);
    } on ApiError { rethrow; } catch (e) { throw ApiError(I18n.t('Cannot reach the server. Check the internet.')); }
  }

  static Future<dynamic> post(String path, [Object? body]) async {
    try {
      final r = await httpClient.post(Uri.parse('$base$path'), headers: _h, body: jsonEncode(body ?? {})).timeout(const Duration(seconds: 25));
      return await _handle(r);
    } on ApiError { rethrow; } catch (e) { throw ApiError(I18n.t('Cannot reach the server. Check the internet.')); }
  }

  /// Raw bytes for an authenticated file (an uploaded prescription image, a capture).
  static Future<Uint8List?> raw(String url) async {
    try {
      final r = await httpClient.get(Uri.parse(url), headers: imageHeaders).timeout(const Duration(seconds: 25));
      if (r.statusCode != 200) return null;
      return r.bodyBytes;
    } catch (_) {
      return null;
    }
  }

  static Future<dynamic> delete(String path) async {
    try {
      final r = await httpClient.delete(Uri.parse('$base$path'), headers: _h).timeout(const Duration(seconds: 20));
      return await _handle(r);
    } on ApiError { rethrow; } catch (e) { throw ApiError(I18n.t('Cannot reach the server. Check the internet.')); }
  }

  static Future<dynamic> put(String path, [Object? body]) async {
    try {
      final r = await httpClient.put(Uri.parse('$base$path'), headers: _h, body: jsonEncode(body ?? {})).timeout(const Duration(seconds: 25));
      return await _handle(r);
    } on ApiError { rethrow; } catch (e) { throw ApiError(I18n.t('Cannot reach the server. Check the internet.')); }
  }

  static Future<bool> login(String phone, String password) async {
    final r = await post('/api/auth/login', {'phone': phone, 'password': password});
    token = r['token']; user = Map<String, dynamic>.from(r['user']); clinic = Map<String, dynamic>.from(r['clinic'] ?? {});
    await saveSession();
    return true;
  }

  static String get role => (user?['role'] ?? '').toString();
}

// ---------- helpers ----------
void toast(BuildContext c, String m, {bool error = false}) {
  ScaffoldMessenger.of(c).hideCurrentSnackBar();
  ScaffoldMessenger.of(c).showSnackBar(SnackBar(
      content: Text(m), behavior: SnackBarBehavior.floating,
      backgroundColor: error ? const Color(0xFFB3261E) : kInk,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))));
}

/// Indian digit grouping: 1,83,894 and 12,34,567.50
String inr(num? v) {
  final n = v ?? 0;
  final neg = n < 0;
  final fixed = n.abs().toStringAsFixed(n % 1 == 0 ? 0 : 2);
  final parts = fixed.split('.');
  var d = parts[0];
  if (d.length > 3) {
    final last3 = d.substring(d.length - 3);
    var rest = d.substring(0, d.length - 3);
    final groups = <String>[];
    while (rest.length > 2) { groups.insert(0, rest.substring(rest.length - 2)); rest = rest.substring(0, rest.length - 2); }
    if (rest.isNotEmpty) groups.insert(0, rest);
    d = '${groups.join(',')},$last3';
  }
  return '${neg ? '-' : ''}₹$d${parts.length > 1 ? '.${parts[1]}' : ''}';
}
/// How far the clinic server is ahead of this phone. A wrong handset clock used to
/// book tokens into 2020 and they never showed in today's queue.
Duration clinicClockSkew = Duration.zero;
DateTime clinicNow() => DateTime.now().add(clinicClockSkew);
String todayStr() => clinicNow().toIso8601String().substring(0, 10);

Color statusColor(String s) {
  switch (s) {
    case 'completed': case 'paid': case 'reported': case 'online': case 'dispensed': case 'approved': return const Color(0xFF1E8E3E);
    case 'in-consult': case 'partial': case 'collected': return const Color(0xFF0C4EA2);
    case 'waiting': case 'triaged': case 'pending': case 'ordered': case 'unpaid': case 'expiring': return const Color(0xFFE37400);
    case 'cancelled': case 'offline': case 'expired': case 'rejected': return const Color(0xFFB3261E);
    default: return kMuted;
  }
}

class Pill extends StatelessWidget {
  final String text; final Color? color;
  const Pill(this.text, {super.key, this.color});
  @override
  Widget build(BuildContext context) {
    final c = color ?? statusColor(text);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: c.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
      child: Text(text, style: TextStyle(color: c, fontSize: 11.5, fontWeight: FontWeight.w700)),
    );
  }
}

class Priority extends StatelessWidget {
  final String p; const Priority(this.p, {super.key});
  @override
  Widget build(BuildContext context) {
    if (p == 'normal') return const SizedBox.shrink();
    final m = {'emergency': const Color(0xFFB3261E), 'senior': const Color(0xFF7B1FA2), 'vip': kAccent, 'followup': const Color(0xFF0C4EA2)};
    return Pill(p.toUpperCase(), color: m[p] ?? kMuted);
  }
}

class StatCard extends StatelessWidget {
  final String label, value; final IconData icon; final Color? color; final VoidCallback? onTap;
  const StatCard(this.label, this.value, this.icon, {super.key, this.color, this.onTap});
  @override
  Widget build(BuildContext context) {
    final c = color ?? kBrand;
    return InkWell(
      onTap: onTap, borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: const Color(0xFFE2E9F7))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(padding: const EdgeInsets.all(8), decoration: BoxDecoration(color: c.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)), child: Icon(icon, color: c, size: 20)),
          const SizedBox(height: 10),
          Text(value, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: kInk)),
          Text(label, style: const TextStyle(fontSize: 12, color: kMuted)),
        ]),
      ),
    );
  }
}

class Section extends StatelessWidget {
  final String title; final Widget? trailing; final List<Widget> children;
  const Section(this.title, this.children, {super.key, this.trailing});
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.fromLTRB(4, 14, 4, 6), child: Row(children: [
          Expanded(child: Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: kInk))),
          if (trailing != null) trailing!,
        ])),
        ...children,
      ]);
}

class Empty extends StatelessWidget {
  final String text; final IconData icon;
  const Empty(this.text, {super.key, this.icon = Icons.inbox_outlined});
  @override
  Widget build(BuildContext context) => Center(child: Padding(padding: const EdgeInsets.all(32), child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 46, color: kMuted.withValues(alpha: 0.5)), const SizedBox(height: 10),
        Text(text, textAlign: TextAlign.center, style: const TextStyle(color: kMuted)),
      ])));
}

/// Generic async loader with pull-to-refresh and friendly error/retry.
class Loader<T> extends StatefulWidget {
  final Future<T> Function() load;
  final Widget Function(BuildContext, T, Future<void> Function() reload) builder;
  const Loader({super.key, required this.load, required this.builder});
  @override
  State<Loader<T>> createState() => LoaderState<T>();
}

class LoaderState<T> extends State<Loader<T>> {
  T? data; String? error; bool loading = true;
  @override
  void initState() { super.initState(); reload(); }
  Future<void> reload() async {
    if (data == null) setState(() { loading = true; error = null; });
    try { final d = await widget.load(); if (mounted) setState(() { data = d; loading = false; error = null; }); }
    catch (e) { if (mounted) setState(() { loading = false; error = e.toString(); }); }
  }
  @override
  Widget build(BuildContext context) {
    if (loading && data == null) return const Center(child: CircularProgressIndicator());
    if (error != null && data == null) {
      // A permission answer is not a failure: it means this desk belongs to another
      // role. Say that plainly and quietly, and never pretend the screen is broken.
      final denied = error!.toLowerCase().contains('access nahi') || error!.toLowerCase().contains('forbidden') || error!.contains('403');
      return Center(child: Padding(padding: const EdgeInsets.all(24), child: Container(
        constraints: const BoxConstraints(maxWidth: 420),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: kLine)),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(denied ? Icons.lock_outline_rounded : Icons.cloud_off_rounded, size: 34, color: denied ? kMuted : kMuted),
          const SizedBox(height: 10),
          Text(I18n.t(denied ? 'This desk belongs to another role' : 'Could not load this screen'),
              textAlign: TextAlign.center, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: kInk)),
          const SizedBox(height: 6),
          Text(
            denied
                ? I18n.t('Your code opens only the sections your role is allowed. Ask the admin if you need this one.')
                : error!,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12.5, height: 1.5, color: kMuted),
          ),
          const SizedBox(height: 14),
          OutlinedButton.icon(onPressed: reload, icon: const Icon(Icons.refresh_rounded, size: 18), label: Text(I18n.t('Try again'))),
        ]),
      )));
    }
    return RefreshIndicator(onRefresh: reload, child: widget.builder(context, data as T, reload));
  }
}

Future<T?> sheet<T>(BuildContext c, Widget Function(BuildContext) b, {bool full = false}) => showModalBottomSheet<T>(
      context: c, isScrollControlled: true, useSafeArea: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (ctx) => Padding(padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
          child: full ? SizedBox(height: MediaQuery.of(ctx).size.height * 0.92, child: b(ctx)) : b(ctx)));

Widget labeled(String l, Widget w) => Padding(padding: const EdgeInsets.only(bottom: 12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(l, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: kMuted)), const SizedBox(height: 5), w]));

Widget kv(String k, String? v) => Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(width: 110, child: Text(k, style: const TextStyle(color: kMuted, fontSize: 13))),
      Expanded(child: Text(v == null || v.isEmpty ? '-' : v, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13))),
    ]));
