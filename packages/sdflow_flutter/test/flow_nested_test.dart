// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sdflow_flutter/sdflow_flutter.dart';

final _definition = FlowDefinition.parse({
  'sdflow': 1,
  'id': 'nested',
  'version': '1',
  'initial': 'welcome',
  'states': {
    'welcome': {
      'meta': {'view': 'step'},
      'on': {'NEXT': 'kyc'},
    },
    'kyc': {
      'meta': {'title': 'Verify'},
      'initial': 'phone',
      'onDone': 'thanks',
      'states': {
        'phone': {
          'meta': {'view': 'step'},
          'on': {'NEXT': 'selfie'},
        },
        'selfie': {
          'meta': {'view': 'step'},
          'on': {'NEXT': 'kycDone'},
        },
        'kycDone': {'type': 'final'},
      },
    },
    'thanks': {
      'meta': {'view': 'step'},
      'on': {'NEXT': 'done'},
    },
    'done': {'type': 'final'},
  },
});

/// Shows the step's path and its section's title, if any.
Widget _step(BuildContext context, FlowStep step) {
  final section = step.path.length > 1
      ? step.engine.definition.metaOf(step.path.first)['title']
      : null;
  return Scaffold(
    body: Column(children: [
      Text('path:${step.path.join('/')} section:$section'),
      TextButton(onPressed: () => step.send('NEXT'), child: const Text('next')),
    ]),
  );
}

void main() {
  testWidgets('steps inside a section render as pages and see their path',
      (tester) async {
    final engine = FlowEngine(_definition, registry: const FlowRegistry())
      ..start();
    addTearDown(engine.dispose);
    await tester.pumpWidget(MaterialApp(
      home: FlowNavigator(engine: engine, views: {'step': _step}),
    ));
    expect(find.text('path:welcome section:null'), findsOneWidget);

    await tester.tap(find.text('next'));
    await tester.pumpAndSettle();
    expect(find.text('path:kyc/phone section:Verify'), findsOneWidget);

    await tester.tap(find.text('next'));
    await tester.pumpAndSettle();
    expect(find.text('path:kyc/selfie section:Verify'), findsOneWidget);

    // Finishing the section moves on through its onDone.
    await tester.tap(find.text('next'));
    await tester.pumpAndSettle();
    expect(find.text('path:thanks section:null'), findsOneWidget);
    expect(engine.snapshot.history, ['welcome', 'phone', 'selfie']);

    // Popping goes back into the section, one step at a time.
    await tester.state<NavigatorState>(find.byType(Navigator).last).maybePop();
    await tester.pumpAndSettle();
    expect(find.text('path:kyc/selfie section:Verify'), findsOneWidget);
    expect(engine.snapshot.state, 'selfie');
  });
}
