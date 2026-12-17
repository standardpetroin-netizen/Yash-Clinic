import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yash_clinic/main.dart';
import 'package:yash_clinic/screens/language.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('App boots to the splash, then asks for a language on first launch', (tester) async {
    await tester.pumpWidget(const YashClinicApp());
    await tester.pump();
    expect(find.text('Yash Clinic'), findsWidgets);
    expect(find.byType(Splash), findsOneWidget);

    // the splash holds for a beat, then the first-launch language step appears
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.pump();
    expect(find.byType(LanguageScreen), findsOneWidget);
    expect(find.text('हिन्दी'), findsWidgets);
  });
}
