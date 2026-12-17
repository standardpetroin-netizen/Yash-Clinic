import 'dart:async';
import 'package:flutter/material.dart';
import '../core.dart';
import 'reception.dart' show InvoiceSheet;

// ======================= Pharmacy =======================
class PharmacyScreen extends StatefulWidget {
  const PharmacyScreen({super.key});
  @override
  State<PharmacyScreen> createState() => _PharmacyScreenState();
}

class _PharmacyScreenState extends State<PharmacyScreen> with SingleTickerProviderStateMixin {
  late TabController tab;
  @override
  void initState() { super.initState(); tab = TabController(length: 3, vsync: this); }
  @override
  void dispose() { tab.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => Column(children: [
        Container(color: Colors.white, child: TabBar(controller: tab, labelColor: kBrand, indicatorColor: kBrand, tabs: const [Tab(text: 'E-Orders'), Tab(text: 'Inventory'), Tab(text: 'Counter sale')])),
        Expanded(child: TabBarView(controller: tab, children: const [_PharmOrders(), _Inventory(), _CounterSale()])),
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
        final use = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(title: const Text('Generic substitute'), content: Text('${it['name']} ki jagah ${cheaper['name']} (${cheaper['generic']}) ₹${cheaper['price']} mein available hai. Use karein?'), actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Nahi')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Haan'))]));
        if (use == true) subs['${it['drug_id']}'] = cheaper['id'];
      }
    }
    try {
      final r = await Api.post('/api/pharmacy/orders/${o['id']}/dispense', {'substitutions': subs});
      if (!mounted) return;
      if ((r['shortages'] as List).isNotEmpty) toast(context, 'Stock kam: ${(r['shortages'] as List).join(', ')}', error: true); else toast(context, 'Dispense ho gaya • Bill ${inr(r['total'])}');
      await sheet(context, (c) => InvoiceSheet(id: r['invoice_id']), full: true); key.currentState?.reload();
    } on ApiError catch (e) { if (mounted) toast(context, e.message, error: true); }
  }
  @override
  Widget build(BuildContext context) => Loader<List>(key: key, load: () async => List.from(await Api.get('/api/pharmacy/orders')), builder: (c, l, r) => ListView(padding: const EdgeInsets.all(14), children: [
        if (l.isEmpty) const Padding(padding: EdgeInsets.only(top: 60), child: Empty('Koi pending prescription nahi.\nDoctor save karte hi yahan aa jayegi.', icon: Icons.medication_outlined)),
        for (final o in l) Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [Expanded(child: Text(o['patient_name'], style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16))), Text(o['uhid'], style: const TextStyle(color: kMuted, fontSize: 12))]),
          const Divider(), for (final i in (o['items'] as List)) Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Row(children: [Expanded(child: Text('${i['name']} ${i['strength'] ?? ''}')), Text('${i['dosage']} x ${i['days']}d  (qty ${i['qty']})', style: const TextStyle(color: kMuted, fontSize: 12))])),
          const SizedBox(height: 8), FilledButton.icon(onPressed: () => _dispense(o), icon: const Icon(Icons.inventory), label: const Text('Dispense & bill banayein')),
        ]))),
      ]));
}

class _Inventory extends StatelessWidget {
  const _Inventory();
  @override
  Widget build(BuildContext context) => Loader<Map>(load: () async => Map.from(await Api.get('/api/pharmacy/inventory')), builder: (c, d, r) {
        final near = d['near_expiry'] as List; final low = d['low_stock'] as List; final batches = d['batches'] as List;
        return ListView(padding: const EdgeInsets.all(14), children: [
          Row(children: [Expanded(child: StatCard('Near expiry', '${near.length}', Icons.hourglass_bottom, color: kAccent)), const SizedBox(width: 10), Expanded(child: StatCard('Low stock', '${low.length}', Icons.trending_down, color: const Color(0xFFB3261E)))]),
          if (low.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: FilledButton.tonalIcon(onPressed: () async { final p = await Api.post('/api/pharmacy/reorder'); if (c.mounted) showDialog(context: c, builder: (ctx) => AlertDialog(title: const Text('Auto reorder list'), content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [for (final x in (p['purchase_order'] as List)) Text('• ${x['drug']}: ${x['suggested_qty']} units')]), actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))])); }, icon: const Icon(Icons.shopping_cart_checkout), label: const Text('Reorder list banayein'))),
          Section('Batch-wise stock', [for (final b in batches) Card(child: ListTile(dense: true, title: Text(b['name'], style: const TextStyle(fontWeight: FontWeight.w700)), subtitle: Text('Batch ${b['batch_no']} • Exp ${b['expiry']}'), trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [Text('${b['qty']}', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16, color: b['qty'] < b['reorder_level'] ? const Color(0xFFB3261E) : kInk)), if (near.any((n) => n['id'] == b['id'])) const Pill('near expiry', color: kAccent)])))]),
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
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(14), children: [
        TextField(controller: code, onChanged: _search, onSubmitted: (v) async { try { final d = await Api.get('/api/pharmacy/barcode/$v'); _add(Map.from(d)); } catch (_) {} }, decoration: const InputDecoration(hintText: 'Naam search ya barcode scan/enter', prefixIcon: Icon(Icons.qr_code_scanner))),
        for (final d in res) Card(child: ListTile(dense: true, title: Text('${d['name']} ${d['strength'] ?? ''}'), subtitle: Text('${d['generic']} • ₹${d['price']} • stock ${d['stock']}'), trailing: const Icon(Icons.add_circle, color: kBrand), onTap: () => _add(Map.from(d)))),
        Section('Cart', [
          if (cart.isEmpty) const Card(child: Padding(padding: EdgeInsets.all(20), child: Empty('Cart khaali hai', icon: Icons.shopping_cart_outlined))),
          for (final x in cart) Card(child: ListTile(dense: true, title: Text(x['name']), subtitle: Text('₹${x['price']} + GST ${x['gst']}%'), trailing: Row(mainAxisSize: MainAxisSize.min, children: [IconButton(icon: const Icon(Icons.remove_circle_outline), onPressed: () => setState(() { x['qty']--; if (x['qty'] <= 0) cart.remove(x); })), Text('${x['qty']}', style: const TextStyle(fontWeight: FontWeight.w800)), IconButton(icon: const Icon(Icons.add_circle_outline), onPressed: () => setState(() => x['qty']++))]))),
        ]),
        if (cart.isNotEmpty) FilledButton(onPressed: () async { try { final r = await Api.post('/api/pharmacy/sale', {'items': cart.map((x) => {'drug_id': x['id'], 'qty': x['qty']}).toList()}); setState(cart.clear); if (!context.mounted) return; await sheet(context, (c) => InvoiceSheet(id: r['invoice_id']), full: true); } on ApiError catch (e) { if (context.mounted) toast(context, e.message, error: true); } }, child: Text('Bill banayein • ${inr(double.parse(total.toStringAsFixed(2)))}')),
      ]);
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
  @override
  Widget build(BuildContext context) => Loader<List>(key: key, load: () async => List.from(await Api.get('/api/lab/orders')), builder: (c, all, reload) {
        final l = filter == 'all' ? all : all.where((o) => o['status'] == filter).toList();
        return ListView(padding: const EdgeInsets.all(14), children: [
          Wrap(spacing: 8, children: [for (final f in const ['all', 'ordered', 'collected', 'reported']) ChoiceChip(label: Text(f), selected: filter == f, onSelected: (_) => setState(() => filter = f))]),
          if (l.isEmpty) const Padding(padding: EdgeInsets.only(top: 60), child: Empty('Koi lab order nahi', icon: Icons.biotech_outlined)),
          for (final o in l) Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [Expanded(child: Text(o['test_name'], style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))), Pill(o['status'])]),
            Text('${o['patient_name']} • ${o['uhid']} • ${o['age'] ?? '-'}y ${o['gender'] ?? ''}', style: const TextStyle(color: kMuted, fontSize: 12)),
            Row(children: [const Icon(Icons.qr_code_2, size: 16, color: kMuted), const SizedBox(width: 4), Text(o['barcode'] ?? '', style: const TextStyle(fontFamily: 'monospace', fontSize: 12))]),
            if (o['source'] != null) Padding(padding: const EdgeInsets.only(top: 4), child: Row(children: [const Icon(Icons.sensors, size: 14, color: kBrand), const SizedBox(width: 4), Text('Auto: ${o['source']}', style: const TextStyle(fontSize: 12, color: kBrand, fontWeight: FontWeight.w600))])),
            if ((o['results'] as List?)?.isNotEmpty == true) ...[const Divider(), for (final r in (o['results'] as List)) Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: Row(children: [Expanded(child: Text(r['name'])), Text('${r['value']} ${r['unit']}', style: TextStyle(fontWeight: FontWeight.w800, color: r['flag'] == 'N' ? kInk : const Color(0xFFB3261E))), const SizedBox(width: 6), Pill(r['flag'] == 'H' ? 'HIGH' : r['flag'] == 'L' ? 'LOW' : 'OK', color: r['flag'] == 'N' ? const Color(0xFF1E8E3E) : const Color(0xFFB3261E))]))],
            if (!widget.readOnly && o['status'] == 'ordered') Padding(padding: const EdgeInsets.only(top: 8), child: OutlinedButton.icon(onPressed: () async { await Api.post('/api/lab/orders/${o['id']}/collect'); reload(); }, icon: const Icon(Icons.bloodtype), label: const Text('Sample collected'))),
            if (!widget.readOnly && o['status'] != 'reported') Padding(padding: const EdgeInsets.only(top: 8), child: FilledButton.icon(onPressed: () async { final ok = await sheet<bool>(context, (x) => ResultEntry(order: Map.from(o)), full: true); if (ok == true) reload(); }, icon: const Icon(Icons.edit_note), label: const Text('Result manually bharein'))),
            if (o['status'] == 'reported') const Padding(padding: EdgeInsets.only(top: 6), child: Text('PDF report WhatsApp par patient ko bhej di gayi', style: TextStyle(fontSize: 11.5, color: kMuted))),
          ]))),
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
          if (vals.isEmpty) { toast(context, 'Kam se kam ek value dalein', error: true); return; }
          setState(() => busy = true);
          try { await Api.post('/api/lab/orders/${widget.order['id']}/results', {'values': vals}); if (context.mounted) { toast(context, 'Report ready aur WhatsApp par bhej di gayi'); Navigator.pop(context, true); } } on ApiError catch (e) { if (context.mounted) toast(context, e.message, error: true); }
          if (mounted) setState(() => busy = false);
        }, child: const Text('Report finalize karein')))),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          Text('${widget.order['patient_name']} • ${widget.order['barcode']}', style: const TextStyle(color: kMuted)), const SizedBox(height: 12),
          for (final p in widget.order['params']) Padding(padding: const EdgeInsets.only(bottom: 12), child: TextField(controller: ctl[p['code']], keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: '${p['name']} (${p['low']} - ${p['high']})', suffixText: p['unit'], helperText: 'Range ke bahar hone par H/L flag lagega'))),
        ]),
      );
}
