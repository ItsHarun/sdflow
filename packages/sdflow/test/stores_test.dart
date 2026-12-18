import 'package:sdflow/sdflow.dart';
import 'package:test/test.dart';

/// Store behaviour the conformance fixtures can't express: several engines,
/// snapshots emitted, restore, dispose and the FlowStore API (SPEC §5.9).
void main() {
  final empty = {
    '==': [
      {'var': 'store.cart.items.0'},
      null,
    ],
  };
  JsonMap add(String item) => {
        'type': 'assign',
        'params': {
          'store': 'cart',
          'path': '/items',
          'value': [item]
        },
      };

  // The basket can't be shown with an empty cart.
  final shop = FlowDefinition.parse({
    'sdflow': 1,
    'id': 'shop',
    'version': '1',
    'initial': 'menu',
    'states': {
      'menu': {
        'on': {
          'NEXT': 'basket',
          'ADD': {
            'actions': [add('tea'), add('cake')],
          },
          'CLEAR': {
            'actions': [
              {
                'type': 'unset',
                'params': {'store': 'cart', 'path': '/items'},
              },
            ],
          },
        },
      },
      'basket': {
        'always': {'target': 'menu', 'guard': empty},
        'on': {'PAY': 'paid'},
      },
      'paid': {'type': 'final'},
    },
  });

  late FlowStore cart;
  setUp(() => cart = FlowStore({
        'items': ['tea'],
      }));

  FlowEngine engine() =>
      FlowEngine(shop, registry: FlowRegistry(stores: {'cart': cart}))..start();

  group('FlowStore', () {
    test('holds a frozen copy and rejects non-JSON', () {
      final initial = <String, Object?>{'n': 1};
      final store = FlowStore(initial);
      initial['n'] = 2;
      expect(store.value, {'n': 1});
      expect(() => store.value['n'] = 3, throwsUnsupportedError);
      expect(() => store.set({'when': DateTime(2026)}), throwsArgumentError);
      expect(() => FlowStore({'f': () {}}), throwsArgumentError);
    });

    test('announces a flow\'s writes once per macrostep', () async {
      final values = <JsonMap>[];
      cart.changes.listen(values.add);
      engine().send(const FlowEvent('ADD')); // two writes, one step
      await pumpEventQueue();
      expect(values, [
        {
          'items': ['cake'],
        },
      ]);
    });
  });

  group('several engines', () {
    test('one engine emptying the cart moves another one on', () {
      final menu = engine();
      final checkout = engine()..send(const FlowEvent('NEXT'));
      expect(checkout.snapshot.state, 'basket');

      menu.send(const FlowEvent('CLEAR'));
      expect(checkout.snapshot.state, 'menu');
      expect(menu.snapshot.state, 'menu');
    });

    test('a change with no transition still emits a snapshot', () async {
      final checkout = engine()..send(const FlowEvent('NEXT'));
      final states = <String?>[];
      checkout.changes.listen((s) => states.add(s.state));
      cart.set({
        'items': ['tea', 'cake'],
      });
      await pumpEventQueue();
      expect(states, ['basket']);
    });

    test('the writer is not re-checked twice for its own write', () async {
      final menu = engine();
      final snapshots = <FlowSnapshot>[];
      menu.changes.listen(snapshots.add);
      menu.send(const FlowEvent('ADD'));
      await pumpEventQueue();
      expect(snapshots, hasLength(1));
    });

    test('a store set from an action is handled after the step', () {
      final flow = FlowEngine(
          FlowDefinition.parse({
            'sdflow': 1,
            'id': 'setter',
            'version': '1',
            'initial': 'basket',
            'states': {
              'basket': {
                'always': {'target': 'menu', 'guard': empty},
                'on': {
                  'CLEAR': {'actions': 'clearCart'},
                },
              },
              'menu': {
                'on': {'DONE': 'end'},
              },
              'end': {'type': 'final'},
            },
          }),
          registry: FlowRegistry(
            stores: {'cart': cart},
            actions: {'clearCart': (_) => cart.set({})},
          ))
        ..start()
        ..send(const FlowEvent('CLEAR'));
      expect(flow.snapshot.state, 'menu');
    });
  });

  group('lifecycle', () {
    test('restore re-checks against the store as it is now', () {
      final saved = (engine()..send(const FlowEvent('NEXT'))).snapshot;
      cart.set({});
      final restored = FlowEngine.restore(shop, saved,
          registry: FlowRegistry(stores: {'cart': cart}));
      expect(restored.snapshot.state, 'menu');
    });

    test('a disposed or idle engine ignores store changes', () {
      final idle =
          FlowEngine(shop, registry: FlowRegistry(stores: {'cart': cart}));
      final disposed = engine()
        ..send(const FlowEvent('NEXT'))
        ..dispose();
      cart.set({});
      expect(idle.snapshot.status, FlowStatus.idle);
      expect(disposed.snapshot.state, 'basket');
    });

    test('a finished flow ignores store changes silently', () {
      final observer = _Unhandled();
      final done = FlowEngine(shop,
          registry: FlowRegistry(stores: {'cart': cart}), observer: observer)
        ..start()
        ..send(const FlowEvent('NEXT'))
        ..send(const FlowEvent('PAY'));
      cart.set({});
      expect(done.snapshot.status, FlowStatus.done);
      expect(observer.events, isEmpty);
    });
  });

  group('review regressions', () {
    FlowDefinition flow(String id, String initial, JsonMap states) =>
        FlowDefinition.parse({
          'sdflow': 1,
          'id': id,
          'version': '1',
          'initial': initial,
          'states': states,
        });
    JsonMap whenN(Object? n) => {
          '==': [
            {'var': 'store.cart.n'},
            n,
          ],
        };
    JsonMap setN(Object? n) => {
          'type': 'assign',
          'params': {'store': 'cart', 'path': '/n', 'value': n},
        };

    test('a set from an action waits until the step has finished', () {
      final cart = FlowStore({'n': 0});
      late FlowEngine b;
      String? bDuringA;
      final registry = FlowRegistry(stores: {
        'cart': cart,
      }, actions: {
        'setCart': (_) => cart.set({'n': 5}),
        'peek': (_) => bDuringA = b.snapshot.state,
      });
      final a = FlowEngine(
          flow('a', 'idle', {
            'idle': {
              'on': {
                'GO': {
                  'actions': [
                    'setCart',
                    {
                      'type': 'assign',
                      'params': {'path': '/seen', 'from': '/store/cart/n'},
                    },
                    'peek',
                  ],
                },
              },
            },
          }),
          registry: registry)
        ..start();
      b = FlowEngine(
          flow('b', 'w', {
            'w': {
              'always': {'target': 'moved', 'guard': whenN(5)},
            },
            'moved': {'type': 'final'},
          }),
          registry: registry)
        ..start();
      a.send(const FlowEvent('GO'));
      expect(a.snapshot.context['seen'], 0);
      expect(bDuringA, 'w');
      expect(cart.value, {'n': 5});
      expect(b.snapshot.state, 'moved');
    });

    test('engines writing a store back and forth fail instead of recursing',
        () {
      final cart = FlowStore({'n': 0});
      final registry = FlowRegistry(stores: {'cart': cart});
      FlowEngine flipper(String id, int from, int to) => FlowEngine(
          flow(id, 's', {
            's': {
              'always': {
                'guard': whenN(from),
                'actions': [setN(to)],
              },
              'on': {'X': 'end'},
            },
            'end': {'type': 'final'},
          }),
          registry: registry);
      final a = flipper('a', 1, 0)..start();
      final b = flipper('b', 0, 1);
      expect(b.start, returnsNormally);
      expect([a.snapshot.error?.code, b.snapshot.error?.code],
          contains('always_loop'));
    });

    test('restore then start listens once', () {
      final idle =
          FlowEngine(shop, registry: FlowRegistry(stores: {'cart': cart}))
              .snapshot;
      final e = FlowEngine.restore(shop, idle,
          registry: FlowRegistry(stores: {'cart': cart}))
        ..start()
        ..send(const FlowEvent('NEXT'));
      var steps = 0;
      e.changes.listen((_) => steps++);
      cart.set({
        'items': ['tea', 'cake'],
      });
      return pumpEventQueue().then((_) => expect(steps, 1));
    });

    test('writing two stores in one step re-checks once', () {
      final x = FlowStore({'v': 0}), y = FlowStore({'v': 0});
      JsonMap write(String store) => {
            'type': 'assign',
            'params': {'store': store, 'path': '/v', 'value': 1},
          };
      final whenX = {
        '==': [
          {'var': 'store.x.v'},
          1,
        ],
      };
      final root = FlowEngine(
          flow('root', 'wait', {
            'wait': {
              'always': {'target': 'rdone', 'guard': whenX},
              'invoke': {'flow': 'mid', 'onDone': 'rdone'},
            },
            'rdone': {'type': 'final'},
          }),
          registry: FlowRegistry(stores: {'x': x, 'y': y}),
          flows: [
            flow('mid', 'mw', {
              'mw': {
                'invoke': {'flow': 'leaf'},
                'on': {
                  'GO': {
                    'actions': [write('x'), write('y')],
                  },
                },
              },
            }),
            flow('leaf', 'c1', {
              'c1': {
                'always': {'target': 'c2', 'guard': whenX},
              },
              'c2': {
                'on': {'X': 'c3'},
              },
              'c3': {'type': 'final'},
            }),
          ])
        ..start()
        ..send(const FlowEvent('GO'));
      expect(root.snapshot.state, 'wait');
      expect(root.snapshot.child?.child?.state, 'c2');
    });
  });

  group('second review regressions', () {
    FlowDefinition flow(String id, String initial, JsonMap states) =>
        FlowDefinition.parse({
          'sdflow': 1,
          'id': id,
          'version': '1',
          'initial': initial,
          'states': states,
        });
    JsonMap when(String path, Object? value) => {
          '==': [
            {'var': path},
            value,
          ],
        };
    JsonMap write(String store, String path, Object? value) => {
          'type': 'assign',
          'params': {'store': store, 'path': path, 'value': value},
        };

    test('many engines reacting once each is not a loop', () {
      final s = FlowStore({'open': false, 'count': 0});
      final registry = FlowRegistry(stores: {'s': s});
      final engines = [
        for (var i = 0; i < 102; i++)
          FlowEngine(
              flow('e$i', 'wait', {
                'wait': {
                  'always': {
                    'target': 'seen',
                    'guard': when('store.s.open', true)
                  },
                },
                'seen': {
                  'entry': [
                    {
                      'type': 'increment',
                      'params': {'store': 's', 'path': '/count'},
                    },
                  ],
                  'on': {'X': 'end'},
                },
                'end': {'type': 'final'},
              }),
              registry: registry)
            ..start(),
      ];
      s.set({'open': true, 'count': 0});
      expect(engines.map((e) => e.snapshot.state).toSet(), {'seen'});
      expect(s.value['count'], 102);
    });

    test('a step announces all its stores before anyone reacts', () async {
      final x = FlowStore({'v': 0}), y = FlowStore({'v': 0});
      final registry = FlowRegistry(stores: {'x': x, 'y': y});
      final a = FlowEngine(
          flow('a', 'idle', {
            'idle': {
              'on': {
                'GO': {
                  'actions': [write('x', '/v', 1), write('y', '/v', 1)],
                },
              },
            },
          }),
          registry: registry)
        ..start();
      FlowEngine(
              flow('b', 'wait', {
                'wait': {
                  'always': {
                    'target': 'done',
                    'guard': when('store.x.v', 1),
                    'actions': [write('y', '/v', 2)],
                  },
                },
                'done': {
                  'on': {'X': 'end'},
                },
                'end': {'type': 'final'},
              }),
              registry: registry)
          .start();
      final ys = <Object?>[];
      y.changes.listen((v) => ys.add(v['v']));
      a.send(const FlowEvent('GO'));
      await pumpEventQueue();
      expect(ys, [1, 2]);
    });

    test('an error while handing out a change does not strand the rest', () {
      final s = FlowStore({'go': false});
      final registry = FlowRegistry(stores: {'s': s});
      FlowDefinition waiter(String id) => flow(id, 'wait', {
            'wait': {
              'always': {'target': 'timed', 'guard': when('store.s.go', true)},
            },
            'timed': {
              'after': {'1000': 'end'},
            },
            'end': {'type': 'final'},
          });
      var broken = false;
      FlowEngine(waiter('b'), registry: registry, now: () {
        if (broken) throw StateError('clock');
        return DateTime.utc(2026);
      }).start();
      final c = FlowEngine(waiter('c'), registry: registry)..start();
      broken = true;
      expect(() => s.set({'go': true}), throwsStateError);
      expect(s.value, {'go': true});
      expect(c.snapshot.state, 'timed');
      c.dispose();
    });
  });

  test('a definition lists the stores it names and writes', () {
    expect(shop.stores, {'cart'});
    expect(shop.writtenStores, {'cart'});
  });

  test('settled is not held up by store changes', () async {
    final e = engine();
    cart.set({});
    await e.settled.timeout(const Duration(seconds: 1));
  });

  test('stores are checked at construction', () {
    expect(
        () => FlowEngine(shop, registry: const FlowRegistry()),
        throwsA(isA<FlowDefinitionException>().having(
            (e) => e.issues.map((i) => i.code),
            'codes',
            everyElement('unknown_store'))));
    expect(
        () => FlowEngine(shop,
            registry: FlowRegistry(
                stores: {'cart': FlowStore(const {}, writable: false)})),
        throwsA(isA<FlowDefinitionException>().having(
            (e) => e.issues.map((i) => i.code),
            'codes',
            contains('read_only_store'))));
  });
}

final class _Unhandled extends FlowObserver {
  final events = <String>[];

  @override
  void onUnhandled(String state, FlowEvent event) => events.add(event.type);
}
