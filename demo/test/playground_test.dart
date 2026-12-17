// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sdflow_demo/playground.dart';
import 'package:sdflow_demo/presets.dart';
import 'package:sdflow_demo/theme.dart';
import 'package:sdflow_demo/views.dart';

Future<void> _pump(WidgetTester tester, {double width = 1400}) async {
  tester.view
    ..physicalSize = Size(width, 1000)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(Brightness.light),
      home: const Playground(debounce: Duration.zero),
    ),
  );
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
      expect(
        find.textContaining('Valid ·'),
        findsOneWidget,
        reason: preset.name,
      );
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
      find.widgetWithText(TextField, "Guardian's email"),
      'no-at-sign',
    );
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text("That doesn't look like an email"), findsOneWidget);
    expect(
      find.textContaining('form in "guardian" rejected: email pattern'),
      findsAtLeastNWidgets(1),
    );

    await tester.enterText(
      find.widgetWithText(TextField, "Guardian's email"),
      'a@b.co',
    );
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Finish'));
    await tester.pumpAndSettle();
    expect(find.text('Finished'), findsOneWidget);
  });

  testWidgets('the checkout preset runs through its sections', (tester) async {
    await _pump(tester);
    await tester.tap(find.byType(DropdownButton<Preset>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Checkout in sections').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Check out'));
    await tester.pumpAndSettle();
    expect(find.text('Delivery · Step 1 of 2'), findsOneWidget);
    expect(find.textContaining('delivery › address'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Street'), '1 Main');
    await tester.enterText(find.widgetWithText(TextField, 'Postcode'), '12345');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Delivery · Step 2 of 2'), findsOneWidget);

    await tester.tap(find.text('This evening'));
    await tester.pumpAndSettle();
    expect(find.text('Payment · Step 1 of 1'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Card number'),
      '4242424242424242',
    );
    await tester.tap(find.text(r'Pay $18.50'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1100));
    await tester.pumpAndSettle();
    expect(find.text('Order placed'), findsOneWidget);
    expect(find.textContaining('"slot": "evening"'), findsAtLeastNWidgets(1));
  });

  testWidgets('cancel bubbles from a step to its section', (tester) async {
    await _pump(tester);
    await tester.tap(find.byType(DropdownButton<Preset>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Checkout in sections').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Check out'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Street'), '1 Main');
    await tester.enterText(find.widgetWithText(TextField, 'Postcode'), '12345');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel the order'));
    await tester.pumpAndSettle();
    expect(find.text('Order cancelled'), findsOneWidget);
  });

  testWidgets('the sign-in code expires after its delay', (tester) async {
    await _pump(tester);
    await tester.tap(find.byType(DropdownButton<Preset>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign in with a code').last);
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextField, 'Phone number'),
      '5550100',
    );
    await tester.tap(find.text('Send code'));
    await tester.pump(const Duration(milliseconds: 1300));
    await tester.pumpAndSettle();
    expect(find.text('Enter the code'), findsOneWidget);
    expect(find.byType(Countdown), findsOneWidget);

    await tester.pump(const Duration(seconds: 60));
    await tester.pumpAndSettle();
    expect(find.text('The code expired'), findsOneWidget);
    await tester.tap(find.text('Start again'));
    await tester.pumpAndSettle();
    expect(find.text('Send code'), findsOneWidget);
  });

  testWidgets('the A2UI preset runs its screens from the definition', (
    tester,
  ) async {
    await _pump(tester);
    await tester.tap(find.byType(DropdownButton<Preset>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign in with A2UI').last);
    await tester.pumpAndSettle();

    final phone = find.byWidgetPredicate(
      (w) => w is EditableText && w.controller.text.isEmpty,
    );
    await tester.tap(find.text('Send code'));
    await tester.pumpAndSettle();
    expect(find.text('Enter your phone number'), findsOneWidget);

    await tester.enterText(phone.last, '5550100');
    await tester.tap(find.text('Send code'));
    await tester.pump(const Duration(milliseconds: 1300));
    await tester.pumpAndSettle();
    expect(find.text("Sent to 5550100. It's 123456."), findsOneWidget);

    await tester.enterText(phone.last, '123456');
    await tester.tap(find.text('Verify'));
    await tester.pumpAndSettle();
    expect(find.text('Signed in'), findsOneWidget);
  });

  testWidgets('editing reports problems and keeps the last valid flow', (
    tester,
  ) async {
    await _pump(tester);

    await _edit(tester, '{"sdflow": 1,');
    expect(find.textContaining('json_syntax'), findsOneWidget);
    expect(find.text('How old are you?'), findsOneWidget);

    await _edit(
      tester,
      presets.first.json.replaceFirst(
        '"target": "guardian"',
        '"target": "nowhere"',
      ),
    );
    expect(find.textContaining('unknown_target'), findsOneWidget);
    expect(find.textContaining('runs the last valid version'), findsOneWidget);

    await _edit(
      tester,
      presets.first.json.replaceFirst(
        '"title": "How old are you?"',
        '"title": "Age?"',
      ),
    );
    expect(find.text('Age?'), findsOneWidget);
  });

  testWidgets('a narrow window opens on the preview and switches with tabs', (
    tester,
  ) async {
    await _pump(tester, width: 600);
    expect(find.byType(SegmentedButton<int>), findsOneWidget);
    expect(find.text('How old are you?'), findsOneWidget);
    await tester.tap(find.text('Editor'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Valid ·'), findsOneWidget);
  });
}
