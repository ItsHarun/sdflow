import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:sdflow/sdflow.dart';
import 'package:test/test.dart';

/// Subflow behaviour the conformance fixtures can't express: restore,
/// observers, snapshots emitted, settled and dispose (SPEC §3.7).
void main() {
  JsonMap assign(String path, String from) => {
        'type': 'assign',
        'params': {'path': path, 'from': from},
      };

  final checkout = FlowDefinition.parse({
    'sdflow': 1,
    'id': 'checkout',
    'version': '1',
    'initial': 'cart',
    'states': {
      'cart': {
        'on': {'NEXT': 'address'},
      },
      'address': {
        'invoke': {
          'flow': 'addr',
          'input': {'mode': '/context/mode'},
          'onDone': {
            'target': 'pay',
            'actions': [assign('/address', '/event/output')],
          },
        },
        'on': {'CANCEL': 'cart'},
      },
      'pay': {'type': 'final', 'output': '/context/address'},
    },
    'context': {'mode': 'delivery'},
  });

  final addr = FlowDefinition.parse({
    'sdflow': 1,
    'id': 'addr',
    'version': '1',
    'initial': 'pick',
    'states': {
      'pick': {
        'on': {'NEXT': 'lookup'},
      },
      'lookup': {
        'invoke': {
          'src': 'geocode',
          'onDone': {
            'target': 'done',
            'actions': [assign('/line', '/event/output')],
          },
        },
      },
      'done': {'type': 'final', 'output': '/context'},
    },
  });

  FlowRegistry registry(Future<Object?> Function() geocode) =>
      FlowRegistry(services: {'geocode': (_) => geocode()});

  group('construction', () {
    test('two flows with one id is an ArgumentError', () {
      expect(
          () => FlowEngine(checkout,
              registry: registry(() async => null), flows: [addr, addr]),
          throwsArgumentError);
    });

    test('a subflow issue names its flow', () {
      try {
        FlowEngine(checkout, registry: FlowRegistry(), flows: [addr]);
        fail('expected a FlowDefinitionException');
      } on FlowDefinitionException catch (e) {
        expect(e.issues.single.code, 'unknown_service');
        expect(e.issues.single.path, '/states/lookup/invoke/src');
        expect(e.issues.single.message, contains('(in flow "addr")'));
      }
    });

    test('a state that runs a flow warns about its view', () {
      final flow = FlowDefinition.parse({
        'sdflow': 1,
        'id': 'p',
        'version': '1',
        'initial': 'a',
        'states': {
          'a': {
            'invoke': {'flow': 'addr', 'onDone': 'b'},
            'meta': {'view': 'spinner'},
          },
          'b': {'type': 'final'},
        },
      });
      expect(flow.warnings.map((w) => (w.code, w.path)),
          contains(('unused_view', '/states/a/meta/view')));
    });

    test('the default invoke id is the state key and the flow id', () {
      final observer = _Recorder();
      FlowEngine(checkout,
          registry: registry(() => Completer<Object?>().future),
          flows: [addr],
          observer: observer)
        ..start()
        ..send(const FlowEvent('NEXT'));
      expect(observer.log,
          anyElement(startsWith('subflowStart address.addr addr ')));
    });
  });

  group('running', () {
    test('settled waits for a service inside the subflow', () async {
      final geocode = Completer<Object?>();
      final engine = FlowEngine(checkout,
          registry: registry(() => geocode.future), flows: [addr])
        ..start()
        ..send(const FlowEvent('NEXT'))
        ..send(const FlowEvent('NEXT'));
      var settled = false;
      unawaited(engine.settled.then((_) => settled = true));
      await Future<void>.delayed(Duration.zero);
      expect(settled, isFalse);
      expect(engine.snapshot.child?.state, 'lookup');

      geocode.complete('1 High St');
      await engine.settled;
      expect(engine.snapshot.status, FlowStatus.done);
      expect(engine.snapshot.output, {'mode': 'delivery', 'line': '1 High St'});
    });

    test('each subflow step emits one root snapshot', () async {
      final engine = FlowEngine(checkout,
          registry: registry(() async => '1 High St'), flows: [addr]);
      final seen = <String>[];
      engine.changes.listen((s) =>
          seen.add([s.state, s.child?.state].whereType<String>().join('/')));
      engine
        ..start()
        ..send(const FlowEvent('NEXT'))
        ..send(const FlowEvent('NEXT'));
      await engine.settled;
      await Future<void>.delayed(Duration.zero);
      expect(seen, ['cart', 'address/pick', 'address/lookup', 'pay']);
    });

    test('leaving the invoking state cancels services in the subflow', () {
      late CancellationSignal signal;
      final engine = FlowEngine(checkout,
          registry: FlowRegistry(services: {
            'geocode': (args) {
              signal = args.signal;
              return Completer<Object?>().future;
            },
          }),
          flows: [addr])
        ..start()
        ..send(const FlowEvent('NEXT'))
        ..send(const FlowEvent('NEXT'))
        ..send(const FlowEvent('CANCEL'));
      expect(signal.isCancelled, isTrue);
      expect(engine.snapshot.state, 'cart');
    });

    test('dispose stops the subflow and its timers', () {
      FakeAsync().run((clock) {
        final timed = FlowDefinition.parse({
          'sdflow': 1,
          'id': 'addr',
          'version': '1',
          'initial': 'pick',
          'states': {
            'pick': {
              'after': {'1000': 'done'},
            },
            'done': {'type': 'final'},
          },
        });
        final observer = _Recorder();
        final engine = FlowEngine(checkout,
            registry: FlowRegistry(), flows: [timed], observer: observer)
          ..start()
          ..send(const FlowEvent('NEXT'));
        expect(engine.snapshot.child?.timers, hasLength(1));
        observer.log.clear();
        engine.dispose();
        clock.elapse(const Duration(seconds: 2));
        expect(observer.log, isEmpty);
        expect(engine.snapshot.child, isNull);
      });
    });
  });

  group('observer', () {
    test('subflow events go to the child observer, unhandled once', () {
      final observer = _Recorder();
      final engine = FlowEngine(checkout,
          registry: registry(() async => '1 High St'),
          flows: [addr],
          observer: observer)
        ..start()
        ..send(const FlowEvent('NEXT'));
      observer.log.clear();

      engine.send(const FlowEvent('NOPE'));
      expect(observer.log, ['[addr] unhandled pick NOPE']);
    });

    test('start and end are reported with input and output', () async {
      final observer = _Recorder();
      final engine = FlowEngine(checkout,
          registry: registry(() async => '1 High St'),
          flows: [addr],
          observer: observer)
        ..start()
        ..send(const FlowEvent('NEXT'))
        ..send(const FlowEvent('NEXT'));
      await engine.settled;
      expect(
          observer.log,
          containsAllInOrder([
            'subflowStart address.addr addr {"mode":"delivery"}',
            '[addr] transition null pick',
            '[addr] transition pick lookup',
            '[addr] done',
            'subflowEnd address.addr {"mode":"delivery","line":"1 High St"}',
            'transition address pay',
          ]));
    });

    test('a throwing child() falls back to the parent observer', () {
      final observer = _Recorder(throwOnChild: true);
      FlowEngine(checkout,
          registry: registry(() async => null),
          flows: [addr],
          observer: observer)
        ..start()
        ..send(const FlowEvent('NEXT'));
      expect(observer.log, contains('transition null pick'));
    });
  });

  group('restore', () {
    JsonMap saved(FlowEngine engine) =>
        jsonDecode(jsonEncode(engine.snapshot.toJson())) as JsonMap;

    test('round-trips a running subflow and restarts its service', () async {
      final hanging = FlowEngine(checkout,
          registry: registry(() => Completer<Object?>().future), flows: [addr])
        ..start()
        ..send(const FlowEvent('NEXT'))
        ..send(const FlowEvent('NEXT'));
      final json = saved(hanging);
      hanging.dispose();
      expect((json['child']! as JsonMap)['state'], 'lookup');

      var calls = 0;
      final resumed = FlowEngine.restore(checkout, FlowSnapshot.fromJson(json),
          registry: registry(() async {
        calls++;
        return '1 High St';
      }), flows: [addr]);
      expect(resumed.snapshot.child?.history, ['pick']);
      await resumed.settled;
      expect(calls, 1);
      expect(resumed.snapshot.state, 'pay');
    });

    test('BACK after restore goes back inside the subflow', () {
      final engine = FlowEngine(checkout,
          registry: registry(() => Completer<Object?>().future), flows: [addr])
        ..start()
        ..send(const FlowEvent('NEXT'))
        ..send(const FlowEvent('NEXT'));
      final resumed = FlowEngine.restore(
          checkout, FlowSnapshot.fromJson(saved(engine)),
          registry: registry(() => Completer<Object?>().future), flows: [addr])
        ..back();
      expect(resumed.snapshot.state, 'address');
      expect(resumed.snapshot.child?.state, 'pick');
    });

    test('a subflow snapshot for another version is rejected', () {
      final engine = FlowEngine(checkout,
          registry: registry(() async => null), flows: [addr])
        ..start()
        ..send(const FlowEvent('NEXT'));
      final json = saved(engine);
      (json['child']! as JsonMap)['flowVersion'] = '2';
      expect(
          () => FlowEngine.restore(checkout, FlowSnapshot.fromJson(json),
              registry: registry(() async => null), flows: [addr]),
          throwsA(isA<FlowRestoreException>()));
    });

    test('an invoking state saved without a child starts the subflow', () {
      final engine = FlowEngine(checkout,
          registry: registry(() async => null), flows: [addr])
        ..start()
        ..send(const FlowEvent('NEXT'));
      final json = saved(engine)..remove('child');
      final resumed = FlowEngine.restore(checkout, FlowSnapshot.fromJson(json),
          registry: registry(() async => null), flows: [addr]);
      expect(resumed.snapshot.child?.state, 'pick');
    });

    test('a rejected restore leaves no timer running', () {
      final timed = FlowDefinition.parse({
        'sdflow': 1,
        'id': 'timed',
        'version': '1',
        'initial': 'a',
        'states': {
          'a': {
            'invoke': {'flow': 'addr', 'onDone': 'b'},
            'after': {'30000': 'b'},
          },
          'b': {'type': 'final'},
        },
      });
      fakeAsync((async) {
        final t0 = DateTime.utc(2026);
        DateTime now() => t0.add(async.elapsed);
        final engine = FlowEngine(timed,
            registry: registry(() async => null), flows: [addr], now: now)
          ..start();
        final json = saved(engine);
        engine.dispose();
        (json['child']! as JsonMap)['flowVersion'] = '2';
        final log = <String>[];
        expect(
            () => FlowEngine.restore(timed, FlowSnapshot.fromJson(json),
                registry: registry(() async => null),
                flows: [addr],
                now: now,
                observer: _Recorder(log: log)),
            throwsA(isA<FlowRestoreException>()));
        async.elapse(const Duration(seconds: 31));
        expect(async.pendingTimers, isEmpty);
        expect(log, isEmpty);
      });
    });

    test('a child snapshot that does not fit is rejected', () {
      final engine = FlowEngine(checkout,
          registry: registry(() async => null), flows: [addr])
        ..start()
        ..send(const FlowEvent('NEXT'));
      final json = saved(engine)..['state'] = 'cart';
      expect(
          () => FlowEngine.restore(checkout, FlowSnapshot.fromJson(json),
              registry: registry(() async => null), flows: [addr]),
          throwsA(isA<FlowRestoreException>()));
      expect(() => FlowSnapshot.fromJson(saved(engine)..['child'] = 'x'),
          throwsFormatException);
    });

    test('a subflow that ends while restoring moves its parent on', () {
      JsonMap flow(String id, JsonMap states) => {
            'sdflow': 1,
            'id': id,
            'version': '1',
            'initial': 'a',
            'states': states
          };
      final root = FlowDefinition.parse(flow('root', {
        'a': {
          'invoke': {'flow': 'mid', 'onDone': 'end'},
        },
        'end': {'type': 'final'},
      }));
      final mid = FlowDefinition.parse(flow('mid', {
        'a': {
          'invoke': {'flow': 'gate', 'onDone': 'end'},
        },
        'end': {'type': 'final'},
      }));
      final gate = FlowDefinition.parse(flow('gate', {
        'a': {
          'always': {'target': 'end', 'guard': 'ready'},
        },
        'end': {'type': 'final'},
      }));
      var ready = false;
      final reg = FlowRegistry(guards: {'ready': (_) => ready});
      final engine = FlowEngine(root, registry: reg, flows: [mid, gate])
        ..start();
      final json = saved(engine);
      (json['child']! as JsonMap).remove('child');
      ready = true;
      final resumed = FlowEngine.restore(root, FlowSnapshot.fromJson(json),
          registry: reg, flows: [mid, gate]);
      expect(resumed.snapshot.status, FlowStatus.done);
      expect(resumed.snapshot.child, isNull);
    });
  });
}

final class _Recorder extends FlowObserver {
  _Recorder({this.prefix = '', List<String>? log, this.throwOnChild = false})
      : log = log ?? [];

  final String prefix;
  final List<String> log;
  final bool throwOnChild;

  @override
  FlowObserver child(String invokeId, String flowId) {
    if (throwOnChild) throw StateError('boom');
    return _Recorder(prefix: '[$flowId] ', log: log);
  }

  @override
  void onTransition(String? from, String to, FlowEvent event) =>
      log.add('${prefix}transition $from $to');

  @override
  void onUnhandled(String state, FlowEvent event) =>
      log.add('${prefix}unhandled $state ${event.type}');

  @override
  void onDone(Object? output) => log.add('${prefix}done');

  @override
  void onSubflowStart(String invokeId, String flowId, JsonMap input) =>
      log.add('${prefix}subflowStart $invokeId $flowId ${jsonEncode(input)}');

  @override
  void onSubflowEnd(String invokeId, {Object? output, FlowErrorInfo? error}) =>
      log.add('${prefix}subflowEnd $invokeId ${jsonEncode(output)}');
}
