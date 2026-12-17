// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sdflow_flutter/sdflow_flutter.dart';

final _definition = FlowDefinition.parse({
  'sdflow': 1,
  'id': 'otp',
  'version': '1',
  'initial': 'sec',
  'states': {
    'sec': {
      'initial': 'code',
      'after': {'60000': 'expired'},
      'states': {
        'code': {
          'meta': {'view': 'step'},
          'after': {'30000': 'help'},
        },
      },
    },
    'help': {
      'meta': {'view': 'step'},
      'on': {'END': 'done'},
    },
    'expired': {
      'meta': {'view': 'step'},
      'on': {'END': 'done'},
    },
    'done': {'type': 'final'},
  },
});

Widget _step(BuildContext context, FlowStep step) => Text(
    'state:${step.state} timers:${step.timers.map((t) => '${t.state}/${t.delay}').join(',')}');

void main() {
  testWidgets('a delayed transition moves the page, and views see timers',
      (tester) async {
    final engine = FlowEngine(_definition, registry: const FlowRegistry())
      ..start();
    addTearDown(engine.dispose);
    await tester.pumpWidget(MaterialApp(
      home: FlowNavigator(engine: engine, views: {'step': _step}),
    ));
    expect(find.text('state:code timers:code/30000,sec/60000'), findsOneWidget);

    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(find.text('state:help timers:'), findsOneWidget);
    expect(engine.snapshot.timers, isEmpty);
  });
}
