import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../example/main.dart';

/// The text input currently holding [text].
Finder _field(String text) => find.byWidgetPredicate(
  (w) => w is EditableText && w.controller.text == text,
);

void main() {
  testWidgets('the example signs in through three A2UI screens', (
    tester,
  ) async {
    await tester.pumpWidget(SignInApp(sendCode: (args) async => null));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Send code'));
    await tester.pumpAndSettle();
    expect(find.text('Enter your phone number'), findsOneWidget);

    await tester.enterText(_field(''), '5550100');
    await tester.tap(find.text('Send code'));
    await tester.pumpAndSettle();
    expect(find.text('Sent to 5550100. It is 123456.'), findsOneWidget);

    await tester.enterText(_field(''), '000000');
    await tester.tap(find.text('Verify'));
    await tester.pumpAndSettle();
    expect(find.text('That code is not right'), findsOneWidget);

    await tester.enterText(_field('000000'), '123456');
    await tester.tap(find.text('Verify'));
    await tester.pumpAndSettle();
    expect(find.text('Signed in: {phone: 5550100}'), findsOneWidget);
  });

  testWidgets('Change number goes back with the number kept', (tester) async {
    await tester.pumpWidget(SignInApp(sendCode: (args) async => null));
    await tester.pumpAndSettle();
    await tester.enterText(_field(''), '5550100');
    await tester.tap(find.text('Send code'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Change number'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Sign in'), findsOneWidget);
    expect(_field('5550100'), findsOneWidget);
  });
}
