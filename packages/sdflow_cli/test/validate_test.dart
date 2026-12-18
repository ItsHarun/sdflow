import 'package:sdflow/sdflow.dart';
import 'package:sdflow_cli/src/validate.dart';
import 'package:test/test.dart';

/// A flow that references a guard, an action, a service and two views, one of
/// them inside a compound state.
final JsonMap _flow = {
  'sdflow': 1,
  'id': 'f',
  'version': '1',
  'initial': 'a',
  'states': {
    'a': {
      'meta': {'view': 'form'},
      'entry': [
        'track',
        {
          'type': 'assign',
          'params': {'path': '/x', 'value': 1},
        },
      ],
      'on': {
        'NEXT': {'target': 'section', 'guard': 'isNew'},
        'SKIP': {
          'target': 'done',
          'guard': {
            '<': [
              {'var': 'context.x'},
              2,
            ],
          },
        },
      },
    },
    'section': {
      'initial': 'sending',
      'states': {
        'sending': {
          'meta': {'view': 'loading'},
          'invoke': {'src': 'sendCode', 'onDone': 'sent'},
        },
        'sent': {'type': 'final'},
      },
      'onDone': 'done',
    },
    'done': {'type': 'final'},
  },
};

const _everything = {
  'guards': ['isNew'],
  'actions': ['track'],
  'services': ['sendCode'],
  'views': ['form', 'loading'],
};

List<String> _codes(List<Problem> problems) =>
    [for (final p in problems) '${p.severity} ${p.code} ${p.path}'];

void main() {
  test('a valid flow has no problems', () {
    expect(validateFlow(_flow), isEmpty);
    expect(
        validateFlow(_flow, app: AppManifest.fromJson(_everything)), isEmpty);
  });

  test('structural problems are errors, with SPEC §6 codes and paths', () {
    final broken = {
      ..._flow,
      'states': {
        ...(_flow['states']! as JsonMap),
        'done': {
          'on': {'NEXT': 'nowhere'}
        },
      },
    };
    expect(_codes(validateFlow(broken)),
        contains('error unknown_target /states/done/on/NEXT'));
  });

  test('warnings are kept apart from errors', () {
    final unreachable = {
      ..._flow,
      'states': {
        ...(_flow['states']! as JsonMap),
        'orphan': {'type': 'final'},
      },
    };
    expect(_codes(validateFlow(unreachable)),
        ['warning unreachable_state /states/orphan']);
  });

  test('names the app lacks get the engine\'s codes and paths', () {
    final app = AppManifest.fromJson({
      'guards': <String>[],
      'actions': <String>[],
      'services': <String>[],
      'views': ['form'],
    });
    expect(
        _codes(validateFlow(_flow, app: app)),
        unorderedEquals([
          'error unknown_guard /states/a/on/NEXT/guard',
          'error unknown_action /states/a/entry/0',
          'error unknown_service /states/section/states/sending/invoke/src',
          'error unknown_view /states/section/states/sending/meta/view',
        ]));
  });

  test('a list the manifest leaves out is not checked', () {
    expect(
        validateFlow(_flow,
            app: AppManifest.fromJson({
              'views': ['form', 'loading']
            })),
        isEmpty);
  });

  test('built-in actions in a manifest are ignored', () {
    final app = AppManifest.fromJson({
      ..._everything,
      'actions': ['track', 'assign'],
    });
    expect(validateFlow(_flow, app: app), isEmpty);
  });

  test('stores are checked against the manifest\'s stores map', () {
    final JsonMap shop = {
      'sdflow': 1,
      'id': 'shop',
      'version': '1',
      'initial': 'menu',
      'states': {
        'menu': {
          'entry': [
            {
              'type': 'assign',
              'params': {'store': 'session', 'path': '/seen', 'value': true},
            },
          ],
          'on': {
            'NEXT': {
              'target': 'done',
              'guard': {
                '==': [
                  {'var': 'store.cart.count'},
                  0,
                ],
              },
            },
          },
        },
        'done': {'type': 'final'},
      },
    };
    expect(
        _codes(validateFlow(shop,
            app: AppManifest.fromJson({
              'stores': {'session': 'read'},
            }))),
        unorderedEquals([
          'error unknown_store /states/menu/on/NEXT/guard/==/0/var',
          'error read_only_store /states/menu/entry/0/params/store',
        ]));
    expect(
        validateFlow(shop,
            app: AppManifest.fromJson({
              'stores': {'session': 'write', 'cart': 'read'},
            })),
        isEmpty);
    // A manifest without "stores" doesn't check them.
    expect(validateFlow(shop, app: AppManifest.fromJson(<String, Object?>{})),
        isEmpty);
  });

  test('something that is not a flow object is an error', () {
    expect(
        _codes(validateFlow(['not', 'a', 'flow'])), ['error not_an_object ']);
  });

  group('a malformed manifest is rejected', () {
    for (final (name, json) in [
      ('not an object', <Object?>[]),
      ('unknown key', {'service': <String>[]}),
      ('not a list', {'guards': 'isNew'}),
      (
        'stores not read or write',
        {
          'stores': {'cart': 'rw'}
        }
      ),
      ('stores not a map', {'stores': <String>[]}),
      (
        'not names',
        {
          'views': [1]
        }
      ),
    ]) {
      test(name, () {
        expect(() => AppManifest.fromJson(json), throwsFormatException);
      });
    }
  });
}
