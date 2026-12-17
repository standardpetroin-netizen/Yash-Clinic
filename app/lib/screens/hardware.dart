import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../i18n.dart';
import '../core.dart';

/// One guided path to connect a machine: category -> company -> model -> details -> done.
/// The person doing it does not need to know protocols; the catalog fills them in.
class AddHardwareSheet extends StatefulWidget {
  const AddHardwareSheet({super.key});
  @override
  State<AddHardwareSheet> createState() => _AddHardwareSheetState();
}

class _AddHardwareSheetState extends State<AddHardwareSheet> {
  static const icons = {
    'ecg': Icons.monitor_heart,
    'vitals': Icons.bloodtype,
    'poc': Icons.air,
    'lab': Icons.biotech,
    'imaging': Icons.image_search,
    'dental': Icons.medical_services,
    'biometric': Icons.fingerprint,
    'cctv': Icons.videocam,
    'desk': Icons.print,
    'display': Icons.tv,
  };

  List _cats = [];
  bool _loading = true;
  String? _err;
  Map? _cat;
  Map? _brandRow;
  Map? _model;
  final _name = TextEditingController();
  final _location = TextEditingController();
  final _host = TextEditingController();
  final _port = TextEditingController();
  Map? _saved;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await Api.get('/api/hardware/catalog');
      setState(() {
        _cats = List.from(r['categories'] ?? []);
        _loading = false;
      });
    } on ApiError catch (e) {
      setState(() {
        _err = e.message;
        _loading = false;
      });
    }
  }

  String _inr(num? v) {
    if (v == null) return '';
    final s = v.round().toString();
    if (s.length <= 3) return '₹$s';
    final last = s.substring(s.length - 3);
    final head = s.substring(0, s.length - 3).replaceAllMapped(RegExp(r'(\d)(?=(\d\d)+\d$)'), (m) => '${m[1]},');
    return '₹$head,$last';
  }

  void _pickCategory(Map c) {
    setState(() {
      _cat = c;
      _brandRow = null;
      _model = null;
      _saved = null;
    });
  }

  void _pickBrand(Map b) => setState(() => _brandRow = b);

  void _pickModel(Map m) {
    setState(() {
      _model = m;
      _name.text = '${_cat!['label']}';
      _port.text = (_cat!['lan'] == true && _cat!['id'] == 'lab') ? '5000' : (_cat!['id'] == 'biometric' ? '8080' : '');
    });
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      final r = await Api.post('/api/devices', {
        'model_id': _model!['id'],
        'name': _name.text.trim().isEmpty ? _cat!['label'] : _name.text.trim(),
        'location': _location.text.trim(),
        if (_host.text.trim().isNotEmpty) 'host': _host.text.trim(),
        if (_port.text.trim().isNotEmpty) 'port': int.tryParse(_port.text.trim()),
      });
      setState(() {
        _saved = Map.from(r);
        _busy = false;
      });
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message, error: true);
      setState(() => _busy = false);
    }
  }

  Widget _stepDots(int active) => Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        for (var i = 0; i < 4; i++)
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 3),
            width: i == active ? 22 : 7,
            height: 7,
            decoration: BoxDecoration(color: i <= active ? kBrand : const Color(0xFFD8E2F2), borderRadius: BorderRadius.circular(4)),
          ),
      ]);

  @override
  Widget build(BuildContext context) {
    final title = _saved != null
        ? I18n.t('Connected')
        : _model != null
            ? I18n.t('Where is it?')
            : _brandRow != null
                ? I18n.t('Choose the model')
                : _cat != null
                    ? I18n.t('Choose the company')
                    : I18n.t('Add hardware');
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * .88),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            if (_cat != null && _saved == null)
              IconButton(onPressed: () => setState(() {
                if (_model != null) {
                  _model = null;
                } else if (_brandRow != null) {
                  _brandRow = null;
                } else {
                  _cat = null;
                }
              }), icon: const Icon(Icons.arrow_back)),
            Expanded(child: Text(title, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800))),
            IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close)),
          ]),
          if (_saved == null) _stepDots(_model != null ? 3 : _brandRow != null ? 2 : _cat != null ? 1 : 0),
          const SizedBox(height: 10),
          Flexible(child: SingleChildScrollView(child: _body())),
        ]),
      ),
    );
  }

  Widget _body() {
    if (_loading) return const Padding(padding: EdgeInsets.all(30), child: Center(child: CircularProgressIndicator()));
    if (_err != null) return Empty(_err!, icon: Icons.cloud_off);
    if (_saved != null) return _done();
    if (_model != null) return _details();
    if (_brandRow != null) return _models();
    if (_cat != null) return _brands();
    return _categories();
  }

  Widget _categories() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(I18n.t('Which machine do you want to add?'), style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(I18n.t('Tap the machine. The software already knows how to talk to it.'), style: TextStyle(fontSize: 12, color: kMuted)),
        const SizedBox(height: 10),
        for (final c in _cats)
          Card(
            child: ListTile(
              leading: CircleAvatar(backgroundColor: kBrand.withValues(alpha: .1), child: Icon(icons[c['id']] ?? Icons.devices, color: kBrand)),
              title: Text(c['label'], style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(c['hint'] ?? '', style: const TextStyle(fontSize: 11.5)),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _pickCategory(Map.from(c)),
            ),
          ),
      ]);

  Widget _brands() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('${_cat!['label']} • ${I18n.t('4 famous companies')}', style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(I18n.t('Pick the company you want to buy from.'), style: TextStyle(fontSize: 12, color: kMuted)),
        const SizedBox(height: 10),
        for (final b in (_cat!['brands'] as List))
          Card(
            child: ListTile(
              leading: CircleAvatar(backgroundColor: const Color(0xFFEAF2FF), child: Text('${b['brand']}'[0], style: const TextStyle(fontWeight: FontWeight.w800, color: kBrand))),
              title: Text(b['brand'], style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text('${(b['models'] as List).length} ${(b['models'] as List).length == 1 ? 'model' : 'models'}'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _pickBrand(Map.from(b)),
            ),
          ),
      ]);

  Widget _models() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('${_brandRow!['brand']} • ${_cat!['label']}', style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 10),
        for (final m in (_brandRow!['models'] as List))
          Card(
            child: ListTile(
              title: Text(m['model'], style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text('${m['note'] ?? ''}\n${_inr(m['price']['final'])} ${I18n.t('including GST')}',
                  style: const TextStyle(fontSize: 11.5, height: 1.4)),
              isThreeLine: true,
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _pickModel(Map.from(m)),
            ),
          ),
        const SizedBox(height: 6),
        Text(I18n.t('Price includes 5% service and 18% GST. Fitting and wiring are quoted at the clinic.'),
            style: TextStyle(fontSize: 11, color: kMuted)),
      ]);

  Widget _details() {
    final p = _model!['price'] as Map;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Card(
          color: const Color(0xFFEAF2FF),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${_model!['model']}', style: const TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              Text('${_inr(p['final'])} ${I18n.t('including GST')}  •  ${I18n.t('base')} ${_inr(p['base'])} + 5% ${_inr(p['margin'])} + GST ${_inr(p['gst'])}',
                  style: const TextStyle(fontSize: 11.5, height: 1.4)),
              const SizedBox(height: 6),
              Text('${I18n.t('Connection')}: ${_cat!['protocol']}', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
            ]),
          ),
        ),
        const SizedBox(height: 10),
        TextField(controller: _name, decoration: InputDecoration(labelText: I18n.t('Name in the app'), border: const OutlineInputBorder())),
        const SizedBox(height: 10),
        TextField(controller: _location, decoration: InputDecoration(labelText: I18n.t('Where is it kept?'), hintText: I18n.t('For example: Triage room'), border: const OutlineInputBorder())),
        if (_cat!['lan'] == true) ...[
          const SizedBox(height: 10),
          Row(children: [
            Expanded(flex: 3, child: TextField(controller: _host, decoration: InputDecoration(labelText: I18n.t('Machine IP'), hintText: '192.168.1.50', border: const OutlineInputBorder()))),
            const SizedBox(width: 8),
            Expanded(flex: 2, child: TextField(controller: _port, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: I18n.t('Port'), hintText: '5000', border: const OutlineInputBorder()))),
          ]),
          const SizedBox(height: 4),
          Text(I18n.t('Not sure? Leave it empty. You can fill it later from the device card.'),
              style: TextStyle(fontSize: 11, color: kMuted)),
        ],
        const SizedBox(height: 14),
        FilledButton.icon(
          onPressed: _busy ? null : _save,
          icon: _busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.check),
          label: Text(I18n.t('Connect this machine')),
        ),
      ]);
  }

  Widget _done() {
    final push = (_saved!['push'] as Map?) ?? const {};
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Icon(Icons.check_circle, color: Color(0xFF1E8E3E), size: 44),
        const SizedBox(height: 6),
        Text('${_saved!['model']}', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
        const SizedBox(height: 2),
        Text(I18n.t('Added to the clinic. Now finish the wiring step below.'), textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: kMuted)),
        const SizedBox(height: 12),
        Card(
          color: const Color(0xFFFFF8E1),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(I18n.t('Step on the machine'), style: const TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              if (push['url'] != null) ...[
                Text(push['url'], style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
                const SizedBox(height: 4),
                TextButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: '${push['url']}'));
                    if (mounted) toast(context, I18n.t('Copied'));
                  },
                  icon: const Icon(Icons.copy, size: 16),
                  label: Text(I18n.t('Copy address')),
                ),
              ],
              if (_saved!['token'] != null && _saved!['token'] != '') ...[
                Text('${I18n.t('Device token')}: ${_saved!['token']}', style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
                TextButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: '${_saved!['token']}'));
                    if (mounted) toast(context, I18n.t('Copied'));
                  },
                  icon: const Icon(Icons.copy, size: 16),
                  label: Text(I18n.t('Copy token')),
                ),
              ],
              Text('${push['note'] ?? ''}', style: const TextStyle(fontSize: 11.5, height: 1.4)),
            ]),
          ),
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: () async {
            final u = Uri.parse('${Api.base}/downloads/Yash-Clinic-Hardware-Guide.pdf');
            await launchUrl(u, mode: LaunchMode.externalApplication);
          },
          icon: const Icon(Icons.picture_as_pdf),
          label: Text(I18n.t('Open the picture guide')),
        ),
        const SizedBox(height: 8),
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: Text(I18n.t('Done')),
        ),
        TextButton(
          onPressed: () => setState(() {
            _saved = null;
            _model = null;
            _brandRow = null;
            _cat = null;
            _name.clear();
            _location.clear();
            _host.clear();
            _port.clear();
          }),
          child: Text(I18n.t('Add one more machine')),
        ),
      ]);
  }
}
