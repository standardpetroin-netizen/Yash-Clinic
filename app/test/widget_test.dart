import 'package:flutter_test/flutter_test.dart';
import 'package:yash_clinic/main.dart';

void main() {
  testWidgets('App boots to splash', (tester) async {
    await tester.pumpWidget(const YashClinicApp());
    expect(find.text('Yash Clinic'), findsWidgets);
  });
}
