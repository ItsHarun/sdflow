// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../example/main.dart';

void main() {
  testWidgets('the example runs the onboarding flow to the end',
      (tester) async {
    await tester
        .pumpWidget(OnboardingApp(saveProfile: (_) => Future<Object?>.value()));
    await tester.pumpAndSettle();
    expect(find.text('Your name'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Ada');
    await tester.tap(find.byIcon(Icons.check));
    await tester.pumpAndSettle();
    expect(find.text('All set!'), findsOneWidget);
    expect(find.byType(BackButton), findsNothing);

    await tester.tap(find.byIcon(Icons.arrow_forward));
    await tester.pump();
    // The final state has no view: the last page stays until the host reacts.
    expect(find.byType(ErrorWidget), findsNothing);
    await tester.pumpAndSettle();
    expect(find.text('Finished: {name: Ada}'), findsOneWidget);
  });
}
