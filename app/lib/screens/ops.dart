// Ops centre: the things a clinic owner has to do every week that used to live in
// a notebook - messages that must actually leave, money out, stock coming in,
// follow-ups that are due, insurance claims, machine calibration, backups and the
// exports a CA asks for. One screen, ten sections, all on the same palette.
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../core.dart';
import '../design.dart';
import '../i18n.dart';
import 'pushcheck.dart';
import 'ops2.dart';

/// A printable document or CSV, opened with the session token in the query so the
/// phone's browser or downloader can fetch it without extra headers.
Future<void> openDocUrl(BuildContext c, String path) => openDoc(c, path);

String docUrl(String path) {
  final t = Api.token ?? '';
  final sep = path.contains('?') ? '&' : '?';
  return '${Api.base}$path${sep}token=$t';
}

Future<void> openDoc(BuildContext c, String path, {String? label}) async {
  final uri = Uri.parse(docUrl(path));
  final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
  if (!ok) {
    final inApp = await launchUrl(uri, mode: LaunchMode.platformDefault);
    if (!inApp && c.mounted) toast(c, I18n.t('Could not open the document'), error: true);
  }
}

/// One section of the Ops centre, with the roles the server actually allows.
/// A role that has no business here never sees the chip, so nobody taps a tab
/// only to be told "Is role ko ye access nahi hai".
class OpsTabSpec {
  final String name;
  final List<String> roles;
  final Widget Function() build;
  const OpsTabSpec(this.name, this.roles, this.build);
}

/// The role map mirrors the auth([...]) list on every route behind each tab.
List<OpsTabSpec> opsTabsFor(String role) {
  final all = <OpsTabSpec>[
    const OpsTabSpec('Overview', ['admin'], _Overview.new),
    const OpsTabSpec('Messages', ['admin'], _Messages.new),
    const OpsTabSpec('Money', ['admin'], _Money.new),
    const OpsTabSpec('Pharmacy', ['admin', 'pharmacy'], _Pharmacy.new),
    const OpsTabSpec('Follow-ups', ['admin', 'doctor', 'nurse', 'reception'], _FollowUps.new),
    const OpsTabSpec('Claims', ['admin', 'reception'], _Claims.new),
    const OpsTabSpec('Equipment', ['admin', 'doctor', 'nurse', 'lab', 'pharmacy'], _Equipment.new),
    const OpsTabSpec('Backups', ['admin'], _Backups.new),
    const OpsTabSpec('Exports', ['admin'], _Exports.new),
    const OpsTabSpec('Security', ['admin'], _Security.new),
    const OpsTabSpec('Compliance', ['admin'], ComplianceTab.new),
    const OpsTabSpec('Quality', ['admin', 'doctor', 'lab'], QualityTab.new),
    const OpsTabSpec('Accounts', ['admin'], MoneyTruthTab.new),
    const OpsTabSpec('Growth', ['admin'], GrowthTab.new),
    const OpsTabSpec('Reliability', ['admin'], ReliabilityTab.new),
  ];
  final r = role.isEmpty ? 'admin' : role;
  return all.where((t) => t.roles.contains(r)).toList();
}

class OpsCenter extends StatefulWidget {
  const OpsCenter({super.key, this.initial = 0, this.initialTab});
  final int initial;
  /// Open a section by name, so filtering by role never shifts the wrong chip.
  final String? initialTab;
  @override
  State<OpsCenter> createState() => _OpsCenterState();
}

class _OpsCenterState extends State<OpsCenter> {
  late List<OpsTabSpec> tabs;
  late int tab;

  @override
  void initState() {
    super.initState();
    tabs = opsTabsFor(Api.role);
    if (tabs.isEmpty) tabs = opsTabsFor('admin');
    final wanted = widget.initialTab == null ? -1 : tabs.indexWhere((t) => t.name == widget.initialTab);
    tab = wanted >= 0 ? wanted : widget.initial.clamp(0, tabs.length - 1);
  }

  @override
  Widget build(BuildContext context) => PageScroll(children: [
        PageHead(
          crumb: I18n.t('Operations'),
          title: I18n.t('Ops centre'),
          sub: I18n.t('messages, money out, stock in, follow-ups, claims, backups and the CA exports'),
        ),
        const SizedBox(height: 14),
        SegTabs(
          items: [for (final t in tabs) I18n.t(t.name)],
          index: tab.clamp(0, tabs.length - 1),
          onChanged: (i) => setState(() => tab = i),
        ),
        const SizedBox(height: 16),
        tabs[tab.clamp(0, tabs.length - 1)].build(),
      ]);
}

Widget _row(String label, String value, {Color? color, IconData? icon}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(children: [
        if (icon != null) ...[Icon(icon, size: 16, color: color ?? T.muted), const SizedBox(width: 8)],
        Expanded(child: Text(label, style: Tx.small)),
        Text(value, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: color ?? T.ink)),
      ]),
    );

// --------------------------------------------------------------- overview ---
class _Overview extends StatelessWidget {
  const _Overview({super.key});
  @override
  Widget build(BuildContext context) => Loader<Map>(load: () async => Map.from(await Api.get('/api/ops/summary')), builder: (c, m, reload) {
        final msg = Map.from(m['messages'] ?? {});
        final money = Map.from(m['money'] ?? {});
        final ph = Map.from(m['pharmacy'] ?? {});
        final rc = Map.from(m['recalls'] ?? {});
        final channels = List.from(msg['channels'] ?? []);
        final notReady = channels.where((x) => !(x['ready'] == true)).map((x) => x['channel']).join(', ');
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (notReady.isNotEmpty)
            Banner2(
              title: I18n.t('Messages need a gateway'),
              text: '${I18n.t('Queued and waiting')}: ${msg['no_provider'] ?? 0}. ${I18n.t('Add credentials for')} $notReady ${I18n.t('to start delivering. Until then every message is kept, not lost.')}',
              icon: Icons.sms_failed_outlined,
              color: T.amber,
            ),
          if (notReady.isNotEmpty) const SizedBox(height: 14),
          LayoutBuilder(builder: (c, box) {
            final two = box.maxWidth > 720;
            final cards = [
              Surface(title: I18n.t('Messages'), sub: I18n.t('what left the clinic'), child: Column(children: [
                _row(I18n.t('Sent today'), '${msg['sent_today'] ?? 0}', color: T.green, icon: Icons.send_rounded),
                _row(I18n.t('Queued'), '${msg['queued'] ?? 0}', color: T.amber, icon: Icons.hourglass_bottom_rounded),
                _row(I18n.t('No gateway'), '${msg['no_provider'] ?? 0}', color: T.red, icon: Icons.sms_failed_outlined),
                _row(I18n.t('Failed'), '${msg['failed'] ?? 0}', color: T.red, icon: Icons.error_outline),
              ])),
              Surface(title: I18n.t('Money this month'), sub: I18n.t('collected minus spent'), child: Column(children: [
                _row(I18n.t('Collected'), inr(money['collected'] ?? 0), color: T.green),
                _row(I18n.t('Spent'), inr(money['expenses'] ?? 0), color: T.red),
                _row(I18n.t('Net'), inr(money['net'] ?? 0), color: (money['net'] ?? 0) >= 0 ? T.brand : T.red),
                _row(I18n.t('Still due from patients'), inr(money['due'] ?? 0), color: T.amber),
              ])),
              Surface(title: I18n.t('Stock'), sub: I18n.t('expiry and suppliers'), child: Column(children: [
                _row(I18n.t('Expiring in 90 days'), inr(ph['expiring_90d'] ?? 0), color: T.amber),
                _row(I18n.t('Payable to suppliers'), inr(ph['payables'] ?? 0), color: T.red),
              ])),
              Surface(title: I18n.t('People'), sub: I18n.t('who needs a nudge'), child: Column(children: [
                _row(I18n.t('Follow-ups due'), '${rc['due'] ?? 0}', color: T.brand),
                _row(I18n.t('Overdue'), '${rc['overdue'] ?? 0}', color: T.red),
                _row(I18n.t('Insurance claims open'), '${m['claims_pending'] ?? 0}', color: T.violet),
                _row(I18n.t('Open alarms'), '${m['alerts_open'] ?? 0}', color: T.red),
                _row(I18n.t('Backups on disk'), '${m['backups'] ?? 0}', color: T.green),
                _row(I18n.t('Background alarms'), m['push_configured'] == true ? I18n.t('on') : I18n.t('not set up'), color: m['push_configured'] == true ? T.green : T.amber),
              ])),
            ];
            if (!two) return Column(children: [for (final x in cards) Padding(padding: const EdgeInsets.only(bottom: 14), child: x)]);
            return Wrap(spacing: 14, runSpacing: 14, children: [for (final x in cards) SizedBox(width: (box.maxWidth - 14) / 2, child: x)]);
          }),
          const SizedBox(height: 6),
          Row(children: [
            OutlinedButton.icon(onPressed: reload, icon: const Icon(Icons.refresh_rounded, size: 18), label: Text(I18n.t('Refresh'))),
            const SizedBox(width: 10),
            FilledButton.icon(
              onPressed: () async {
                try {
                  final r = await Api.post('/api/jobs/daily', {});
                  toast(c, '${I18n.t('Daily job done')}: ${r['recalls_created']} ${I18n.t('recalls')}, ${r['no_shows_marked']} ${I18n.t('no-shows')}');
                  reload();
                } catch (e) { toast(c, '$e', error: true); }
              },
              icon: const Icon(Icons.play_arrow_rounded, size: 18),
              label: Text(I18n.t('Run the daily job now')),
            ),
          ]),
        ]);
      });
}

// --------------------------------------------------------------- messages ---
class _Messages extends StatelessWidget {
  const _Messages({super.key});
  @override
  Widget build(BuildContext context) => Loader<Map>(load: () async => {
        'stats': await Api.get('/api/messages/stats'),
        'rows': await Api.get('/api/messages'),
      }, builder: (c, m, reload) {
        final stats = Map.from(m['stats'] ?? {});
        final rows = List.from(m['rows'] ?? []);
        final channels = List.from(stats['channels'] ?? []);
        Color col(String? s) => s == 'sent' ? T.green : s == 'failed' ? T.red : s == 'no_provider' ? T.amber : T.brand;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Surface(
            title: I18n.t('Delivery channel'),
            sub: I18n.t('Firebase push only: free, and the phone rings even with the app closed. Nothing else is billed per message.'),
            action: Row(mainAxisSize: MainAxisSize.min, children: [
              OutlinedButton.icon(
                onPressed: () => _keysSheet(c, reload),
                icon: const Icon(Icons.vpn_key_outlined, size: 16),
                label: Text(I18n.t('Firebase keys')),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: () => _testSheet(c, reload),
                icon: const Icon(Icons.send_rounded, size: 16),
                label: Text(I18n.t('Send a test')),
              ),
            ]),
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              for (final ch in channels) Tag('${ch['channel']} • ${ch['ready'] == true ? I18n.t('ready') : I18n.t('needs keys')}', color: ch['ready'] == true ? T.green : T.amber, dot: true),
              Tag('${stats['total'] ?? 0} ${I18n.t('messages')}', color: T.brand),
            ]),
          ),
          const SizedBox(height: 14),
          const PushCheckCard(),
          const SizedBox(height: 14),
          Surface(
            title: I18n.t('Outbox'),
            sub: I18n.t('newest first, with the exact error the gateway returned'),
            child: rows.isEmpty
                ? Blank(title: I18n.t('Nothing has been queued yet'), icon: Icons.inbox_rounded)
                : Column(children: [
                    for (final r in rows.take(60))
                      Container(
                        padding: const EdgeInsets.symmetric(vertical: 9),
                        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: T.line))),
                        child: Row(children: [
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text('${r['to_phone']} • ${r['channel']}', style: Tx.small),
                              const SizedBox(height: 2),
                              Text('${r['body']}', maxLines: 2, overflow: TextOverflow.ellipsis, style: Tx.tiny),
                              if ((r['last_error'] ?? '') != '') Padding(padding: const EdgeInsets.only(top: 2), child: Text('${r['last_error']}', style: TextStyle(fontSize: 11, color: T.red))),
                            ]),
                          ),
                          const SizedBox(width: 8),
                          Tag('${r['status']}', color: col(r['status'] as String?)),
                          IconButton(
                            tooltip: I18n.t('Retry'),
                            onPressed: () async {
                              try { await Api.post('/api/messages/${r['id']}/retry', {}); reload(); } catch (e) { toast(c, '$e', error: true); }
                            },
                            icon: const Icon(Icons.refresh_rounded, size: 18),
                          ),
                        ]),
                      ),
                  ]),
          ),
        ]);
      });

void _keysSheet(BuildContext c, Future<void> Function() reload) async {
  final sa = TextEditingController();
  final apiKey = TextEditingController();
  final appId = TextEditingController();
  final projectId = TextEditingController();
  final senderId = TextEditingController();
  try {
    final s = Map.from(await Api.get('/api/messages/settings'));
    final push = Map.from(s['push'] ?? {});
    final cl = Map.from(push['client'] ?? {});
    appId.text = '${cl['appId'] ?? ''}';
    projectId.text = '${cl['projectId'] ?? ''}';
    senderId.text = '${cl['messagingSenderId'] ?? ''}';
  } catch (_) {}
  if (!c.mounted) return;
  await showModalBottomSheet(
    context: c,
    isScrollControlled: true,
    builder: (c2) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(c2).viewInsets.bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          SheetHead(
            title: I18n.t('Firebase push keys'),
            sub: I18n.t('Firebase is the only channel: free, and it reaches the phone with the app closed. Both values come from one Firebase project (console.firebase.google.com).'),
          ),
          const SizedBox(height: 8),
          Field(label: I18n.t('Service account JSON (server side)'), hint: I18n.t('Project settings > Service accounts > Generate new private key'), child: TextField(controller: sa, maxLines: 3, decoration: const InputDecoration(hintText: '{ "type": "service_account", ... }'))),
          Field(label: I18n.t('API key'), hint: I18n.t('Project settings > Your apps > Web/Android app'), child: TextField(controller: apiKey, decoration: const InputDecoration(hintText: 'AIza...'))),
          Field(label: I18n.t('App id'), child: TextField(controller: appId, decoration: const InputDecoration(hintText: '1:123456789:android:abc123'))),
          Field(label: I18n.t('Project id'), child: TextField(controller: projectId, decoration: const InputDecoration(hintText: 'yash-clinic'))),
          Field(label: I18n.t('Sender id'), child: TextField(controller: senderId, decoration: const InputDecoration(hintText: '123456789'))),
          const SizedBox(height: 6),
          FilledButton(
            onPressed: () async {
              try {
                final body = <String, dynamic>{};
                if (sa.text.trim().isNotEmpty) body['service_account'] = sa.text.trim();
                body['client'] = {
                  if (apiKey.text.trim().isNotEmpty) 'apiKey': apiKey.text.trim(),
                  if (appId.text.trim().isNotEmpty) 'appId': appId.text.trim(),
                  if (projectId.text.trim().isNotEmpty) 'projectId': projectId.text.trim(),
                  if (senderId.text.trim().isNotEmpty) 'messagingSenderId': senderId.text.trim(),
                };
                final r = Map.from(await Api.post('/api/messages/settings', body));
                if (c2.mounted) Navigator.pop(c2);
                reload();
                final warn = r['warning'] ?? r['next_step'];
                if (c.mounted) toast(c, warn != null ? '$warn' : I18n.t('Saved. Send a test to confirm.'), error: r['ready'] != true && warn != null);
              } catch (e) {
                if (c2.mounted) toast(c2, '$e', error: true);
              }
            },
            child: Text(I18n.t('Save Firebase keys')),
          ),
        ]),
      ),
    ),
  );
}

  void _testSheet(BuildContext c, Future<void> Function() reload) {
    final phone = TextEditingController(text: Api.user?['phone']?.toString() ?? '');
    final body = TextEditingController(text: 'Yash Clinic: aapka appointment kal 11:00 baje confirm hai.');
    showModalBottomSheet(
      context: c, isScrollControlled: true, backgroundColor: Colors.transparent,
      builder: (c2) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(c2).viewInsets.bottom),
        child: Surface(
          title: I18n.t('Send a test message'),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Field(label: I18n.t('Mobile number'), child: TextField(controller: phone, keyboardType: TextInputType.phone, decoration: const InputDecoration(hintText: '9905846149'))),
            Field(label: I18n.t('Message'), child: TextField(controller: body, maxLines: 3)),
            const SizedBox(height: 6),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () async {
                  try {
                    final r = await Api.post('/api/messages/test', {'phone': phone.text.trim(), 'body': body.text.trim()});
                    if (c2.mounted) Navigator.pop(c2);
                    toast(c, '${r['status']}${r['error'] != null ? ' · ${r['error']}' : ''}', error: r['status'] != 'sent');
                    reload();
                  } catch (e) { toast(c, '$e', error: true); }
                },
                icon: const Icon(Icons.send_rounded, size: 18),
                label: Text(I18n.t('Send')),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ money ---
class _Money extends StatelessWidget {
  const _Money({super.key});
  @override
  Widget build(BuildContext context) => Loader<Map>(load: () async => {
        'ov': await Api.get('/api/finance/overview'),
        'exp': await Api.get('/api/expenses'),
      }, builder: (c, m, reload) {
        final ov = Map.from(m['ov'] ?? {});
        final pnl = Map.from(ov['pnl'] ?? {});
        final rev = Map.from(pnl['revenue'] ?? {});
        final ex = Map.from(pnl['expenses'] ?? {});
        final byCat = Map.from(ex['by_category'] ?? {});
        final list = Map.from(m['exp'] ?? {});
        final rows = List.from(list['rows'] ?? []);
        final cats = List.from(list['categories'] ?? []);
        final entries = byCat.entries.toList()..sort((a, b) => (b.value as num).compareTo(a.value as num));
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Surface(
            title: I18n.t('This month'),
            sub: '${pnl['from'] ?? ''} → ${pnl['to'] ?? ''}',
            action: FilledButton.icon(
              onPressed: () => _expenseSheet(c, cats, reload),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: Text(I18n.t('Add expense')),
            ),
            child: Column(children: [
              _row(I18n.t('Billed'), inr(rev['billed'] ?? 0), icon: Icons.receipt_long_outlined),
              _row(I18n.t('Collected'), inr(rev['collected'] ?? 0), color: T.green, icon: Icons.south_west_rounded),
              _row(I18n.t('Spent'), inr(ex['total'] ?? 0), color: T.red, icon: Icons.north_east_rounded),
              _row(I18n.t('Net'), inr(pnl['net'] ?? 0), color: (pnl['net'] ?? 0) >= 0 ? T.green : T.red, icon: Icons.account_balance_wallet_outlined),
              _row(I18n.t('Margin'), '${pnl['margin_pct'] ?? 0}%', icon: Icons.percent_rounded),
            ]),
          ),
          const SizedBox(height: 14),
          Surface(title: I18n.t('Where the money went'), child: entries.isEmpty
              ? Blank(title: I18n.t('No expenses this month'), icon: Icons.savings_outlined)
              : Column(children: [for (final e in entries.take(10)) _row('${e.key}', inr(e.value as num), icon: Icons.circle_outlined)])) ,
          const SizedBox(height: 14),
          Surface(
            title: I18n.t('Expense book'),
            sub: I18n.t('every bill, with GST and mode'),
            child: rows.isEmpty
                ? Blank(title: I18n.t('Nothing recorded yet'), icon: Icons.receipt_outlined)
                : Column(children: [
                    for (final r in rows.take(40))
                      Container(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: T.line))),
                        child: Row(children: [
                          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text('${r['category']}', style: Tx.small),
                            Text('${r['date']} • ${r['vendor'] ?? '-'} • ${r['mode']}', style: Tx.tiny),
                          ])),
                          Text(inr((r['amount'] as num? ?? 0) + (r['gst'] as num? ?? 0)), style: TextStyle(fontWeight: FontWeight.w800, color: T.ink)),
                        ]),
                      ),
                  ]),
          ),
        ]);
      });

  void _expenseSheet(BuildContext c, List cats, Future<void> Function() reload) {
    final amount = TextEditingController();
    final vendor = TextEditingController();
    final gst = TextEditingController(text: '0');
    final note = TextEditingController();
    String cat = cats.isNotEmpty ? '${cats.first}' : 'Miscellaneous';
    String mode = 'cash';
    showModalBottomSheet(
      context: c, isScrollControlled: true, backgroundColor: Colors.transparent,
      builder: (c2) => StatefulBuilder(builder: (c2, setSt) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(c2).viewInsets.bottom),
        child: Surface(title: I18n.t('Add an expense'), child: Column(mainAxisSize: MainAxisSize.min, children: [
          Field(label: I18n.t('Amount'), child: TextField(controller: amount, keyboardType: TextInputType.number, decoration: const InputDecoration(hintText: '8200'))),
          Field(label: I18n.t('GST included'), child: TextField(controller: gst, keyboardType: TextInputType.number)),
          Field(label: I18n.t('Category'), child: DropdownButtonFormField<String>(
            initialValue: cat,
            items: [for (final x in cats) DropdownMenuItem(value: '$x', child: Text('$x'))],
            onChanged: (v) => setSt(() => cat = v ?? cat),
          )),
          Field(label: I18n.t('Paid by'), child: DropdownButtonFormField<String>(
            initialValue: mode,
            items: const [DropdownMenuItem(value: 'cash', child: Text('Cash')), DropdownMenuItem(value: 'upi', child: Text('UPI')), DropdownMenuItem(value: 'bank', child: Text('Bank')), DropdownMenuItem(value: 'card', child: Text('Card')), DropdownMenuItem(value: 'cheque', child: Text('Cheque'))],
            onChanged: (v) => setSt(() => mode = v ?? mode),
          )),
          Field(label: I18n.t('Vendor'), child: TextField(controller: vendor)),
          Field(label: I18n.t('Note'), child: TextField(controller: note)),
          const SizedBox(height: 6),
          SizedBox(width: double.infinity, child: FilledButton.icon(
            onPressed: () async {
              try {
                await Api.post('/api/expenses', {'amount': double.tryParse(amount.text) ?? 0, 'gst': double.tryParse(gst.text) ?? 0, 'category': cat, 'mode': mode, 'vendor': vendor.text.trim(), 'note': note.text.trim()});
                if (c2.mounted) Navigator.pop(c2);
                toast(c, I18n.t('Expense saved'));
                reload();
              } catch (e) { toast(c, '$e', error: true); }
            },
            icon: const Icon(Icons.check_rounded, size: 18), label: Text(I18n.t('Save')),
          )),
        ])),
      )),
    );
  }
}

// --------------------------------------------------------------- pharmacy ---
class _Pharmacy extends StatelessWidget {
  const _Pharmacy({super.key});
  @override
  Widget build(BuildContext context) => Loader<Map>(load: () async => {
        'pay': await Api.get('/api/pharmacy/payables'),
        'exp': await Api.get('/api/pharmacy/expiring', {'days': '120'}),
        'val': await Api.get('/api/pharmacy/stock-value'),
        'sup': await Api.get('/api/pharmacy/suppliers'),
      }, builder: (c, m, reload) {
        final val = Map.from(m['val'] ?? {});
        final exp = Map.from(m['exp'] ?? {});
        final expRows = List.from(exp['rows'] ?? []);
        final pay = Map.from(m['pay'] ?? {});
        final sups = List.from(m['sup'] ?? []);
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Surface(
            title: I18n.t('Stock value'),
            sub: I18n.t('at cost, with what is about to expire'),
            action: FilledButton.icon(
              onPressed: () => _receiveSheet(c, sups, reload),
              icon: const Icon(Icons.add_box_outlined, size: 18),
              label: Text(I18n.t('Receive stock')),
            ),
            child: Column(children: [
              _row(I18n.t('At cost'), inr(val['at_cost'] ?? 0), icon: Icons.inventory_2_outlined),
              _row(I18n.t('At MRP'), inr(val['at_mrp'] ?? 0), icon: Icons.sell_outlined),
              _row(I18n.t('Batches'), '${val['batches'] ?? 0}', icon: Icons.qr_code_2_rounded),
              _row(I18n.t('Already expired'), '${val['expired_batches'] ?? 0} • ${inr(val['expired_value'] ?? 0)}', color: T.red, icon: Icons.warning_amber_rounded),
              _row(I18n.t('Expiring in 120 days'), inr(exp['value'] ?? 0), color: T.amber, icon: Icons.schedule_rounded),
            ]),
          ),
          const SizedBox(height: 14),
          Surface(title: I18n.t('Payable to suppliers'), child: () {
            final rows = List.from(pay['suppliers'] ?? []);
            if (rows.isEmpty) return Blank(title: I18n.t('No supplier bills yet'), icon: Icons.storefront_outlined);
            return Column(children: [for (final r in rows) _row('${r['supplier'] ?? 'Supplier'} (${r['bills']} ${I18n.t('bills')})', inr(r['due'] ?? 0), color: T.red)]);
          }()),
          const SizedBox(height: 14),
          Surface(title: I18n.t('Near expiry'), sub: I18n.t('return these to the supplier before they die on the shelf'), child: expRows.isEmpty
              ? Blank(title: I18n.t('Nothing expiring soon'), icon: Icons.check_circle_outline)
              : Column(children: [
                  for (final r in expRows.take(25))
                    Container(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: T.line))),
                      child: Row(children: [
                        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('${r['name']} • ${r['batch_no']}', style: Tx.small),
                          Text('${I18n.t('expires')} ${r['expiry']} • ${r['qty']} ${I18n.t('left')}', style: Tx.tiny),
                        ])),
                        Tag('${r['days_left']} ${I18n.t('days')}', color: (r['days_left'] as num? ?? 99) < 0 ? T.red : T.amber),
                        const SizedBox(width: 8),
                        Text(inr(r['value'] ?? 0), style: const TextStyle(fontWeight: FontWeight.w800)),
                      ]),
                    ),
                ]),
          ),
        ]);
      });

  void _receiveSheet(BuildContext c, List sups, Future<void> Function() reload) {
    final name = TextEditingController();
    final batch = TextEditingController();
    final qty = TextEditingController(text: '100');
    final cost = TextEditingController();
    final mrp = TextEditingController();
    final expiry = TextEditingController(text: '${DateTime.now().year + 2}-12-31');
    final invoiceNo = TextEditingController();
    int? supplierId = sups.isNotEmpty ? sups.first['id'] as int : null;
    showModalBottomSheet(
      context: c, isScrollControlled: true, backgroundColor: Colors.transparent,
      builder: (c2) => StatefulBuilder(builder: (c2, setSt) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(c2).viewInsets.bottom),
        child: Surface(title: I18n.t('Receive stock (GRN)'), sub: I18n.t('stock now goes in with a batch and an expiry, so nothing is sold blind'), child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (sups.isNotEmpty)
            Field(label: I18n.t('Supplier'), child: DropdownButtonFormField<int>(
              initialValue: supplierId,
              items: [for (final s in sups) DropdownMenuItem(value: s['id'] as int, child: Text('${s['name']}'))],
              onChanged: (v) => setSt(() => supplierId = v),
            )),
          Field(label: I18n.t('Supplier invoice no.'), child: TextField(controller: invoiceNo)),
          Field(label: I18n.t('Medicine name'), child: TextField(controller: name, decoration: const InputDecoration(hintText: 'Amoxil 500'))),
          Row(children: [
            Expanded(child: Field(label: I18n.t('Batch'), child: TextField(controller: batch))),
            const SizedBox(width: 10),
            Expanded(child: Field(label: I18n.t('Expiry'), child: TextField(controller: expiry, decoration: const InputDecoration(hintText: '2027-09-30')))),
          ]),
          Row(children: [
            Expanded(child: Field(label: I18n.t('Qty'), child: TextField(controller: qty, keyboardType: TextInputType.number))),
            const SizedBox(width: 10),
            Expanded(child: Field(label: I18n.t('Cost / unit'), child: TextField(controller: cost, keyboardType: TextInputType.number))),
            const SizedBox(width: 10),
            Expanded(child: Field(label: I18n.t('MRP'), child: TextField(controller: mrp, keyboardType: TextInputType.number))),
          ]),
          const SizedBox(height: 6),
          SizedBox(width: double.infinity, child: FilledButton.icon(
            onPressed: () async {
              if (name.text.trim().isEmpty) { toast(c, I18n.t('Medicine name is required'), error: true); return; }
              try {
                final r = await Api.post('/api/pharmacy/purchases', {
                  'supplier_id': supplierId,
                  'invoice_no': invoiceNo.text.trim(),
                  'items': [{
                    'name': name.text.trim(),
                    'batch_no': batch.text.trim().isEmpty ? null : batch.text.trim(),
                    'expiry': expiry.text.trim(),
                    'qty': int.tryParse(qty.text) ?? 0,
                    'cost': double.tryParse(cost.text) ?? 0,
                    'mrp': double.tryParse(mrp.text) ?? 0,
                    'gst_pct': 12,
                  }],
                });
                if (c2.mounted) Navigator.pop(c2);
                toast(c, '${I18n.t('Stock received')} • ${inr(r['total'] ?? 0)}');
                reload();
              } catch (e) { toast(c, '$e', error: true); }
            },
            icon: const Icon(Icons.check_rounded, size: 18), label: Text(I18n.t('Save')),
          )),
        ])),
      )),
    );
  }
}

// -------------------------------------------------------------- follow-ups ---
class _FollowUps extends StatelessWidget {
  const _FollowUps({super.key});
  @override
  Widget build(BuildContext context) => Loader<Map>(load: () async => Map.from(await Api.get('/api/recalls', {'days': '14'})), builder: (c, m, reload) {
        final rows = List.from(m['rows'] ?? []);
        return Surface(
          title: I18n.t('Follow-ups due'),
          sub: '${m['overdue'] ?? 0} ${I18n.t('overdue')} • ${m['due_today'] ?? 0} ${I18n.t('today')}',
          child: rows.isEmpty
              ? Blank(title: I18n.t('Nobody is due'), body: I18n.t('Follow-up dates from consultations land here automatically.'), icon: Icons.event_available_outlined)
              : Column(children: [
                  for (final r in rows)
                    Container(
                      padding: const EdgeInsets.symmetric(vertical: 9),
                      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: T.line))),
                      child: Row(children: [
                        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('${r['name']} • ${r['uhid'] ?? ''}', style: Tx.small),
                          Text('${r['reason'] ?? ''} • ${I18n.t('due')} ${r['due_date']} • ${r['doctor'] ?? ''}', style: Tx.tiny),
                        ])),
                        IconButton(
                          tooltip: I18n.t('Send reminder'),
                          onPressed: () async {
                            try { await Api.post('/api/recalls/${r['id']}/contact', {}); toast(c, I18n.t('Reminder queued')); reload(); } catch (e) { toast(c, '$e', error: true); }
                          },
                          icon: const Icon(Icons.send_rounded, size: 18),
                        ),
                        IconButton(
                          tooltip: I18n.t('Mark done'),
                          onPressed: () async {
                            try { await Api.post('/api/recalls/${r['id']}/done', {}); reload(); } catch (e) { toast(c, '$e', error: true); }
                          },
                          icon: const Icon(Icons.check_circle_outline_rounded, size: 18),
                        ),
                      ]),
                    ),
                ]),
        );
      });
}

// ------------------------------------------------------------------ claims ---
class _Claims extends StatelessWidget {
  const _Claims({super.key});
  @override
  Widget build(BuildContext context) => Loader<Map>(load: () async => {
        'c': await Api.get('/api/claims'),
        's': await Api.get('/api/claims/summary'),
      }, builder: (c, m, reload) {
        final rows = List.from(Map.from(m['c'] ?? {})['rows'] ?? []);
        final s = Map.from(m['s'] ?? {});
        final totals = Map.from(s['totals'] ?? {});
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Surface(
            title: I18n.t('Insurance and TPA'),
            sub: I18n.t('pre-auth, claim, settlement'),
            action: FilledButton.icon(
              onPressed: () => _claimSheet(c, reload),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: Text(I18n.t('New claim')),
            ),
            child: Column(children: [
              _row(I18n.t('Claimed'), inr(totals['claimed'] ?? 0), icon: Icons.description_outlined),
              _row(I18n.t('Approved'), inr(totals['approved'] ?? 0), color: T.brand),
              _row(I18n.t('Settled'), inr(totals['settled'] ?? 0), color: T.green),
              _row(I18n.t('Open claims'), '${totals['pending'] ?? 0}', color: T.amber),
            ]),
          ),
          const SizedBox(height: 14),
          Surface(title: I18n.t('Claims'), child: rows.isEmpty
              ? Blank(title: I18n.t('No claims yet'), icon: Icons.shield_outlined)
              : Column(children: [
                  for (final r in rows)
                    Container(
                      padding: const EdgeInsets.symmetric(vertical: 9),
                      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: T.line))),
                      child: Row(children: [
                        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('${r['patient_name'] ?? ''} • ${r['insurer']}', style: Tx.small),
                          Text('${r['tpa'] ?? ''} • ${I18n.t('claimed')} ${inr(r['claimed'] ?? 0)} • ${I18n.t('approved')} ${inr(r['approved'] ?? 0)}', style: Tx.tiny),
                        ])),
                        Tag('${r['status']}'.replaceAll('_', ' '), color: r['status'] == 'settled' ? T.green : r['status'] == 'rejected' ? T.red : T.amber),
                        PopupMenuButton<String>(
                          onSelected: (v) async {
                            try { await Api.put('/api/claims/${r['id']}', {'status': v}); reload(); toast(c, v); } catch (e) { toast(c, '$e', error: true); }
                          },
                          itemBuilder: (c) => [
                            for (final st in ['preauth_pending', 'preauth_approved', 'submitted', 'query', 'approved', 'settled', 'rejected'])
                              PopupMenuItem(value: st, child: Text(st.replaceAll('_', ' '))),
                          ],
                        ),
                      ]),
                    ),
                ]),
          ),
        ]);
      });

  void _claimSheet(BuildContext c, Future<void> Function() reload) {
    final uhid = TextEditingController();
    final insurer = TextEditingController(text: 'Star Health');
    final tpa = TextEditingController(text: 'Medi Assist');
    final policy = TextEditingController();
    final claimed = TextEditingController();
    showModalBottomSheet(
      context: c, isScrollControlled: true, backgroundColor: Colors.transparent,
      builder: (c2) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(c2).viewInsets.bottom),
        child: Surface(title: I18n.t('New insurance claim'), child: Column(mainAxisSize: MainAxisSize.min, children: [
          Field(label: I18n.t('Patient UHID'), child: TextField(controller: uhid, decoration: const InputDecoration(hintText: 'YC-000001'))),
          Field(label: I18n.t('Insurer'), child: TextField(controller: insurer)),
          Field(label: I18n.t('TPA'), child: TextField(controller: tpa)),
          Field(label: I18n.t('Policy number'), child: TextField(controller: policy)),
          Field(label: I18n.t('Claim amount'), child: TextField(controller: claimed, keyboardType: TextInputType.number)),
          const SizedBox(height: 6),
          SizedBox(width: double.infinity, child: FilledButton.icon(
            onPressed: () async {
              try {
                final found = await Api.get('/api/patients/lookup', {'q': uhid.text.trim()});
                final list = List.from(found is Map ? (found['rows'] ?? found['patients'] ?? []) : found);
                if (list.isEmpty) { toast(c, I18n.t('No patient with that UHID'), error: true); return; }
                final pid = list.first['id'];
                await Api.post('/api/claims', {'patient_id': pid, 'insurer': insurer.text.trim(), 'tpa': tpa.text.trim(), 'policy_no': policy.text.trim(), 'claimed': double.tryParse(claimed.text) ?? 0});
                if (c2.mounted) Navigator.pop(c2);
                toast(c, I18n.t('Claim created'));
                reload();
              } catch (e) { toast(c, '$e', error: true); }
            },
            icon: const Icon(Icons.check_rounded, size: 18), label: Text(I18n.t('Save')),
          )),
        ])),
      ),
    );
  }
}

// --------------------------------------------------------------- equipment ---
class _Equipment extends StatelessWidget {
  const _Equipment({super.key});
  @override
  Widget build(BuildContext context) => Loader<Map>(load: () async => Map.from(await Api.get('/api/equipment')), builder: (c, m, reload) {
        final rows = List.from(m['rows'] ?? []);
        final attention = List.from(m['attention'] ?? []);
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (attention.isNotEmpty) ...[
            Banner2(title: I18n.t('Calibration or AMC due'), text: '${attention.length} ${I18n.t('machines need attention before they drift')}', icon: Icons.build_circle_outlined, color: T.amber),
            const SizedBox(height: 14),
          ],
          Surface(
            title: I18n.t('Machine register'),
            sub: I18n.t('calibration, AMC and warranty dates'),
            action: Row(mainAxisSize: MainAxisSize.min, children: [
              OutlinedButton.icon(
                onPressed: () async {
                  try { final r = await Api.post('/api/equipment/seed-from-devices', {}); toast(c, '${r['added']} ${I18n.t('added from connected devices')}'); reload(); } catch (e) { toast(c, '$e', error: true); }
                },
                icon: const Icon(Icons.sync_rounded, size: 16), label: Text(I18n.t('Import devices')),
              ),
            ]),
            child: rows.isEmpty
                ? Blank(title: I18n.t('No machines registered'), body: I18n.t('Import the machines already connected to the clinic, then add calibration dates.'), icon: Icons.precision_manufacturing_outlined)
                : Column(children: [
                    for (final r in rows)
                      Container(
                        padding: const EdgeInsets.symmetric(vertical: 9),
                        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: T.line))),
                        child: Row(children: [
                          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text('${r['name']} • ${r['make'] ?? ''} ${r['model'] ?? ''}', style: Tx.small),
                            Text('${I18n.t('calibration')} ${r['calibration_due'] ?? '-'} • ${I18n.t('AMC')} ${r['amc_till'] ?? '-'}', style: Tx.tiny),
                          ])),
                          if (r['calibration_alert'] != null) Tag('${r['calibration_alert']}', color: r['calibration_alert'] == 'overdue' ? T.red : T.amber),
                          const SizedBox(width: 8),
                          TextButton(
                            onPressed: () async {
                              try { await Api.post('/api/equipment/${r['id']}/calibrate', {}); toast(c, I18n.t('Calibrated today')); reload(); } catch (e) { toast(c, '$e', error: true); }
                            },
                            child: Text(I18n.t('Calibrated')),
                          ),
                        ]),
                      ),
                  ]),
          ),
        ]);
      });
}

// ----------------------------------------------------------------- backups ---
class _Backups extends StatelessWidget {
  const _Backups({super.key});
  @override
  Widget build(BuildContext context) => Loader<Map>(load: () async => Map.from(await Api.get('/api/admin/backups')), builder: (c, m, reload) {
        final rows = List.from(m['rows'] ?? []);
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Surface(
            title: I18n.t('Database backups'),
            sub: '${I18n.t('nightly at')} ${m['nightly'] ?? '02:00'} • ${I18n.t('keeps')} ${m['keep'] ?? 30}',
            action: FilledButton.icon(
              onPressed: () async {
                try { final r = await Api.post('/api/admin/backups', {}); toast(c, '${I18n.t('Backup created')} • ${r['bytes']} bytes'); reload(); } catch (e) { toast(c, '$e', error: true); }
              },
              icon: const Icon(Icons.backup_outlined, size: 18), label: Text(I18n.t('Back up now')),
            ),
            child: rows.isEmpty
                ? Blank(title: I18n.t('No backup yet'), body: I18n.t('The first nightly copy runs at 2 am, or take one now.'), icon: Icons.cloud_off_outlined)
                : Column(children: [
                    for (final r in rows.take(30))
                      Container(
                        padding: const EdgeInsets.symmetric(vertical: 9),
                        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: T.line))),
                        child: Row(children: [
                          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text('${r['name']}', style: Tx.tiny),
                            Text('${(r['bytes'] as num? ?? 0) ~/ 1024} KB • ${(r['meta'] ?? {})['counts'] ?? ''}', style: Tx.tiny),
                          ])),
                          IconButton(onPressed: () => openDoc(c, '/api/admin/backups/${r['name']}/download'), icon: const Icon(Icons.download_rounded, size: 18), tooltip: I18n.t('Download')),
                          IconButton(
                            tooltip: I18n.t('Restore this copy'),
                            onPressed: () async {
                              final ok = await showDialog<bool>(
                                context: c,
                                builder: (c2) => AlertDialog(
                                  title: Text(I18n.t('Restore this backup?')),
                                  content: Text(I18n.t('Every record created after this copy will be gone. A safety copy of the current database is taken first.')),
                                  actions: [
                                    TextButton(onPressed: () => Navigator.pop(c2, false), child: Text(I18n.t('Cancel'))),
                                    FilledButton(onPressed: () => Navigator.pop(c2, true), child: Text(I18n.t('Restore'))),
                                  ],
                                ),
                              );
                              if (ok != true) return;
                              try {
                                final res = await Api.post('/api/admin/backups/${r['name']}/restore', <String, dynamic>{'confirm': 'RESTORE'});
                                toast(c, '${I18n.t('Restored')} • ${res['safety_copy']}');
                                reload();
                              } catch (e) { toast(c, '$e', error: true); }
                            },
                            icon: const Icon(Icons.restore_rounded, size: 18),
                          ),
                        ]),
                      ),
                  ]),
          ),
        ]);
      });
}

// ----------------------------------------------------------------- exports ---
class _Exports extends StatelessWidget {
  const _Exports({super.key});
  @override
  Widget build(BuildContext context) {
    final month = todayStr().substring(0, 7);
    final items = <List<String>>[
      ['GSTR-1 summary (CSV)', '/api/finance/gstr1?month=$month&format=csv'],
      ['HSN summary (CSV)', '/api/finance/hsn?month=$month&format=csv'],
      ['TDS register (CSV)', '/api/finance/tds'],
      ['Day book (CSV)', '/api/finance/daybook.csv'],
      ['Expiring stock (CSV)', '/api/pharmacy/export/expiring.csv'],
      ['Insurance claims (CSV)', '/api/claims/export.csv'],
    ];
    return Surface(
      title: I18n.t('Exports for your CA'),
      sub: I18n.t('one tap, current month, ready to attach'),
      child: Column(children: [
        for (final x in items)
          Container(
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: T.line))),
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.download_rounded, color: T.brand),
              title: Text(x[0], style: Tx.small),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => openDoc(context, x[1]),
            ),
          ),
      ]),
    );
  }
}

// ---------------------------------------------------------------- security ---
class _Security extends StatelessWidget {
  const _Security({super.key});
  @override
  Widget build(BuildContext context) => Loader<Map>(load: () async => {
        's': await Api.get('/api/security/status'),
        'p': await Api.get('/api/push/status'),
      }, builder: (c, m, reload) {
        final s = Map.from(m['s'] ?? {});
        final p = Map.from(m['p'] ?? {});
        final recent = List.from(s['recent'] ?? []);
        final locks = List.from(s['locks'] ?? []);
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Surface(title: I18n.t('Login protection'), sub: I18n.t('failed attempts, lockouts, record views'), child: Column(children: [
            _row(I18n.t('Failed logins today'), '${s['failed_today'] ?? 0}', color: T.red, icon: Icons.gpp_bad_outlined),
            _row(I18n.t('Locked right now'), '${locks.length}', color: locks.isEmpty ? T.green : T.amber, icon: Icons.lock_clock_outlined),
            _row(I18n.t('Files encrypted at rest'), (Map.from(s['encryption'] ?? {})['enabled'] == true) ? I18n.t('yes') : I18n.t('no'), color: T.green, icon: Icons.enhanced_encryption_outlined),
            _row(I18n.t('Background alarms (FCM)'), p['configured'] == true ? I18n.t('on') : I18n.t('needs Firebase key'), color: p['configured'] == true ? T.green : T.amber, icon: Icons.notifications_active_outlined),
            _row(I18n.t('Devices registered for push'), '${p['devices'] ?? 0}', icon: Icons.phone_android_rounded),
          ])),
          const SizedBox(height: 14),
          Surface(title: I18n.t('Recent security events'), child: recent.isEmpty
              ? Blank(title: I18n.t('Nothing suspicious'), icon: Icons.verified_user_outlined)
              : Column(children: [
                  for (final r in recent.take(25))
                    Container(
                      padding: const EdgeInsets.symmetric(vertical: 7),
                      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: T.line))),
                      child: Row(children: [
                        Expanded(child: Text('${r['action']} • ${r['detail'] ?? ''}', style: Tx.tiny)),
                        Text('${r['created_at']}', style: Tx.tiny),
                      ]),
                    ),
                ])),
        ]);
      });
}
