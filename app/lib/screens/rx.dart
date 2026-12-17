import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../core.dart';
import '../design.dart';
import '../i18n.dart';

/// Prescription upload: the paper a patient brings from another hospital, a
/// specialist's letter, a photographed OPD card. It goes into the patient's case
/// study, so the doctor reading the file sees it and the patient carries it home.
class PrescriptionsPanel extends StatefulWidget {
  final int patientId;
  final int? visitId;
  final bool compact;
  const PrescriptionsPanel({super.key, required this.patientId, this.visitId, this.compact = false});
  @override
  State<PrescriptionsPanel> createState() => _PrescriptionsPanelState();
}

class _PrescriptionsPanelState extends State<PrescriptionsPanel> {
  final key = GlobalKey<LoaderState<List>>();
  bool busy = false;

  Future<void> _pick() async {
    final picked = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png', 'webp']);
    if (picked.isEmpty) return;
    final f = picked.first;
    final bytes = await f.readAsBytes();
    if (bytes.isEmpty) return;
    if (bytes.length > 6 * 1024 * 1024) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('File 6 MB se badi hai')));
      return;
    }
    setState(() => busy = true);
    final ext = (f.extension ?? '').toLowerCase();
    final mime = ext == 'pdf' ? 'application/pdf' : 'image/${ext == 'png' ? 'png' : ext == 'webp' ? 'webp' : 'jpeg'}';
    final title = await _askTitle(f.name);
    if (title == null) {
      setState(() => busy = false);
      return;
    }
    try {
      await Api.post('/api/patients/${widget.patientId}/prescriptions/upload', {
        'title': title,
        'visit_id': widget.visitId,
        'mime': mime,
        'file': 'data:$mime;base64,${base64Encode(bytes)}',
      });
      key.currentState?.reload();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(I18n.t('Prescription saved into the case study'))));
    } on ApiError catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
    if (mounted) setState(() => busy = false);
  }

  Future<String?> _askTitle(String fileName) async {
    final c = TextEditingController(text: fileName.replaceAll(RegExp(r'\.[a-z]+$'), ''));
    return showDialog<String>(
      context: context,
      builder: (c2) => AlertDialog(
        title: Text(I18n.t('Name this prescription')),
        content: TextField(controller: c, autofocus: true, decoration: InputDecoration(labelText: I18n.t('Title'))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c2), child: Text(I18n.t('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c2, c.text.trim().isEmpty ? 'Prescription' : c.text.trim()), child: Text(I18n.t('Save'))),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Loader<List>(
        key: key,
        load: () async => List.from(await Api.get(widget.patientId == 0 ? '/api/my/prescriptions' : '/api/patients/${widget.patientId}/prescriptions')),
        builder: (c, list, reload) => Surface(
          title: I18n.t('Prescriptions & letters'),
          sub: '${list.length} ${I18n.t('uploaded')}',
          action: widget.patientId == 0 ? null : FilledButton.icon(
            onPressed: busy ? null : _pick,
            icon: busy ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.upload_file_rounded, size: 16),
            label: Text(busy ? I18n.t('Uploading') : I18n.t('Upload'), style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
            style: FilledButton.styleFrom(minimumSize: const Size(0, 34), padding: const EdgeInsets.symmetric(horizontal: 12)),
          ),
          child: list.isEmpty
              ? Blank(
                  title: I18n.t(widget.patientId == 0 ? 'No prescription in your file yet' : 'No prescription uploaded yet'),
                  body: I18n.t(widget.patientId == 0
                      ? 'Anything the clinic uploads for you, a paper from another hospital or a specialist letter, appears here.'
                      : 'Photograph the paper the patient brought, or attach a PDF. It stays in the case study for the doctor and for the patient.'),
                  icon: Icons.upload_file_rounded,
                )
              : Column(children: [
                  for (final f in list.take(widget.compact ? 3 : 20))
                    RowTile(
                      leading: IconChip(
                        (f['mime'] ?? '').toString().contains('pdf') ? Icons.picture_as_pdf_rounded : Icons.image_rounded,
                        color: (f['mime'] ?? '').toString().contains('pdf') ? T.heart : T.brand,
                        size: 36,
                      ),
                      title: '${f['title']}',
                      sub: '${((f['bytes'] ?? 0) / 1024).round()} KB · ${f['uploaded_by_name'] ?? f['doctor_name'] ?? ''} · ${f['created_at']}',
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        IconButton(
                          tooltip: I18n.t('Open'),
                          onPressed: () => _open(f),
                          icon: const Icon(Icons.open_in_new_rounded, size: 18, color: T.brand),
                        ),
                        if (Api.role == 'doctor' || Api.role == 'admin')
                          IconButton(
                            tooltip: I18n.t('Delete'),
                            onPressed: () async {
                              try {
                                await Api.delete('/api/prescriptions/${f['id']}');
                                reload();
                              } on ApiError catch (e) {
                                if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
                              }
                            },
                            icon: const Icon(Icons.delete_outline_rounded, size: 18, color: T.muted),
                          ),
                      ]),
                    ),
                ]),
        ),
      );

  /// Images open inside the app; a PDF goes to the phone's browser, which is where a
  /// PDF actually belongs. Both use the same token-carrying link.
  Future<void> _open(Map f) async {
    final url = '${Api.base}/api/prescriptions/${f['id']}/file?token=${Api.token}';
    if ((f['mime'] ?? '').toString().startsWith('image/')) {
      final bytes = await Api.raw(url);
      if (bytes == null) return;
      if (!mounted) return;
      showDialog(
        context: context,
        builder: (c) => Dialog(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            AppBar(title: Text('${f['title']}', style: Tx.h3), automaticallyImplyLeading: false, actions: [IconButton(onPressed: () => Navigator.pop(c), icon: const Icon(Icons.close))]),
            Flexible(child: InteractiveViewer(child: Image.memory(bytes, fit: BoxFit.contain))),
          ]),
        ),
      );
    } else {
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    }
  }
}
