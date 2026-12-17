// Proof that the Ops centre only offers the sections a role can actually open,
// and that the pill strip is a scroller with edge arrows instead of a clipped row.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yash_clinic/core.dart';
import 'package:yash_clinic/design.dart';
import 'package:yash_clinic/screens/ops.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('each role gets exactly the sections the server allows it', () {
    List<String> names(String r) => opsTabsFor(r).map((t) => t.name).toList();

    // Admin still owns the whole centre.
    expect(names('admin').length, 15);
    expect(names('admin'), contains('Growth'));

    // Reception works follow-ups and claims, nothing else.
    expect(names('reception'), ['Follow-ups', 'Claims']);

    // Pharmacy sees its own stock desk, never the owner's money screens.
    expect(names('pharmacy'), ['Pharmacy', 'Equipment']);
    expect(names('pharmacy'), isNot(contains('Money')));
    expect(names('pharmacy'), isNot(contains('Growth')));

    // Doctor and lab reach their clinical quality desks.
    expect(names('doctor'), ['Follow-ups', 'Equipment', 'Quality']);
    expect(names('lab'), ['Equipment', 'Quality']);
    expect(names('nurse'), ['Follow-ups', 'Equipment']);

    // Nobody but admin ever sees the owner-only sections.
    for (final r in ['doctor', 'nurse', 'reception', 'pharmacy', 'lab']) {
      expect(names(r), isNot(contains('Overview')), reason: '$r must not see Overview');
      expect(names(r), isNot(contains('Security')), reason: '$r must not see Security');
      expect(names(r), isNot(contains('Growth')), reason: '$r must not see Growth');
      expect(names(r), isNot(contains('Reliability')), reason: '$r must not see Reliability');
    }
  });

  testWidgets('reception opens the Ops centre with no dead chips', (tester) async {
    Api.user = {'id': 6, 'name': 'Priya Reception', 'role': 'reception'};
    Api.token = 'test-token';
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: OpsCenter(initialTab: 'Follow-ups'))));
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Follow-ups'), findsWidgets);
    expect(find.text('Claims'), findsOneWidget);
    expect(find.text('Growth'), findsNothing);
    expect(find.text('Backup'), findsNothing);
    expect(find.text('Security'), findsNothing);
  });

  testWidgets('the pill strip scrolls and shows an arrow when sections are hidden', (tester) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final items = [for (var i = 0; i < 15; i++) 'Section $i'];
    var picked = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        backgroundColor: T.page,
        body: Padding(
          padding: const EdgeInsets.all(12),
          child: SegTabs(items: items, index: picked, onChanged: (i) => picked = i),
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));

    // A narrow screen cannot fit fifteen chips, so the strip must be scrollable
    // and must offer the right-hand arrow.
    expect(find.byIcon(Icons.chevron_right_rounded), findsOneWidget);
    final before = tester.widget<SingleChildScrollView>(find.byType(SingleChildScrollView)).controller!.offset;

    await tester.tap(find.byIcon(Icons.chevron_right_rounded));
    await tester.pump(); // start the animation frame
    await tester.pump(const Duration(milliseconds: 400));
    final after = tester.widget<SingleChildScrollView>(find.byType(SingleChildScrollView)).controller!.offset;
    expect(after, greaterThan(before), reason: 'the arrow must actually scroll the strip');

    // The last section is reachable, which is the whole point: Growth was hidden.
    await tester.drag(find.byType(SingleChildScrollView), const Offset(-2000, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Section 14'), findsOneWidget);
  });
}
