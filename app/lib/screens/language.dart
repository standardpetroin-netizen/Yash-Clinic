import 'package:flutter/material.dart';
import '../core.dart';
import '../i18n.dart';
import '../main.dart' show LogoMark;

/// Full-screen language choice, shown once right after the splash.
class LanguageScreen extends StatelessWidget {
  final VoidCallback onDone;
  const LanguageScreen({super.key, required this.onDone});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(22),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 20),
                  decoration: BoxDecoration(gradient: kGradient, borderRadius: BorderRadius.circular(24)),
                  child: Column(children: [
                    const LogoMark(size: 60, light: true),
                    const SizedBox(height: 12),
                    const Text('Yash Clinic', style: TextStyle(color: Colors.white, fontSize: 25, fontWeight: FontWeight.w900, letterSpacing: -.5)),
                    const SizedBox(height: 6),
                    const Text('Choose your language  ·  अपनी भाषा चुनें  ·  اپنی زبان چنیں',
                        textAlign: TextAlign.center, style: TextStyle(color: Colors.white70, fontSize: 12.5)),
                  ]),
                ),
                const SizedBox(height: 20),
                Text(I18n.t('Choose your language'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: kInk)),
                const SizedBox(height: 4),
                Text('${I18n.t('The app will use this language everywhere.')} ${I18n.t('You can change this later from the menu.')}',
                    style: const TextStyle(fontSize: 12.5, color: kMuted)),
                const SizedBox(height: 16),
                LayoutBuilder(builder: (context, c) {
                  final cols = c.maxWidth > 560 ? 3 : 2;
                  return GridView.count(
                    crossAxisCount: cols, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
                    mainAxisSpacing: 10, crossAxisSpacing: 10, childAspectRatio: cols == 3 ? 2.5 : 2.15,
                    children: [for (final l in kLangs) _LangCard(lang: l, selected: I18n.code == l.code, onTap: () => I18n.set(l.code))],
                  );
                }),
                const SizedBox(height: 18),
                FilledButton(
                  onPressed: () async {
                    if (!I18n.chosen) await I18n.set(I18n.code);
                    onDone();
                  },
                  child: Text(t('Continue')),
                ),
                const SizedBox(height: 6),
                Center(child: Text(t('You can change this later from the menu.'),
                    style: const TextStyle(fontSize: 11.5, color: kMuted))),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class _LangCard extends StatelessWidget {
  final AppLang lang; final bool selected; final VoidCallback onTap;
  const _LangCard({required this.lang, required this.selected, required this.onTap});
  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? kBlueSoft : Colors.white,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: selected ? kBrand : Color(0xFFDCE6F7), width: selected ? 2 : 1),
          ),
          child: Row(children: [
            Expanded(
              child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(lang.native, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: selected ? kBrand : kInk)),
                Text(kCoreOnly.contains(lang.code) ? '${lang.english} · core labels' : lang.english,
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 10.5, color: kMuted)),
              ]),
            ),
            if (selected) const Icon(Icons.check_circle, size: 18, color: kBrand),
          ]),
        ),
      ),
    );
  }
}

/// Bottom sheet used from the login screen and the app menu to switch language.
Future<void> showLanguageSheet(BuildContext context) async {
  await showModalBottomSheet(
    context: context,
    backgroundColor: Colors.white,
    showDragHandle: true,
    builder: (ctx) => StatefulBuilder(builder: (ctx, setLocal) {
      return SafeArea(child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(t('Choose your language'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: kInk)),
          const SizedBox(height: 12),
          Flexible(child: SingleChildScrollView(child: Wrap(spacing: 8, runSpacing: 8, children: [
            for (final l in kLangs)
              ChoiceChip(
                label: Text(l.native, style: TextStyle(fontWeight: FontWeight.w700, color: I18n.code == l.code ? Colors.white : kInk)),
                selected: I18n.code == l.code,
                selectedColor: kBrand,
                backgroundColor: Colors.white,
                side: BorderSide(color: I18n.code == l.code ? kBrand : Color(0xFFDCE6F7)),
                onSelected: (_) async { await I18n.set(l.code); setLocal(() {}); if (ctx.mounted) Navigator.pop(ctx); },
              ),
          ]))),
        ]),
      ));
    }),
  );
}
