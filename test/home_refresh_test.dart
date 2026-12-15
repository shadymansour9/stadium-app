import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:stadium_app/main.dart';

void main() {
  testWidgets('who is in: count, missing and share, also inside a dialog', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (ctx) => TextButton(
      onPressed: () => showDialog<void>(context: ctx, builder: (_) => AlertDialog(
        content: Column(mainAxisSize: MainAxisSize.min, children: [playersFill(have: 8, max: 14, amount: 400)]))),
      child: const Text('open'))))));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final texts = tester.widgetList<Text>(find.byType(Text)).map((t) => t.data ?? '').join(' ');
    expect(texts, contains('8/14'));
    expect(texts, contains('6'));
    expect(texts, contains('₪29'));
  });

  testWidgets('price per player: more players, smaller share', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: PriceSplitRow(total: 400, players: 14, maxPlayers: 15))));
    expect(find.text('₪29'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.add_rounded));
    await tester.pump();
    expect(find.text('₪27'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.add_rounded)); // already at the most players
    await tester.pump();
    expect(find.text('15'), findsOneWidget);
  });

  testWidgets('the hero draws and the button works', (tester) async {
    var found = 0;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(
      child: HomeHero(firstName: 'Dana', onFind: () => found++)))));
    await tester.pump(const Duration(seconds: 3));
    expect(tester.takeException(), isNull);
    await tester.tap(find.byType(ElevatedButton));
    expect(found, 1);
    await tester.pumpWidget(const SizedBox()); // stop the animation
  });
}
