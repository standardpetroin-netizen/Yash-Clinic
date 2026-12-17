import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yash_clinic/i18n.dart';
import 'package:yash_clinic/screens/language.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('every language has a code, a native name and an English name', () {
    expect(kLangs.length, 13);
    for (final l in kLangs) {
      expect(l.code.isNotEmpty && l.native.isNotEmpty && l.english.isNotEmpty, true);
    }
    expect(kLangs.where((l) => l.rtl).map((l) => l.code), ['ur']);
  });

  test('English is the default and returns labels untouched', () async {
    await I18n.load();
    expect(I18n.code, 'en');
    expect(I18n.chosen, false);
    expect(I18n.t('Login'), 'Login');
  });

  test('choosing a language translates the app and persists it', () async {
    await I18n.load();
    await I18n.set('hi');
    expect(I18n.t('Login'), 'लॉगिन');
    expect(I18n.t('Next patient'), 'अगला मरीज़');
    expect(I18n.t('Bills'), 'बिल');
    // reload from prefs, as a cold start would
    I18n.code = 'en';
    await I18n.load();
    expect(I18n.code, 'hi');
    expect(I18n.chosen, true);
  });

  test('Hinglish and Urdu are real translations, Urdu is RTL', () async {
    await I18n.set('hinglish');
    expect(I18n.t('Logout'), 'Logout');
    expect(I18n.t('Queue'), 'Queue');
    await I18n.set('ur');
    expect(I18n.t('Login'), 'لاگ ان');
    expect(I18n.t('Bills'), 'بل');
    expect(I18n.isRtl, true);
  });

  test('regional languages translate the core and fall back to English', () async {
    await I18n.set('ta');
    expect(I18n.t('Login'), 'உள்நுழை');
    expect(I18n.t('Pay'), 'செலுத்து');
    expect(I18n.t('Some untranslated label'), 'Some untranslated label');
    await I18n.set('bn');
    expect(I18n.t('Patients'), 'রোগী');
    await I18n.set('pa');
    expect(I18n.t('Bills'), 'ਬਿੱਲ');
    await I18n.set('or');
    expect(I18n.t('Queue'), 'ଧାଡ଼ି');
  });

  testWidgets('the language screen lists all 13 and saves the pick', (tester) async {
    await tester.pumpWidget(MaterialApp(home: LanguageScreen(onDone: () {})));
    for (final l in kLangs) {
      expect(find.text(l.native), findsWidgets);
    }
    await tester.tap(find.text('हिन्दी').first);
    await tester.pumpAndSettle();
    expect(I18n.code, 'hi');
  });
}
