// The phone bottom bar used to squeeze ten labels into one row: "Dashboard"
// wrapped into "Dashbo ard" and neighbours overlapped. These tests hold the fix:
// five even slots, a More tile for the rest, and every section still reachable.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yash_clinic/design.dart';

List<NavItem> items(int n) => [for (var i = 0; i < n; i++) NavItem('Section $i', Icons.circle_outlined, const SizedBox())];

void main() {
  testWidgets('ten sections become four tabs and one More tile', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    var picked = 0;
    await tester.pumpWidget(MaterialApp(home: Scaffold(
      bottomNavigationBar: MobileNav(items: items(10), index: picked, onSelected: (i) => picked = i),
    )));
    await tester.pump();

    // four sections plus More, nothing else: no crowding possible
    expect(find.text('Section 0'), findsOneWidget);
    expect(find.text('Section 3'), findsOneWidget);
    expect(find.text('Section 4'), findsNothing);
    expect(find.text('Section 9'), findsNothing);
    expect(find.text('More'), findsOneWidget);

    // the More tile shows how many sections sit behind it
    expect(find.text('+6'), findsOneWidget);

    // opening More lists every section, including the hidden ones
    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    expect(find.text('All sections'), findsOneWidget);
    expect(find.text('Section 9'), findsOneWidget);

    // choosing one from the sheet selects it and closes the sheet
    await tester.tap(find.text('Section 9'));
    await tester.pumpAndSettle();
    expect(picked, 9);
    expect(find.text('All sections'), findsNothing);
  });

  testWidgets('a short nav fits without a More tile', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MaterialApp(home: Scaffold(
      bottomNavigationBar: MobileNav(items: items(4), index: 0, onSelected: (_) {}),
    )));
    await tester.pump();
    expect(find.text('More'), findsNothing);
    expect(find.text('Section 3'), findsOneWidget);
  });

  testWidgets('when the open section lives in More, the tile shows it instead of the word More', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MaterialApp(home: Scaffold(
      bottomNavigationBar: MobileNav(items: items(10), index: 7, onSelected: (_) {}),
    )));
    await tester.pump();
    // the user must be able to see where they are, so the tile carries the section
    expect(find.text('Section 7'), findsOneWidget);
    expect(find.text('More'), findsNothing);
  });
}
