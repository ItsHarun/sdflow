import 'dart:convert';
import 'dart:io';

import 'package:sdflow/sdflow.dart';
import 'package:sdflow_cli/src/simulate.dart';
import 'package:test/test.dart';

final JsonMap _flow = {
  'sdflow': 1,
  'id': 'f',
  'version': '1',
  'initial': 'a',
  'states': {
    'a': {
      'form': {
        'fields': {
          'name': {'type': 'string', 'required': true, 'bind': '/name'},
        },
      },
      'on': {'SUBMIT': 'b'},
    },
    'b': {
      'after': {'60000': 'c'},
    },
    'c': {'type': 'final'},
  },
};

ScenarioResult _run(JsonMap scenario) =>
    runScenario(scenario, scenario['definition'] ?? _flow,
        fallbackName: 'test');

void main() {
  group('every conformance fixture passes', () {
    final fixtures = Directory('../../conformance')
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.json'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    test('found the fixtures',
        () => expect(fixtures, hasLength(greaterThan(90))));
    for (final file in fixtures) {
      test(file.uri.pathSegments.last, () {
        final fixture = jsonDecode(file.readAsStringSync()) as JsonMap;
        final result =
            runScenario(fixture, fixture['definition'], fallbackName: 'x');
        expect(result.failures, isEmpty);
      });
    }
  });

  test('the trace shows moves, form errors, ignored events and context', () {
    final result = _run({
      'steps': [
        {
          'send': {'type': 'SUBMIT'}
        },
        {
          'send': {
            'type': 'SUBMIT',
            'data': {'name': 'Ada'}
          }
        },
        {
          'send': {'type': 'NOPE'}
        },
        {'advance': 60000},
      ],
    });
    expect(result.passed, isTrue);
    expect(result.trace, [
      startsWith('start '),
      allOf(contains('· a'), contains('form rejected: name required')),
      allOf(startsWith('SUBMIT {name}'), contains('→ b'),
          contains('context: name = "Ada"')),
      allOf(contains('· b'), contains('(NOPE ignored)')),
      allOf(startsWith('advance 1min'), contains('→ c'), contains('done')),
    ]);
  });

  test('a failed expectation names the step, the key and both values', () {
    final result = _run({
      'steps': [
        {
          'send': {
            'type': 'SUBMIT',
            'data': {'name': 'Ada'}
          },
          'expect': {
            'state': 'c',
            'context': {'name': 'Ada'}
          },
        },
      ],
    });
    expect(result.failures,
        ['step 0 (SUBMIT {name}): expected state "c", got "b"']);
  });

  test('timers and the virtual clock', () {
    final result = _run({
      'steps': [
        {
          'send': {
            'type': 'SUBMIT',
            'data': {'name': 'Ada'}
          }
        },
        {
          'advance': 59999,
          'expect': {
            'state': 'b',
            'timers': [
              {'state': 'b', 'delay': 60000}
            ],
          },
        },
        {
          'advance': 1,
          'expect': {'status': 'done', 'timers': <Object?>[]}
        },
      ],
    });
    expect(result.failures, isEmpty);
  });

  group('a malformed scenario fails instead of passing quietly', () {
    for (final (name, scenario, message) in [
      ('unknown scenario key', {'stepz': <Object?>[]}, 'unknown key "stepz"'),
      (
        'unknown step key',
        {
          'steps': [
            {'sned': <String, Object?>{}}
          ]
        },
        'step 0: unknown key "sned"'
      ),
      (
        'unknown expect key',
        {
          'steps': [
            {
              'expect': {'stat': 'a'}
            }
          ]
        },
        'step 0: unknown expect key "stat"'
      ),
      (
        'send without a type',
        {
          'steps': [
            {'send': <String, Object?>{}}
          ]
        },
        'step 0: "send" must be {type, data?}'
      ),
      (
        'negative advance',
        {
          'steps': [
            {'advance': -1}
          ]
        },
        'step 0: "advance" must be milliseconds'
      ),
      (
        'bad stores',
        {
          'stores': {
            'cart': {'items': <Object?>[]}
          }
        },
        '"stores.cart" must be {value: {...}, writable?: bool}'
      ),
      (
        'setStore on a store the scenario lacks',
        {
          'steps': [
            {
              'setStore': {'cart': <String, Object?>{}}
            }
          ]
        },
        'step 0: "setStore" must map known stores to objects'
      ),
      (
        'bad stubs',
        {
          'registry': {
            'guards': {'g': 'yes'}
          }
        },
        '"registry.guards" must map names to true or false'
      ),
    ]) {
      test(name, () => expect(_run(scenario).failures, contains(message)));
    }
  });

  test('stores: setStore shows in the trace and expect.stores checks', () {
    final result = _run({
      'definition': {
        'sdflow': 1,
        'id': 'shop',
        'version': '1',
        'initial': 'basket',
        'states': {
          'basket': {
            'always': {
              'target': 'menu',
              'guard': {
                '==': [
                  {'var': 'store.cart.items.0'},
                  null,
                ],
              },
            },
            'on': {
              'ADD': {
                'actions': {
                  'type': 'assign',
                  'params': {
                    'store': 'cart',
                    'path': '/items',
                    'value': ['tea'],
                  },
                },
              },
            },
          },
          'menu': {'type': 'final'},
        },
      },
      'stores': {
        'cart': {
          'value': {
            'items': ['cake'],
          },
        },
        'session': {
          'value': {'tier': 'gold'},
          'writable': false,
        },
      },
      'steps': [
        {
          'send': {'type': 'ADD'},
          'expect': {
            'stores': {
              'cart': {
                'items': ['tea'],
              },
            },
          },
        },
        {
          'setStore': {'cart': <String, Object?>{}},
          'expect': {'state': 'menu'},
        },
      ],
    });
    expect(result.failures, isEmpty);
    expect(result.trace.last, startsWith('setStore cart'));
    expect(result.trace.last, contains('→ menu'));
  });

  test('an invalid flow fails with its issues', () {
    final result = _run({
      'definition': {..._flow, 'initial': 'zzz'},
    });
    expect(result.failures.single, startsWith('the flow is invalid:'));
    expect(result.failures.single, contains('unknown_initial'));
  });

  test('stubs that miss a name the flow uses fail clearly', () {
    final result = _run({
      'definition': {
        ..._flow,
        'states': {
          ...(_flow['states']! as JsonMap),
          'c': {'type': 'final', 'entry': 'track'},
        },
      },
      'registry': {'guards': <String, Object?>{}},
    });
    expect(
        result.failures.single,
        allOf(startsWith('the registry does not match'),
            contains('unknown_action')));
  });

  test('expectIssues passes only when every expected issue is found', () {
    final bad = {..._flow, 'initial': 'zzz'};
    expect(
        _run({
          'definition': bad,
          'expectIssues': [
            {'code': 'unknown_initial', 'path': '/initial'}
          ],
        }).failures,
        isEmpty);
    expect(
        _run({
          'definition': bad,
          'expectIssues': [
            {'code': 'unknown_target', 'path': '/initial'}
          ],
        }).failures,
        ['expected issue unknown_target at /initial']);
  });
}
