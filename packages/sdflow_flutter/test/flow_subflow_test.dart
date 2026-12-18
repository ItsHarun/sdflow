// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sdflow_flutter/sdflow_flutter.dart';

final _checkout = FlowDefinition.parse({
  'sdflow': 1,
  'id': 'checkout',
  'version': '1',
  'initial': 'cart',
  'states': {
    'cart': {
      'meta': {'view': 'step', 'title': 'Cart'},
      'on': {'NEXT': 'address'},
    },
    'address': {
      'invoke': {'flow': 'addr', 'onDone': 'pay'},
    },
    'pay': {
      'meta': {'view': 'step', 'title': 'Pay'},
      'on': {'NEXT': 'paid'},
    },
    'paid': {'type': 'final'},
  },
});

// Its first state is named like a parent state, to show page ids can't clash.
final _addr = FlowDefinition.parse({
  'sdflow': 1,
  'id': 'addr',
  'version': '1',
  'initial': 'cart',
  'states': {
    'cart': {
      'meta': {'view': 'step', 'title': 'Pick'},
      'on': {'NEXT': 'confirm'},
    },
    'confirm': {
      'meta': {'view': 'step', 'title': 'Confirm'},
      'on': {'NEXT': 'done'},
    },
    'done': {'type': 'final'},
  },
});

Widget _step(BuildContext context, FlowStep step) => Scaffold(
      body: Column(children: [
        Text('${step.id} ${step.meta['title']} current:${step.isCurrent}'),
        TextButton(
            onPressed: () => step.send('NEXT'), child: const Text('next')),
      ]),
    );

void main() {
  late FlowEngine engine;

  Future<void> pump(WidgetTester tester) async {
    engine =
        FlowEngine(_checkout, registry: const FlowRegistry(), flows: [_addr])
          ..start();
    addTearDown(engine.dispose);
    await tester.pumpWidget(MaterialApp(
      home: FlowNavigator(engine: engine, views: {'step': _step}),
    ));
  }

  List<String?> pageNames(WidgetTester tester) => [
        for (final page
            in tester.widget<Navigator>(find.byType(Navigator).last).pages)
          page.name,
      ];

  Future<void> next(WidgetTester tester) async {
    await tester.tap(find.text('next').last);
    await tester.pumpAndSettle();
  }

  Future<void> pop(WidgetTester tester) async {
    await tester.state<NavigatorState>(find.byType(Navigator).last).maybePop();
    await tester.pumpAndSettle();
  }

  testWidgets('a subflow\'s steps join the page stack under path ids',
      (tester) async {
    await pump(tester);
    await next(tester);
    expect(find.text('address/cart Pick current:true'), findsOneWidget);
    expect(pageNames(tester), ['cart', 'address/cart']);

    await next(tester);
    expect(find.text('address/confirm Confirm current:true'), findsOneWidget);
    expect(pageNames(tester), ['cart', 'address/cart', 'address/confirm']);
  });

  testWidgets('pops go back inside the subflow, then out of it',
      (tester) async {
    await pump(tester);
    await next(tester);
    await next(tester);

    await pop(tester);
    expect(find.text('address/cart Pick current:true'), findsOneWidget);
    expect(engine.snapshot.child?.state, 'cart');

    await pop(tester);
    expect(find.text('cart Cart current:true'), findsOneWidget);
    expect(engine.snapshot.child, isNull);
    expect(pageNames(tester), ['cart']);
  });

  testWidgets('a finished subflow shows its first step under the next page',
      (tester) async {
    await pump(tester);
    await next(tester);
    await next(tester);
    await next(tester);
    expect(find.text('pay Pay current:true'), findsOneWidget);
    expect(pageNames(tester), ['cart', 'address/cart', 'pay']);

    // BACK starts the subflow again on the page that was already there.
    await pop(tester);
    expect(find.text('address/cart Pick current:true'), findsOneWidget);
    expect(pageNames(tester), ['cart', 'address/cart']);
  });

  testWidgets('a subflow that ends with no transition shows the state itself',
      (tester) async {
    final held = FlowDefinition.parse({
      'sdflow': 1,
      'id': 'held',
      'version': '1',
      'initial': 'cart',
      'states': {
        'cart': {
          'meta': {'view': 'step', 'title': 'Cart'},
          'on': {'NEXT': 'address'},
        },
        'address': {
          'meta': {'view': 'step', 'title': 'Held'},
          'invoke': {
            'flow': 'addr',
            'onDone': {
              'target': 'paid',
              'guard': {
                '==': [1, 2],
              },
            },
          },
        },
        'paid': {'type': 'final'},
      },
    });
    engine = FlowEngine(held, registry: const FlowRegistry(), flows: [_addr])
      ..start();
    addTearDown(engine.dispose);
    await tester.pumpWidget(MaterialApp(
      home: FlowNavigator(engine: engine, views: {'step': _step}),
    ));
    await next(tester);
    await next(tester);
    await next(tester);
    expect(engine.snapshot.state, 'address');
    expect(engine.snapshot.child, isNull);
    expect(find.text('address Held current:true'), findsOneWidget);
    expect(pageNames(tester), ['cart', 'address']);
  });
}
