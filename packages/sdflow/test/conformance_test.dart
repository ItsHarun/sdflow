import 'package:fake_async/fake_async.dart';
import 'package:sdflow/sdflow.dart';
import 'package:test/test.dart';

import 'support/fixtures.dart';

/// Runs every conformance fixture against the engine (conformance/README.md).
void main() {
  for (final file in fixtureFiles()) {
    final fixture = readFixture(file);
    test('${file.uri.pathSegments.last}: ${fixture['name']}',
        () => FakeAsync().run((clock) => _run(fixture, clock)));
  }
}

/// Runs [fixture] on a virtual clock: service stubs complete when microtasks
/// are flushed, and `advance` steps move time forward (conformance/README.md).
void _run(JsonMap fixture, FakeAsync clock) {
  final definitionJson = fixture['definition'] as JsonMap;
  final flowsJson =
      (fixture['flows'] as List<Object?>? ?? const []).cast<JsonMap>();
  final recorder = _Recorder();
  final stores = switch (fixture['stores']) {
    final JsonMap given => {
        for (final e in given.entries)
          e.key: FlowStore((e.value! as JsonMap)['value']! as JsonMap,
              writable: (e.value! as JsonMap)['writable'] as bool? ?? true),
      },
    // Every store a flow names, writable and empty.
    _ => {
        for (final json in [definitionJson, ...flowsJson])
          for (final name in _storesOf(json)) name: FlowStore(const {}),
      },
  };
  final registry = switch (fixture['registry']) {
    final JsonMap stubs => recorder.fromStubs(stubs, stores),
    _ => recorder.permissive([definitionJson, ...flowsJson], stores),
  };
  FlowEngine build({DateTime Function()? now}) =>
      FlowEngine(FlowDefinition.parse(definitionJson),
          registry: registry,
          flows: flowsJson.map(FlowDefinition.parse),
          now: now ?? () => DateTime.utc(2026));

  if (fixture['expectIssues'] case final List<Object?> expected) {
    final issues = _issuesOf(build);
    for (final e in expected.cast<JsonMap>()) {
      expect(
        issues,
        anyElement(predicate<FlowIssue>(
            (i) => i.code == e['code'] && i.path == e['path'])),
        reason: 'expected ${e['code']} at ${e['path']}, got $issues',
      );
    }
    return;
  }

  final epoch = DateTime.utc(2026);
  final engine = build(now: () => epoch.add(clock.elapsed));
  final start = fixture['start'] as JsonMap? ?? const {};
  engine.start(input: start['input'] as JsonMap? ?? const {});
  clock.flushMicrotasks();

  final steps = (fixture['steps'] as List<Object?>).cast<JsonMap>();
  for (var i = 0; i < steps.length; i++) {
    final step = steps[i];
    if (step['send'] case final JsonMap send) {
      engine.send(FlowEvent(send['type'] as String,
          data: send['data'] as JsonMap? ?? const {}));
      clock.flushMicrotasks();
    }
    if (step['back'] == true) {
      engine.back();
      clock.flushMicrotasks();
    }
    if (step['advance'] case final int ms) {
      clock.elapse(Duration(milliseconds: ms));
    }
    if (step['setStore'] case final JsonMap values) {
      for (final e in values.entries) {
        stores[e.key]!.set(e.value! as JsonMap);
      }
      clock.flushMicrotasks();
    }
    _check(engine, recorder, step['expect'] as JsonMap? ?? const {}, 'step $i',
        stores);
    recorder.clear();
  }
}

/// The stores [json] names; none if it does not parse.
Set<String> _storesOf(JsonMap json) {
  try {
    return FlowDefinition.parse(json).stores;
  } on FlowDefinitionException {
    return const {};
  }
}

List<FlowIssue> _issuesOf(void Function() build) {
  try {
    build();
  } on FlowDefinitionException catch (e) {
    return e.issues;
  }
  fail('expected a FlowDefinitionException');
}

void _check(FlowEngine engine, _Recorder recorder, JsonMap expected,
    String reason, Map<String, FlowStore> stores) {
  final actual = <String, Object? Function()>{
    'canGoBack': () => engine.canGoBack,
    'actionsCalled': () => recorder.actions,
    'servicesCalled': () => recorder.services,
    'stores': () => {
          for (final name in (expected['stores']! as JsonMap).keys)
            name: stores[name]?.value,
        },
  };
  for (final e in expected.entries) {
    if (actual[e.key] case final read?) {
      expect(read(), equals(e.value), reason: '$reason: ${e.key}');
    }
  }
  _checkSnapshot(engine.snapshot, expected, reason);
}

/// Checks the snapshot keys of [expected]; `child` recurses into the
/// running subflow, and `"child": null` asserts there is none.
void _checkSnapshot(FlowSnapshot snapshot, JsonMap expected, String reason) {
  final actual = <String, Object? Function()>{
    'state': () => snapshot.state,
    'status': () => snapshot.status.name,
    'errorCode': () => snapshot.error?.code,
    'context': () => snapshot.context,
    'output': () => snapshot.output,
    'history': () => snapshot.history,
    'formErrors': () => {
          for (final e in snapshot.formErrors.entries) e.key: e.value.toJson(),
        },
    'timers': () => [
          for (final t in snapshot.timers) {'state': t.state, 'delay': t.delay},
        ],
  };
  for (final e in expected.entries) {
    if (e.key == 'child') {
      final child = snapshot.child;
      if (e.value == null) {
        expect(child, isNull, reason: '$reason: child');
      } else {
        expect(child, isNotNull, reason: '$reason: child');
        _checkSnapshot(child!, e.value! as JsonMap, '$reason: child');
      }
    } else if (actual[e.key] case final read?) {
      expect(read(), equals(e.value), reason: '$reason: ${e.key}');
    }
  }
}

/// Builds registries from fixture stubs and records what was called.
final class _Recorder {
  final actions = <String>[];
  final services = <JsonMap>[];

  void clear() {
    actions.clear();
    services.clear();
  }

  FlowRegistry fromStubs(JsonMap stubs, Map<String, FlowStore> stores) =>
      FlowRegistry(
        stores: stores,
        guards: {
          for (final e in (stubs['guards'] as JsonMap? ?? const {}).entries)
            e.key: (_) => e.value! as bool,
        },
        actions: {
          for (final name in (stubs['actions'] as List<Object?>? ?? const [])
              .cast<String>())
            name: _action(name),
        },
        services: {
          for (final e in (stubs['services'] as JsonMap? ?? const {}).entries)
            e.key: _service(e.key, e.value! as JsonMap),
        },
      );

  /// Registers every name the definition references: guards pass, services
  /// resolve null.
  FlowRegistry permissive(
      List<JsonMap> definitions, Map<String, FlowStore> stores) {
    final guards = <String>{}, actions = <String>{}, services = <String>{};
    void walk(Object? node) {
      if (node is List<Object?>) {
        node.forEach(walk);
      } else if (node is JsonMap) {
        for (final e in node.entries) {
          switch (e.key) {
            case 'meta' || 'params' || 'context':
              continue;
            case 'guard':
              guards.addAll(_names(e.value));
            case 'actions' || 'entry' || 'exit':
              actions.addAll(_names(e.value));
            case 'src':
              services.addAll(_names(e.value));
            default:
              walk(e.value);
          }
        }
      }
    }

    for (final definition in definitions) {
      walk(definition['states']);
    }
    return FlowRegistry(
      stores: stores,
      guards: {for (final n in guards) n: (_) => true},
      actions: {
        for (final n in actions)
          if (!const {'assign', 'unset', 'increment'}.contains(n))
            n: _action(n),
      },
      services: {for (final n in services) n: _service(n, const {})},
    );
  }

  FlowAction _action(String name) => (_) => actions.add(name);

  FlowService _service(String name, JsonMap stub) => (args) async {
        services.add({'src': name, 'input': args.input});
        if (stub['reject'] case final JsonMap r) {
          throw FlowServiceException(
              r['code']! as String, r['message'] as String? ?? 'rejected');
        }
        return stub['resolve'];
      };

  static Iterable<String> _names(Object? node) => switch (node) {
        final String s => [s],
        // Expressions (objects without a type) reference no names.
        final JsonMap m when m['type'] is String => [m['type']! as String],
        final List<Object?> l => l.expand(_names),
        _ => const [],
      };
}
