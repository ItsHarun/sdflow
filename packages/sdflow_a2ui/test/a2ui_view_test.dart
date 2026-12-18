import 'package:a2ui_flutter/basic_catalog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sdflow_a2ui/sdflow_a2ui.dart';
import 'package:sdflow_flutter/sdflow_flutter.dart';

Map<String, Object?> _text(String id, Object text) => {
  'id': id,
  'component': 'Text',
  'text': text,
};

Map<String, Object?> _button(
  String id,
  String label,
  Map<String, Object?> event,
) => {
  'id': id,
  'component': 'Button',
  'child': '${id}_label',
  'action': {'event': event},
};

Map<String, Object?> _screen(
  List<Map<String, Object?>> components, {
  Map<String, Object?>? dataModel,
}) => {
  'view': 'a2ui',
  'a2ui': {
    'components': [
      {
        'id': 'root',
        'component': 'Column',
        'children': [
          for (final c in components)
            if (!(c['id'] as String).endsWith('_label')) c['id'],
        ],
      },
      ...components,
    ],
    'dataModel': ?dataModel,
  },
};

final _signIn = FlowDefinition.parse({
  'sdflow': 1,
  'id': 'sign-in',
  'version': '1',
  'initial': 'phone',
  'states': {
    'phone': {
      'meta': _screen(
        [
          {
            'id': 'field',
            'component': 'TextField',
            'label': 'Phone number',
            'value': {'@path': '/form/phone'},
          },
          _text('error', {'@path': '/sdflow/errors/phone/message'}),
          _button('send', 'Send code', {
            'name': 'SUBMIT',
            'context': {
              'phone': {'@path': '/form/phone'},
            },
          }),
          _text('send_label', 'Send code'),
        ],
        dataModel: {
          'form': {'phone': ''},
        },
      ),
      'form': {
        'fields': {
          'phone': {
            'type': 'string',
            'required': true,
            'pattern': r'^[0-9]{7,15}$',
            'maxLength': 15,
            'bind': '/phone',
            'messages': {'required': 'Enter your number'},
          },
        },
      },
      'on': {'SUBMIT': 'code'},
    },
    'code': {
      'meta': _screen([
        _text('sent', {'@path': '/sdflow/context/phone'}),
        _button('back', 'Change number', {'name': 'BACK'}),
        _text('back_label', 'Change number'),
        _button('again', 'Start over', {'name': 'RESTART'}),
        _text('again_label', 'Start over'),
      ]),
      'on': {'RESTART': 'intro'},
    },
    'intro': {
      'meta': {
        'history': false,
        ..._screen(
          [
            {
              'id': 'note',
              'component': 'TextField',
              'label': 'Note',
              'value': {'@path': '/note'},
            },
            _button('go', 'Go', {'name': 'GO'}),
            _text('go_label', 'Go'),
          ],
          dataModel: {'note': 'fresh'},
        ),
      },
      'on': {'GO': 'code'},
    },
  },
});

Future<FlowEngine> _pump(
  WidgetTester tester, {
  FlowDefinition? definition,
  List<FlowDefinition> flows = const [],
  FlowRegistry registry = const FlowRegistry(),
}) async {
  final engine = FlowEngine(
    definition ?? _signIn,
    registry: registry,
    flows: flows,
  )..start();
  addTearDown(engine.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: FlowNavigator(
        engine: engine,
        views: {
          'a2ui': a2uiView(catalogs: [basicCatalog()]),
        },
        // The basic catalog's inputs need a material_ui Material above them.
        pageBuilder: (c) => MaterialPage<void>(
          key: c.key,
          name: c.name,
          canPop: c.canPop,
          child: Scaffold(body: c.child),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return engine;
}

/// The text input currently holding [text].
Finder _field(String text) => find.byWidgetPredicate(
  (w) => w is EditableText && w.controller.text == text,
);

Future<void> _tap(WidgetTester tester, String label) async {
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a screen shows a store the flow names under /sdflow/stores', (
    tester,
  ) async {
    final cart = FlowStore({'label': '1 item'});
    final shop = FlowDefinition.parse({
      'sdflow': 1,
      'id': 'shop',
      'version': '1',
      'initial': 'basket',
      'states': {
        'basket': {
          'meta': _screen([
            _text('count', {'@path': '/sdflow/stores/cart/label'}),
          ]),
          'always': {
            'target': 'gone',
            'guard': {
              '==': [
                {'var': 'store.cart.label'},
                'empty',
              ],
            },
          },
        },
        'gone': {'type': 'final'},
      },
    });
    await _pump(
      tester,
      definition: shop,
      registry: FlowRegistry(stores: {'cart': cart}),
    );
    expect(find.text('1 item'), findsOneWidget);

    cart.set({'label': '2 items'});
    await tester.pumpAndSettle();
    expect(find.text('2 items'), findsOneWidget);
  });

  testWidgets('a subflow step draws from its own flow and context', (
    tester,
  ) async {
    final account = FlowDefinition.parse({
      'sdflow': 1,
      'id': 'account',
      'version': '1',
      'initial': 'phone',
      'context': {'phone': 'parent'},
      'states': {
        'phone': {
          'meta': _screen([
            _button('go', 'Sign in', {'name': 'NEXT'}),
            _text('go_label', 'Sign in'),
          ]),
          'on': {'NEXT': 'signIn'},
        },
        'signIn': {
          'invoke': {'flow': 'sign-in', 'onDone': 'done'},
        },
        'done': {'type': 'final'},
      },
    });
    final engine = await _pump(tester, definition: account, flows: [_signIn]);

    // The parent and the subflow both have a state named "phone".
    await _tap(tester, 'Sign in');
    expect(engine.snapshot.child?.state, 'phone');
    await tester.enterText(find.byType(EditableText), '5550100');
    await _tap(tester, 'Send code');

    expect(engine.snapshot.child?.state, 'code');
    expect(find.text('5550100'), findsOneWidget);
    expect(engine.snapshot.context, {'phone': 'parent'});

    await _tap(tester, 'Change number');
    expect(engine.snapshot.child?.state, 'phone');
    expect(_field('5550100'), findsOneWidget);
  });

  testWidgets('a button sends its event with what the user typed', (
    tester,
  ) async {
    final engine = await _pump(tester);
    expect(find.text('Phone number'), findsOneWidget);

    await tester.enterText(find.byType(EditableText), '5550100');
    await _tap(tester, 'Send code');

    expect(engine.snapshot.state, 'code');
    expect(engine.snapshot.context, {'phone': '5550100'});
    // The next screen reads the context through /sdflow.
    expect(find.text('5550100'), findsOneWidget);
  });

  testWidgets('form errors appear under /sdflow/errors and clear', (
    tester,
  ) async {
    final engine = await _pump(tester);

    await _tap(tester, 'Send code');
    expect(engine.snapshot.state, 'phone');
    expect(find.text('Enter your number'), findsOneWidget);

    await tester.enterText(find.byType(EditableText), '12');
    await _tap(tester, 'Send code');
    expect(find.text('Enter your number'), findsNothing);
    expect(engine.snapshot.formErrors.keys, ['phone']);
  });

  testWidgets('an action named BACK goes back and keeps what was typed', (
    tester,
  ) async {
    final engine = await _pump(tester);
    await tester.enterText(find.byType(EditableText), '5550100');
    await _tap(tester, 'Send code');

    await _tap(tester, 'Change number');
    expect(engine.snapshot.state, 'phone');
    expect(_field('5550100'), findsOneWidget);
  });

  testWidgets('a step whose page left the stack starts fresh', (tester) async {
    final engine = await _pump(tester);
    await tester.enterText(find.byType(EditableText), '5550100');
    await _tap(tester, 'Send code');
    await _tap(tester, 'Start over');
    expect(engine.snapshot.state, 'intro');

    await tester.enterText(find.byType(EditableText), 'edited');
    await _tap(tester, 'Go');
    // intro is out of history, so its page is gone; coming back rebuilds it.
    await _tap(tester, 'Start over');
    expect(_field('fresh'), findsOneWidget);
  });

  testWidgets('an invalid screen shows an error naming the state', (
    tester,
  ) async {
    final definition = FlowDefinition.parse({
      'sdflow': 1,
      'id': 'broken',
      'version': '1',
      'initial': 'broken',
      'states': {
        'broken': {
          'meta': {'view': 'a2ui', 'a2ui': 'not an object'},
          'on': {'END': 'done'},
        },
        'done': {'type': 'final'},
      },
    });
    await _pump(tester, definition: definition);
    final error = tester.widget<ErrorWidget>(find.byType(ErrorWidget));
    expect(error.message, contains('state "broken"'));
  });

  FlowDefinition single(Object? screen) => FlowDefinition.parse({
    'sdflow': 1,
    'id': 'single',
    'version': '1',
    'initial': 'only',
    'states': {
      'only': {
        'meta': {'view': 'a2ui', 'a2ui': screen},
        'on': {'END': 'done'},
      },
      'done': {'type': 'final'},
    },
  });

  testWidgets('a screen A2UI rejects shows its reason', (tester) async {
    await _pump(
      tester,
      definition: single({
        'components': [_text('bad-id', 'x')],
      }),
    );
    final error = tester.widget<ErrorWidget>(find.byType(ErrorWidget));
    expect(error.message, contains('state "only"'));
    expect(error.message, contains('bad-id'));
  });

  testWidgets('surface errors are reported, not swallowed', (tester) async {
    final engine = await _pump(
      tester,
      definition: single({
        'components': [
          {
            'id': 'root',
            'component': 'Column',
            'children': ['go'],
          },
          _button('go', 'Go', {'name': ''}),
          _text('go_label', 'Go'),
        ],
      }),
    );
    await tester.tap(find.text('Go'));
    await tester.pumpAndSettle();
    expect(tester.takeException().toString(), contains('INVALID_ACTION'));
    expect(engine.snapshot.state, 'only');
  });

  test('a2uiView needs a catalog', () {
    expect(() => a2uiView(catalogs: const []), throwsArgumentError);
  });
}
