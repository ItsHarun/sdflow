import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sdflow_flutter/sdflow_flutter.dart';

final _definition = FlowDefinition.parse({
  'sdflow': 1,
  'id': 'wizard',
  'version': '1',
  'initial': 'one',
  'states': {
    'one': {
      'meta': {'view': 'page'},
      'on': {'NEXT': 'two'},
    },
    'two': {
      'meta': {'view': 'page'},
      'on': {'NEXT': 'loading'},
    },
    'loading': {
      'meta': {'view': 'spinner', 'history': false},
      'invoke': {'src': 'save', 'onDone': 'locked'},
    },
    'locked': {
      'meta': {'view': 'page', 'back': false},
      'on': {'NEXT': 'done'},
    },
    'done': {
      'type': 'final',
      'output': '/context',
      'meta': {'view': 'page'},
    },
  },
});

/// A view that shows its state key and offers NEXT and a Navigator pop.
/// `automaticallyImplyLeading: step.canGoBack` is the documented pattern:
/// AppBar ignores Page.canPop when deciding whether to show a back arrow.
Widget _page(BuildContext context, FlowStep step) => Scaffold(
      appBar: AppBar(
        title: Text('state:${step.state}'),
        automaticallyImplyLeading: step.canGoBack,
      ),
      body: Column(children: [
        TextButton(
            onPressed: () => step.send('NEXT'), child: const Text('next')),
        TextButton(
          onPressed: () => Navigator.of(context).maybePop(),
          child: const Text('pop'),
        ),
      ]),
    );

Widget _spinner(BuildContext context, FlowStep step) =>
    const Scaffold(body: Text('spinner'));

FlowEngine _engine({Completer<Object?>? save}) => FlowEngine(
      _definition,
      registry: FlowRegistry(services: {
        'save': (_) => (save ?? (Completer<Object?>()..complete())).future,
      }),
    )..start();

Future<void> _pump(
  WidgetTester tester,
  FlowEngine engine, {
  void Function(Object?)? onDone,
  Map<String, FlowViewBuilder>? views,
  FlowViewBuilder? fallback,
  FlowPageBuilder? pageBuilder,
}) async {
  await tester.pumpWidget(MaterialApp(
    home: FlowNavigator(
      engine: engine,
      views: views ?? {'page': _page, 'spinner': _spinner},
      fallback: fallback,
      pageBuilder: pageBuilder,
      onDone: onDone,
    ),
  ));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String label) async {
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a view reading a store redraws when it changes', (
    tester,
  ) async {
    final cart = FlowStore({'count': 1});
    final engine = FlowEngine(
        FlowDefinition.parse({
          'sdflow': 1,
          'id': 'shop',
          'version': '1',
          'initial': 'basket',
          'states': {
            'basket': {
              'meta': {'view': 'basket'},
              'on': {
                'ADD': {
                  'actions': {
                    'type': 'increment',
                    'params': {'store': 'cart', 'path': '/count'},
                  },
                },
              },
            },
          },
        }),
        registry: FlowRegistry(stores: {'cart': cart}))
      ..start();
    addTearDown(engine.dispose);
    await tester.pumpWidget(MaterialApp(
      home: FlowNavigator(engine: engine, views: {
        'basket': (context, step) =>
            Text('items: ${step.store('cart')?['count']}'),
      }),
    ));
    expect(find.text('items: 1'), findsOneWidget);

    cart.set({'count': 4});
    await tester.pumpAndSettle();
    expect(find.text('items: 4'), findsOneWidget);

    engine.send(const FlowEvent('ADD'));
    await tester.pumpAndSettle();
    expect(find.text('items: 5'), findsOneWidget);
  });

  testWidgets('renders the current state from its meta.view', (tester) async {
    await _pump(tester, _engine());
    expect(find.text('state:one'), findsOneWidget);
  });

  testWidgets('a view sends events and the next page is pushed',
      (tester) async {
    final engine = _engine();
    await _pump(tester, engine);

    await _tap(tester, 'next');

    expect(engine.snapshot.state, 'two');
    expect(find.text('state:two'), findsOneWidget);
    // The previous step stays mounted below, as a real page stack.
    expect(find.text('state:one', skipOffstage: false), findsOneWidget);
  });

  testWidgets('Navigator.maybePop from a view goes back in the engine',
      (tester) async {
    final engine = _engine();
    await _pump(tester, engine);
    await _tap(tester, 'next');

    await _tap(tester, 'pop');

    expect(engine.snapshot.state, 'one');
    expect(engine.snapshot.history, isEmpty);
    expect(find.text('state:one'), findsOneWidget);
    expect(find.text('state:two', skipOffstage: false), findsNothing);
  });

  testWidgets('Android system back goes back in the engine', (tester) async {
    final engine = _engine();
    await _pump(tester, engine);
    await _tap(tester, 'next');

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(engine.snapshot.state, 'one');
    expect(find.text('state:one'), findsOneWidget);
  });

  testWidgets('the AppBar back button goes back in the engine', (tester) async {
    final engine = _engine();
    await _pump(tester, engine);
    await _tap(tester, 'next');

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    expect(engine.snapshot.state, 'one');
  });

  testWidgets('meta.back false blocks every kind of back', (tester) async {
    final engine = _engine();
    await _pump(tester, engine);
    await _tap(tester, 'next');
    await _tap(tester, 'next'); // -> loading -> locked

    expect(engine.snapshot.state, 'locked');
    expect(find.byType(BackButton), findsNothing);
    await _tap(tester, 'pop');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(engine.snapshot.state, 'locked');
    expect(find.text('state:locked'), findsOneWidget);
  });

  testWidgets('a transient loading step is replaced, not stacked',
      (tester) async {
    final save = Completer<Object?>();
    final engine = _engine(save: save);
    await _pump(tester, engine);
    await _tap(tester, 'next');
    await _tap(tester, 'next');
    expect(find.text('spinner'), findsOneWidget);

    save.complete();
    await tester.pumpAndSettle();

    expect(find.text('state:locked'), findsOneWidget);
    expect(find.text('spinner', skipOffstage: false), findsNothing);
    expect(engine.snapshot.history, ['one', 'two']);
  });

  testWidgets('onDone fires once with the output', (tester) async {
    final outputs = <Object?>[];
    final engine = _engine();
    await _pump(tester, engine, onDone: outputs.add);
    await _tap(tester, 'next');
    await _tap(tester, 'next');
    await _tap(tester, 'next'); // locked -> done
    await tester.pump();

    expect(engine.snapshot.status, FlowStatus.done);
    expect(outputs, [<String, Object?>{}]);
  });

  testWidgets('an unregistered view shows an error naming it', (tester) async {
    await _pump(tester, _engine(), views: {});
    expect(find.byType(ErrorWidget), findsOneWidget);
  });

  testWidgets('fallback renders states whose view is not registered',
      (tester) async {
    await _pump(tester, _engine(),
        views: {}, fallback: (_, step) => Text('fallback:${step.state}'));
    expect(find.text('fallback:one'), findsOneWidget);
  });

  testWidgets('FlowStep.of outside a flow page throws a FlutterError',
      (tester) async {
    late Object error;
    await tester.pumpWidget(Builder(builder: (context) {
      try {
        FlowStep.of(context);
      } catch (e) {
        error = e;
      }
      return const SizedBox();
    }));
    expect(error, isA<FlutterError>());
  });

  group('with pageBuilder: MaterialPage on iOS', () {
    Page<void> material(FlowPageConfig c) => MaterialPage<void>(
        key: c.key, name: c.name, canPop: c.canPop, child: c.child);

    Future<void> swipeBack(WidgetTester tester) async {
      await tester.dragFrom(const Offset(2, 300), const Offset(500, 0));
      await tester.pumpAndSettle();
    }

    testWidgets('the edge swipe goes back in the engine', (tester) async {
      final engine = _engine();
      await _pump(tester, engine, pageBuilder: material);
      await _tap(tester, 'next');

      await swipeBack(tester);

      expect(engine.snapshot.state, 'one');
      expect(find.text('state:one'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('meta.back false cannot be swiped away', (tester) async {
      final engine = _engine();
      await _pump(tester, engine, pageBuilder: material);
      await _tap(tester, 'next');
      await _tap(tester, 'next'); // -> loading -> locked

      await swipeBack(tester);

      expect(engine.snapshot.state, 'locked');
      expect(find.text('state:locked'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  });
}
