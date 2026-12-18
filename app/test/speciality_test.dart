// A speciality label must never split mid-word ("Cardiolo / gy"): on a narrow
// phone tile it shrinks to fit one line instead of wrapping.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yash_clinic/design.dart';

Widget wrap(Widget child) => MaterialApp(
      home: Scaffold(body: Center(child: SizedBox(width: 78, height: 120, child: child))),
    );

void main() {
  columnRule();

  for (final label in ['Cardiology', 'Paediatrics', 'Pharmacy', 'Lab tests']) {
    testWidgets('$label stays on one line in a narrow tile', (tester) async {
      await tester.pumpWidget(wrap(SpecialityTile(icon: Icons.favorite_border_rounded, label: label)));
      expect(tester.takeException(), isNull, reason: 'no overflow in the tile');
      final text = tester.widget<Text>(find.text(label));
      expect(text.maxLines, 1, reason: 'the label is a single line');
      expect(text.softWrap, isFalse, reason: 'the label never wraps');
      expect(find.byType(FittedBox), findsWidgets, reason: 'it scales down to fit');
      final size = tester.getSize(find.text(label));
      expect(size.height, lessThan(20), reason: 'one line tall, not two');
    });
  }

  testWidgets('a long label still fits the tile width after scaling', (tester) async {
    await tester.pumpWidget(wrap(const SpecialityTile(icon: Icons.medication_outlined, label: 'Cardiology and more')));
    expect(tester.takeException(), isNull);
    final box = tester.getRect(find.byType(FittedBox).first);
    expect(box.width, lessThanOrEqualTo(78), reason: 'scaled into the tile, never spilling out');
  });
}

void columnRule() {
  test('a phone gets three speciality tiles across, a desktop up to six', () {
    expect(specialityColumns(358), 3, reason: 'a 390px phone with padding');
    expect(specialityColumns(300), 3, reason: 'never fewer than three');
    expect(specialityColumns(500), 4);
    expect(specialityColumns(900), 6);
    expect(specialityColumns(1600), 6, reason: 'never more than six');
  });
}
