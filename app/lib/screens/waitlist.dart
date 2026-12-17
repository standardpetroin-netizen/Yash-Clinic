// A full slot is not a lost patient. They wait in priority order and the first
// person in line is offered the slot the moment somebody cancels.
import 'package:flutter/material.dart';
import '../core.dart';
import '../design.dart';
import '../i18n.dart';

class WaitlistCard extends StatefulWidget {
  const WaitlistCard({super.key});
  @override
  State<WaitlistCard> createState() => _WaitlistCardState();
}

class _WaitlistCardState extends State<WaitlistCard> {
  Map _w = {};
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _reason = TextEditingController();
  String _priority = 'normal';
  bool _busy = false;

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    try {
      final r = Map.from(await Api.get('/api/waitlist'));
      if (mounted) setState(() => _w = r);
    } catch (_) {}
  }

  Future<void> _add() async {
    if (_name.text.trim().isEmpty || _phone.text.trim().isEmpty) return;
    setState(() => _busy = true);
    try {
      await Api.post('/api/waitlist', {'name': _name.text.trim(), 'phone': _phone.text.trim(), 'reason': _reason.text.trim(), 'priority': _priority});
      _name.clear(); _phone.clear(); _reason.clear();
      await _load();
      if (mounted) toast(context, I18n.t('Added to the waitlist'));
    } catch (e) {
      if (mounted) toast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _offer() async {
    final slot = TextEditingController(text: '11:30');
    final ok = await showDialog<bool>(context: context, builder: (x) => AlertDialog(
      title: Text(I18n.t('Offer the free slot to the first in line')),
      content: TextField(controller: slot, decoration: InputDecoration(labelText: I18n.t('Slot time'))),
      actions: [TextButton(onPressed: () => Navigator.pop(x, false), child: Text(I18n.t('Cancel'))), FilledButton(onPressed: () => Navigator.pop(x, true), child: Text(I18n.t('Offer')))],
    ));
    if (ok != true) return;
    try {
      final r = Map.from(await Api.post('/api/waitlist/offer', {'slot': slot.text.trim()}));
      await _load();
      if (mounted) toast(context, '${r['name'] ?? ''} • ${r['phone'] ?? ''}');
    } catch (e) {
      if (mounted) toast(context, '$e', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = List.from(_w['list'] ?? []);
    return Surface(
      title: I18n.t('Waitlist'),
      sub: '${_w['waiting'] ?? 0} ${I18n.t('waiting')} • ${_w['offered'] ?? 0} ${I18n.t('offered')}',
      action: OutlinedButton.icon(onPressed: _offer, icon: const Icon(Icons.send_rounded, size: 16), label: Text(I18n.t('Offer slot'))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (list.isEmpty)
          Blank(title: I18n.t('Nobody waiting'), body: I18n.t('Jab slot full ho, patient ko yahan daal do.'), icon: Icons.hourglass_empty)
        else
          for (final w in list.take(8))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                Container(width: 26, height: 26, alignment: Alignment.center, decoration: BoxDecoration(color: T.brandSoft, borderRadius: BorderRadius.circular(8)),
                    child: Text('${w['position'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 11.5, color: T.brand))),
                const SizedBox(width: 10),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${w['name'] ?? w['patient_name'] ?? ''} • ${w['phone'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
                  Text('${w['reason'] ?? ''}${w['priority'] == 'normal' ? '' : ' • ${w['priority']}'}${w['status'] == 'offered' ? ' • ${I18n.t('offered')}' : ''}', style: Tx.tiny, overflow: TextOverflow.ellipsis),
                ])),
                if (w['status'] == 'offered')
                  TextButton(onPressed: () async { await Api.post('/api/waitlist/${w['id']}/done', {'status': 'booked'}); await _load(); }, child: Text(I18n.t('Booked'))),
              ]),
            ),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          SizedBox(width: 160, child: TextField(controller: _name, decoration: InputDecoration(labelText: I18n.t('Name'), isDense: true))),
          SizedBox(width: 140, child: TextField(controller: _phone, keyboardType: TextInputType.phone, decoration: InputDecoration(labelText: I18n.t('Mobile number'), isDense: true))),
          SizedBox(width: 160, child: TextField(controller: _reason, decoration: InputDecoration(labelText: I18n.t('Reason'), isDense: true))),
          SizedBox(width: 130, child: DropdownButtonFormField<String>(
            initialValue: _priority,
            decoration: const InputDecoration(isDense: true, labelText: 'Priority'),
            items: const [
              DropdownMenuItem(value: 'normal', child: Text('Normal')),
              DropdownMenuItem(value: 'followup', child: Text('Follow-up')),
              DropdownMenuItem(value: 'senior', child: Text('Senior')),
              DropdownMenuItem(value: 'emergency', child: Text('Emergency')),
            ],
            onChanged: (v) => setState(() => _priority = v ?? 'normal'),
          )),
          FilledButton.icon(onPressed: _busy ? null : _add, icon: const Icon(Icons.add, size: 18), label: Text(I18n.t('Add'))),
        ]),
      ]),
    );
  }
}
