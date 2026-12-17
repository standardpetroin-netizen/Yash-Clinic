import 'dart:async';
import 'package:flutter/material.dart';
import '../i18n.dart';
import '../core.dart';
import '../design.dart';
import 'ops.dart';
import 'live.dart';
import 'reception.dart' show InvoiceSheet;

// ======================= Pharmacy =======================
class PharmacyScreen extends StatefulWidget {
  const PharmacyScreen({super.key});
  @override
  State<PharmacyScreen> createState() => _PharmacyScreenState();
}

class _PharmacyScreenState extends State<PharmacyScreen> {
  int tab = 0;
  static const _tabs = ['Prescriptions', 'Inventory', 'Counter sale'];

  @override
  Widget build(BuildContext context) => Column(children: [
        Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 12),
          // Phone: the title keeps the full width and the three tabs move under it.
          // In one row on a 390px screen the tabs left the title 43px, so the
          // subtitle printed one word per line down the screen.
          child: LayoutBuilder(builder: (c, box) {
            final title = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(I18n.t('Pharmacy'), style: Tx.h1),
              Text(I18n.t('Dispense prescriptions, watch stock and bill at the counter'), style: Tx.tiny),
            ]);
            final tabs = SegTabs(items: [for (final t in _tabs) I18n.t(t)], index: tab, onChanged: (i) => setState(() => tab = i), scroll: box.maxWidth < 560);
            if (box.maxWidth < 560) {
              return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [title, const SizedBox(height: 10), tabs]);
            }
            return Row(children: [Expanded(child: title), const SizedBox(width: 12), tabs]);
          }),
        ),
        const Divider(height: 1, color: T.line),
        Expanded(child: IndexedStack(index: tab, children: const [_PharmOrders(), _Inventory(), _CounterSale()])),
      ]);
}

class _PharmOrders extends StatefulWidget {
  const _PharmOrders();
  @override
  State<_PharmOrders> createState() => _PharmOrdersState();
}

class _PharmOrdersState extends State<_PharmOrders> {
  final key = GlobalKey<LoaderState<List>>(); Timer? t;
  @override
  void initState() { super.initState(); t = Timer.periodic(const Duration(seconds: 10), (_) => key.currentState?.reload()); }
  @override
  void dispose() { t?.cancel(); super.dispose(); }

  Future<void> _dispense(Map o) async {
    final subs = <String, int>{};
    for (final it in (o['items'] as List)) {
      final s = await Api.get('/api/drugs/${it['drug_id']}/substitutes');
      if ((s as List).isNotEmpty && mounted) {
        final cheaper = s.first;
        final use = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
          title: Text(I18n.t('Generic substitute')),
          content: Text('${it['name']} ${I18n.t('can be replaced with')} ${cheaper['name']} (${cheaper['generic']}) ${I18n.t('at')} ${inr(cheaper['price'])}. ${I18n.t('Use it?')}'),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(I18n.t('No'))), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(I18n.t('Yes')))],
        ));
        if (use == true) subs['${it['drug_id']}'] = cheaper['id'];
      }
    }
    try {
      final r = await Api.post('/api/pharmacy/orders/${o['id']}/dispense', {'substitutions': subs});
      if (!mounted) return;
      if ((r['shortages'] as List).isNotEmpty) {
        toast(context, '${I18n.t('Short stock')}: ${(r['shortages'] as List).join(', ')}', error: true);
      } else {
        toast(context, '${I18n.t('Dispensed')} • ${inr(r['total'])}');
      }
      await sheet(context, (c) => InvoiceSheet(id: r['invoice_id']), full: true);
      key.currentState?.reload();
    } on ApiError catch (e) { if (mounted) toast(context, e.message, error: true); }
  }

  @override
  Widget build(BuildContext context) => Loader<Map>(key: key, load: () async {
        final orders = List.from(await Api.get('/api/pharmacy/orders'));
        Map inv = {};
        try { inv = Map.from(await Api.get('/api/pharmacy/inventory')); } catch (_) {}
        return {'orders': orders, 'inv': inv};
      }, builder: (c, m, r) {
        final l = List.from(m['orders'] as List);
        final inv = Map.from(m['inv'] as Map);
        final items = List.from(inv['items'] ?? []);
        final low = items.where((i) => (i['stock'] as num? ?? 0) <= (i['reorder_level'] as num? ?? 10)).toList();
        final stockValue = items.fold<double>(0, (a, i) => a + ((i['stock'] as num? ?? 0) * (i['price'] as num? ?? 0)).toDouble());
        final lines = l.fold<int>(0, (a, o) => a + ((o['items'] as List?)?.length ?? 0));
        return PageScroll(maxWidth: 1000, children: [
          LiveWall(compact: true, maxTiles: 4),
          const SizedBox(height: 16),
          PageHead(
            title: I18n.t('Prescriptions to dispense'),
            sub: '${l.length} ${I18n.t('waiting at the counter')}',
            actions: [OutlinedButton.icon(onPressed: () => key.currentState?.reload(), icon: const Icon(Icons.refresh_rounded, size: 18), label: Text(I18n.t('Refresh')))],
          ),
          Row(children: [
            Expanded(child: StatTile(label: I18n.t('To dispense'), value: '${l.length}', icon: Icons.receipt_long_outlined, color: T.amber, sub: '${lines} ${I18n.t('medicine lines')}')),
            const SizedBox(width: 12),
            Expanded(child: StatTile(label: I18n.t('Low stock'), value: '${low.length}', icon: Icons.inventory_2_outlined, color: low.isEmpty ? T.green : T.red, sub: low.isEmpty ? I18n.t('all items above reorder') : I18n.t('reorder today'))),
            const SizedBox(width: 12),
            Expanded(child: StatTile(label: I18n.t('Stock value'), value: inr(stockValue), icon: Icons.account_balance_wallet_outlined, color: T.brand, sub: '${items.length} ${I18n.t('items')}')),
          ]),
          const SizedBox(height: 16),
          if (l.isEmpty)
            Surface(child: Blank(title: I18n.t('Nothing pending'), body: I18n.t('A prescription reaches this counter the moment the doctor completes a visit.'), icon: Icons.medication_outlined))
          else
            for (final o in l)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Surface(
                  padding: const EdgeInsets.all(0),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Container(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                      decoration: const BoxDecoration(color: T.brandSofter, borderRadius: BorderRadius.vertical(top: Radius.circular(T.rLg))),
                      child: Row(children: [
                        Avatar('${o['patient_name']}', size: 40),
                        const SizedBox(width: 12),
                        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('${o['patient_name']}', style: Tx.h2),
                          Text('${o['uhid']} • ${(o['items'] as List).length} ${I18n.t('medicines')} • ${I18n.t('order')} #${o['id']}', style: Tx.tiny),
                        ])),
                        Tag('${o['status'] ?? 'pending'}', color: T.amber, dot: true),
                      ]),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(children: [
                        for (final i in (o['items'] as List))
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Row(children: [
                              const IconChip(Icons.medication_outlined, color: T.violet, size: 34),
                              const SizedBox(width: 10),
                              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text('${i['name']} ${i['strength'] ?? ''}', style: Tx.h3.copyWith(fontSize: 13)),
                                Text('${i['generic'] ?? ''}', style: Tx.tiny),
                              ])),
                              Tag('${i['dosage']} × ${i['days']}d', color: T.brand),
                              const SizedBox(width: 8),
                              SizedBox(width: 54, child: Text('qty ${i['qty']}', style: Tx.tiny, textAlign: TextAlign.right)),
                            ]),
                          ),
                        const SizedBox(height: 6),
                        Row(children: [
                          Expanded(child: Text('${I18n.t('Substitute suggestions and stock check run before billing')}', style: Tx.tiny)),
                          FilledButton.icon(onPressed: () => _dispense(o), icon: const Icon(Icons.inventory_2_outlined, size: 18), label: Text(I18n.t('Dispense & bill'))),
                        ]),
                      ]),
                    ),
                  ]),
                ),
              ),
        ]);
      });
}

class _Inventory extends StatefulWidget {
  const _Inventory();
  @override
  State<_Inventory> createState() => _InventoryState();
}

class _InventoryState extends State<_Inventory> {
  final key = GlobalKey<LoaderState<Map>>();
  String q = '';
  @override
  Widget build(BuildContext context) => Loader<Map>(key: key, load: () async => Map.from(await Api.get('/api/pharmacy/inventory')), builder: (c, d, reload) {
        final near = d['near_expiry'] as List;
        final low = d['low_stock'] as List;
        final batches = (d['batches'] as List).where((b) => q.isEmpty || '${b['name']}'.toLowerCase().contains(q.toLowerCase())).toList();
        final totalUnits = batches.fold<int>(0, (a, b) => a + ((b['qty'] as num?)?.toInt() ?? 0));
        return PageScroll(maxWidth: 1000, children: [
          PageHead(
            title: I18n.t('Stock'),
            sub: '$totalUnits ${I18n.t('units across')} ${batches.length} ${I18n.t('batches')}',
            actions: [
              if (low.isNotEmpty)
                FilledButton.icon(
                  onPressed: () async {
                    final p = await Api.post('/api/pharmacy/reorder');
                    if (!c.mounted) return;
                    showDialog(context: c, builder: (ctx) => AlertDialog(
                      title: Text(I18n.t('Auto reorder list')),
                      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                        for (final x in (p['purchase_order'] as List)) Text('• ${x['drug']}: ${x['suggested_qty']} ${I18n.t('units')}'),
                      ]),
                      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
                    ));
                  },
                  icon: const Icon(Icons.shopping_cart_checkout_rounded, size: 18),
                  label: Text(I18n.t('Build reorder list')),
                ),
            ],
          ),
          Row(children: [
            Expanded(child: StatTile(label: I18n.t('Near expiry'), value: '${near.length}', icon: Icons.hourglass_bottom_rounded, color: T.amber, sub: I18n.t('inside 90 days'))),
            const SizedBox(width: 12),
            Expanded(child: StatTile(label: I18n.t('Low stock'), value: '${low.length}', icon: Icons.trending_down_rounded, color: T.red, sub: I18n.t('below reorder level'))),
            const SizedBox(width: 12),
            Expanded(child: StatTile(label: I18n.t('Batches'), value: '${batches.length}', icon: Icons.inventory_2_outlined, color: T.brand, sub: '$totalUnits ${I18n.t('units')}')),
          ]),
          const SizedBox(height: 16),
          TextField(onChanged: (v) => setState(() => q = v), decoration: const InputDecoration(hintText: 'Search a medicine or batch', prefixIcon: Icon(Icons.search_rounded), filled: true, fillColor: Colors.white)),
          const SizedBox(height: 14),
          Surface(
            title: I18n.t('Batch-wise stock'),
            padding: const EdgeInsets.all(8),
            child: batches.isEmpty
                ? Blank(title: I18n.t('No stock found'), icon: Icons.inventory_2_outlined)
                : Column(children: [
                    for (final b in batches)
                      Builder(builder: (c) {
                        final qty = (b['qty'] as num?)?.toInt() ?? 0;
                        final level = (b['reorder_level'] as num?)?.toInt() ?? 10;
                        final isNear = near.any((n) => n['id'] == b['id']);
                        return RowTile(
                          leading: IconChip(Icons.medication_outlined, color: qty < level ? T.red : T.green, size: 38),
                          title: '${b['name']}',
                          sub: 'Batch ${b['batch_no']} • ${I18n.t('expires')} ${b['expiry']}',
                          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                            if (isNear) ...[Tag(I18n.t('near expiry'), color: T.amber), const SizedBox(width: 6)],
                            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                              Text('$qty', style: Tx.h2.copyWith(color: qty < level ? T.red : T.ink)),
                              Text(I18n.t('units'), style: Tx.tiny.copyWith(fontSize: 10)),
                            ]),
                          ]),
                        );
                      }),
                  ]),
          ),
        ]);
      });
}

class _CounterSale extends StatefulWidget {
  const _CounterSale();
  @override
  State<_CounterSale> createState() => _CounterSaleState();
}

class _CounterSaleState extends State<_CounterSale> {
  final cart = <Map>[]; final code = TextEditingController(); List res = []; Timer? t;
  void _search(String v) { t?.cancel(); t = Timer(const Duration(milliseconds: 250), () async { if (v.length < 2) { setState(() => res = []); return; } try { final r = await Api.get('/api/drugs', {'q': v}); if (mounted) setState(() => res = r); } catch (_) {} }); }
  void _add(Map d) { setState(() { final ex = cart.where((x) => x['id'] == d['id']); if (ex.isNotEmpty) { ex.first['qty']++; } else { cart.add({...d, 'qty': 1}); } res = []; code.clear(); }); }
  double get total => cart.fold(0.0, (s, x) => s + x['qty'] * x['price'] * (1 + x['gst'] / 100));

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width > 900;
    final search = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TextField(
        controller: code,
        onChanged: _search,
        onSubmitted: (v) async { try { final d = await Api.get('/api/pharmacy/barcode/$v'); _add(Map.from(d)); } catch (_) {} },
        decoration: const InputDecoration(hintText: 'Search a medicine or scan a barcode', prefixIcon: Icon(Icons.qr_code_scanner_rounded), filled: true, fillColor: Colors.white),
      ),
      const SizedBox(height: 12),
      Surface(
        title: I18n.t('Results'),
        padding: const EdgeInsets.all(8),
        child: res.isEmpty
            ? Blank(title: I18n.t('Search a medicine'), body: I18n.t('Type two letters, or scan the strip barcode.'), icon: Icons.search_rounded)
            : Column(children: [
                for (final d in res)
                  RowTile(
                    leading: const IconChip(Icons.medication_outlined, color: T.violet, size: 36),
                    title: '${d['name']} ${d['strength'] ?? ''}',
                    sub: '${d['generic']} • ${inr(d['price'])} • ${I18n.t('stock')} ${d['stock']}',
                    trailing: const Icon(Icons.add_circle_rounded, color: T.brand),
                    onTap: () => _add(Map.from(d)),
                  ),
              ]),
      ),
    ]);

    final basket = Surface(
      title: I18n.t('Counter bill'),
      sub: '${cart.length} ${I18n.t('items')}',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (cart.isEmpty)
          const Blank(title: 'Cart is empty', body: 'Add medicines from the left to build a bill.', icon: Icons.shopping_cart_outlined)
        else ...[
          for (final x in cart)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(color: T.brandSofter, borderRadius: BorderRadius.circular(T.r), border: Border.all(color: T.line)),
              child: Row(children: [
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${x['name']}', style: Tx.h3.copyWith(fontSize: 13)),
                  Text('${inr(x['price'])} + GST ${x['gst']}%', style: Tx.tiny),
                ])),
                IconButton(visualDensity: VisualDensity.compact, onPressed: () => setState(() { x['qty']--; if (x['qty'] <= 0) cart.remove(x); }), icon: const Icon(Icons.remove_circle_outline_rounded, size: 20)),
                Text('${x['qty']}', style: Tx.h2),
                IconButton(visualDensity: VisualDensity.compact, onPressed: () => setState(() => x['qty']++), icon: const Icon(Icons.add_circle_outline_rounded, size: 20)),
              ]),
            ),
          const Divider(color: T.line),
          Row(children: [
            Expanded(child: Text(I18n.t('Total payable'), style: Tx.h3)),
            Text(inr(double.parse(total.toStringAsFixed(2))), style: Tx.num.copyWith(fontSize: 22)),
          ]),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: () async {
              try {
                final r = await Api.post('/api/pharmacy/sale', {'items': cart.map((x) => {'drug_id': x['id'], 'qty': x['qty']}).toList()});
                setState(cart.clear);
                if (!context.mounted) return;
                await sheet(context, (c) => InvoiceSheet(id: r['invoice_id']), full: true);
              } on ApiError catch (e) { if (context.mounted) toast(context, e.message, error: true); }
            },
            icon: const Icon(Icons.receipt_long_outlined, size: 18),
            label: Text(I18n.t('Create bill')),
          ),
        ],
      ]),
    );

    return PageScroll(maxWidth: 1100, children: [
      PageHead(title: I18n.t('Counter sale'), sub: I18n.t('Walk-in purchase, billed with GST')),
      if (!wide) ...[search, const SizedBox(height: 14), basket] else Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(flex: 3, child: search),
        const SizedBox(width: 14),
        Expanded(flex: 2, child: basket),
      ]),
    ]);
  }
}

// ======================= Lab (LIS) =======================
class LabScreen extends StatefulWidget {
  final bool readOnly; const LabScreen({super.key, this.readOnly = false});
  @override
  State<LabScreen> createState() => _LabScreenState();
}

class _LabScreenState extends State<LabScreen> {
  final key = GlobalKey<LoaderState<List>>(); Timer? t; String filter = 'all';
  @override
  void initState() { super.initState(); t = Timer.periodic(const Duration(seconds: 10), (_) => key.currentState?.reload()); }
  @override
  void dispose() { t?.cancel(); super.dispose(); }

  static const _filters = ['all', 'ordered', 'collected', 'reported'];

  @override
  Widget build(BuildContext context) => Loader<List>(key: key, load: () async => List.from(await Api.get('/api/lab/orders')), builder: (c, all, reload) {
        final l = filter == 'all' ? all : all.where((o) => o['status'] == filter).toList();
        final ordered = all.where((o) => o['status'] == 'ordered').length;
        final collected = all.where((o) => o['status'] == 'collected').length;
        final reported = all.where((o) => o['status'] == 'reported').length;
        return PageScroll(maxWidth: 1000, children: [
          LiveWall(compact: true, maxTiles: 4),
          const SizedBox(height: 16),
          PageHead(
            title: I18n.t('Lab worklist'),
            sub: '${all.length} ${I18n.t('orders')} • ${ordered} ${I18n.t('to collect')} • ${collected} ${I18n.t('in the lab')}',
            actions: [OutlinedButton.icon(onPressed: () => key.currentState?.reload(), icon: const Icon(Icons.refresh_rounded, size: 18), label: Text(I18n.t('Refresh')))],
          ),
          Row(children: [
            Expanded(child: StatTile(label: I18n.t('To collect'), value: '$ordered', icon: Icons.bloodtype_outlined, color: T.amber)),
            const SizedBox(width: 12),
            Expanded(child: StatTile(label: I18n.t('In the lab'), value: '$collected', icon: Icons.science_outlined, color: T.cyan)),
            const SizedBox(width: 12),
            Expanded(child: StatTile(label: I18n.t('Reported'), value: '$reported', icon: Icons.verified_outlined, color: T.green)),
          ]),
          const SizedBox(height: 16),
          SegTabs(items: [for (final f in _filters) I18n.t(f == 'all' ? 'All' : f)], index: _filters.indexOf(filter), onChanged: (i) => setState(() => filter = _filters[i])),
          const SizedBox(height: 14),
          if (l.isEmpty)
            Surface(child: Blank(title: I18n.t('No lab orders'), body: I18n.t('Orders appear here when a doctor adds tests.'), icon: Icons.biotech_outlined))
          else
            for (final o in l)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Surface(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      IconChip(Icons.science_outlined, color: o['status'] == 'reported' ? T.green : o['status'] == 'collected' ? T.cyan : T.amber, size: 42),
                      const SizedBox(width: 12),
                      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Expanded(child: Text('${o['test_name']}', style: Tx.h2)),
                          Tag('${o['status']}', color: o['status'] == 'reported' ? T.green : o['status'] == 'collected' ? T.cyan : T.amber, dot: true),
                        ]),
                        const SizedBox(height: 3),
                        Text('${o['patient_name']} • ${o['uhid']} • ${o['age'] ?? '-'} ${I18n.t('yrs')} ${o['gender'] ?? ''}', style: Tx.tiny),
                        const SizedBox(height: 4),
                        Row(children: [
                          const Icon(Icons.qr_code_2_rounded, size: 14, color: T.faint),
                          const SizedBox(width: 4),
                          Text('${o['barcode'] ?? ''}', style: Tx.tiny.copyWith(fontFamily: 'monospace', fontSize: 11)),
                          if (o['source'] != null) ...[
                            const SizedBox(width: 10),
                            const Icon(Icons.sensors_rounded, size: 13, color: T.brand),
                            const SizedBox(width: 3),
                            Text('${I18n.t('auto')}: ${o['source']}', style: Tx.tiny.copyWith(color: T.brand, fontWeight: FontWeight.w700, fontSize: 11)),
                          ],
                        ]),
                      ]),
                    )]),
                    if ((o['results'] as List?)?.isNotEmpty == true) ...[
                      const SizedBox(height: 12),
                      Container(
                        decoration: BoxDecoration(border: Border.all(color: T.line), borderRadius: BorderRadius.circular(T.r)),
                        child: Column(children: [
                          for (var i = 0; i < (o['results'] as List).length; i++)
                            Builder(builder: (c) {
                              final r = (o['results'] as List)[i];
                              final abnormal = r['flag'] != 'N';
                              return Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                                decoration: BoxDecoration(
                                  color: abnormal ? T.redSoft.withValues(alpha: .5) : (i.isEven ? Colors.white : T.brandSofter.withValues(alpha: .4)),
                                  borderRadius: i == (o['results'] as List).length - 1 ? const BorderRadius.vertical(bottom: Radius.circular(T.r)) : null,
                                ),
                                child: Row(children: [
                                  Expanded(child: Text('${r['name']}', style: Tx.h3.copyWith(fontSize: 12.5))),
                                  Text('${r['value']} ${r['unit'] ?? ''}', style: Tx.h3.copyWith(color: abnormal ? T.red : T.ink)),
                                  const SizedBox(width: 8),
                                  Tag(r['flag'] == 'H' ? 'HIGH' : r['flag'] == 'L' ? 'LOW' : 'NORMAL', color: abnormal ? T.red : T.green),
                                ]),
                              );
                            }),
                        ]),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Row(children: [
                      if (o['status'] == 'reported')
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: OutlinedButton.icon(
                              onPressed: () => openDoc(context, '/api/lab/orders/${o['id']}/report.pdf'),
                              icon: const Icon(Icons.picture_as_pdf_outlined, size: 17),
                              label: Text(I18n.t('Print report')),
                            ),
                          ),
                        )
                      else
                        const Spacer(),
                      if (!widget.readOnly && o['status'] == 'ordered')
                        OutlinedButton.icon(onPressed: () async { await Api.post('/api/lab/orders/${o['id']}/collect'); reload(); }, icon: const Icon(Icons.bloodtype_outlined, size: 17), label: Text(I18n.t('Sample collected'))),
                      if (!widget.readOnly && o['status'] != 'reported') ...[
                        const SizedBox(width: 8),
                        FilledButton.icon(
                          onPressed: () async {
                            final ok = await sheet<bool>(context, (x) => ResultEntry(order: Map.from(o)), full: true);
                            if (ok == true) reload();
                          },
                          icon: const Icon(Icons.edit_note_rounded, size: 18),
                          label: Text(I18n.t('Enter result')),
                        ),
                      ],
                    ]),
                  ]),
                ),
              ),
        ]);
      });
}

class ResultEntry extends StatefulWidget {
  final Map order; const ResultEntry({super.key, required this.order});
  @override
  State<ResultEntry> createState() => _ResultEntryState();
}

class _ResultEntryState extends State<ResultEntry> {
  late final Map<String, TextEditingController> ctl = {for (final p in widget.order['params']) p['code']: TextEditingController()}; bool busy = false;
  @override
  Widget build(BuildContext context) => Scaffold(backgroundColor: Colors.white, appBar: AppBar(title: Text(widget.order['test_name']), leading: IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context))),
        bottomNavigationBar: SafeArea(child: Padding(padding: const EdgeInsets.all(12), child: FilledButton(onPressed: busy ? null : () async {
          final vals = {for (final e in ctl.entries) if (e.value.text.trim().isNotEmpty) e.key: e.value.text.trim()};
          if (vals.isEmpty) { toast(context, I18n.t('Enter at least one value'), error: true); return; }
          setState(() => busy = true);
          try { await Api.post('/api/lab/orders/${widget.order['id']}/results', {'values': vals}); if (context.mounted) { toast(context, I18n.t('Report ready and sent on WhatsApp')); Navigator.pop(context, true); } } on ApiError catch (e) { if (context.mounted) toast(context, e.message, error: true); }
          if (mounted) setState(() => busy = false);
        }, child: Text(I18n.t('Finalize report'))))),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          Text('${widget.order['patient_name']} • ${widget.order['barcode']}', style: const TextStyle(color: kMuted)), const SizedBox(height: 12),
          for (final p in widget.order['params']) Padding(padding: const EdgeInsets.only(bottom: 12), child: TextField(controller: ctl[p['code']], keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: '${p['name']} (${p['low']} - ${p['high']})', suffixText: p['unit'], helperText: I18n.t('Out-of-range values get an H/L flag')))),
        ]),
      );
}
