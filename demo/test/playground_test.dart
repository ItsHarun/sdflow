// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sdflow_demo/playground.dart';
import 'package:sdflow_demo/presets.dart';
import 'package:sdflow_demo/theme.dart';

Future<void> _pump(WidgetTester tester, {double width = 1400}) async {
  tester.view
    ..physicalSize = Size(width, 1000)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: buildTheme(Brightness.light),
    home: const Playground(debounce: Duration.zero),
  ));
  await tester.pumpAndSettle();
}

Future<void> _edit(WidgetTester tester, String text) async {
  await tester.enterText(find.byKey(const ValueKey('editor')), text);
  await tester.pump();
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('every preset is a valid flow', (tester) async {
    await _pump(tester);
    for (final preset in presets) {
      await tester.tap(find.byType(DropdownButton<Preset>));
      await tester.pumpAndSettle();
      await tester.tap(find.text(preset.name).last);
      await tester.pumpAndSettle();
      expect(find.textContaining('Valid ·'), findsOneWidget,
          reason: preset.name);
    }
  });

  testWidgets('the age gate runs in the preview', (tester) async {
    await _pump(tester);
    expect(find.text('How old are you?'), findsOneWidget);

    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Enter your age'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Age'), '17.5');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Use a whole number'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, 'Age'), '17');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text("Your guardian's email"), findsOneWidget);

    await tester.enterText(
        find.widgetWithText(TextField, "Guardian's email"), 'no-at-sign');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text("That doesn't look like an email"), findsOneWidget);
    expect(find.textContaining('form in "guardian" rejected: email pattern'),
        findsAtLeastNWidgets(1));

    await tester.enterText(
        find.widgetWithText(TextField, "Guardian's email"), 'a@b.co');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Finish'));
    await tester.pumpAndSettle();
    expect(find.text('Finished'), findsOneWidget);
  });

  testWidgets('editing reports problems and keeps the last valid flow',
      (tester) async {
    await _pump(tester);

    await _edit(tester, '{"sdflow": 1,');
    expect(find.textContaining('json_syntax'), findsOneWidget);
    expect(find.text('How old are you?'), findsOneWidget);

    await _edit(
        tester,
        presets.first.json
            .replaceFirst('"target": "guardian"', '"target": "nowhere"'));
    expect(find.textContaining('unknown_target'), findsOneWidget);
    expect(find.textContaining('runs the last valid version'), findsOneWidget);

    await _edit(
        tester,
        presets.first.json
            .replaceFirst('"title": "How old are you?"', '"title": "Age?"'));
    expect(find.text('Age?'), findsOneWidget);
  });

  testWidgets('a narrow window opens on the preview and switches with tabs',
      (tester) async {
    await _pump(tester, width: 600);
    expect(find.byType(SegmentedButton<int>), findsOneWidget);
    expect(find.text('How old are you?'), findsOneWidget);
    await tester.tap(find.text('Editor'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Valid ·'), findsOneWidget);
  });
}
