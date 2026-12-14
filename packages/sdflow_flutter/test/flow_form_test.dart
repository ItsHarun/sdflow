// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sdflow_flutter/sdflow_flutter.dart';

final _definition = FlowDefinition.parse({
  'sdflow': 1,
  'id': 'signup',
  'version': '1',
  'initial': 'name',
  'states': {
    'name': {
      'meta': {'view': 'form'},
      'form': {
        'fields': {
          'name': {
            'type': 'string',
            'required': true,
            'bind': '/name',
            'messages': {'required': 'Enter your name'},
          },
        },
      },
      'on': {'SUBMIT': 'next'},
    },
    'next': {
      'meta': {'view': 'form'},
      'on': {'DONE': 'done'},
    },
    'done': {'type': 'final'},
  },
});

/// A view that shows its prefill and errors, and submits what was typed.
Widget _form(BuildContext context, FlowStep step) {
  final value = step.initialValues['name'] as String? ?? '';
  return Scaffold(
    appBar: AppBar(automaticallyImplyLeading: step.canGoBack),
    body: Column(children: [
      Text('state:${step.state} prefill:$value'),
      for (final e in step.formErrors.entries)
        Text('error:${e.key}:${e.value.message}'),
      TextButton(
          onPressed: () => step.send('SUBMIT', {'name': ''}),
          child: const Text('submit empty')),
      TextButton(
          onPressed: () => step.send('SUBMIT', {'name': 'Ada'}),
          child: const Text('submit Ada')),
    ]),
  );
}

void main() {
  testWidgets('a view shows form errors, and prefill after BACK',
      (tester) async {
    final engine = FlowEngine(_definition, registry: const FlowRegistry())
      ..start();
    addTearDown(engine.dispose);
    await tester.pumpWidget(MaterialApp(
      home: FlowNavigator(engine: engine, views: {'form': _form}),
    ));
    expect(find.text('state:name prefill:'), findsOneWidget);
    expect(FlowStep.of(tester.element(find.text('state:name prefill:'))).form,
        isNotNull);

    await tester.tap(find.text('submit empty'));
    await tester.pumpAndSettle();
    expect(find.text('error:name:Enter your name'), findsOneWidget);

    await tester.tap(find.text('submit Ada'));
    await tester.pumpAndSettle();
    expect(find.text('state:next prefill:'), findsOneWidget);
    expect(engine.snapshot.context, {'name': 'Ada'});

    engine.back();
    await tester.pumpAndSettle();
    expect(find.text('state:name prefill:Ada'), findsOneWidget);
    expect(find.textContaining('error:'), findsNothing);
  });
}
