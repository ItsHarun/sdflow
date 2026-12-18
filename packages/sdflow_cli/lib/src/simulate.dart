import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:sdflow/sdflow.dart';

import 'flow_json.dart';

/// The outcome of one scenario.
final class ScenarioResult {
  ScenarioResult._(this.name);

  /// A scenario that couldn't run at all, for [reason].
  ScenarioResult.failed(this.name, String reason) {
    failures.add(reason);
  }

  /// The scenario's `name`.
  final String name;

  /// One line per step: what it did and where the flow went.
  final trace = <String>[];

  /// Failed expectations and malformed parts of the scenario.
  final failures = <String>[];

  /// Whether every expectation held.
  bool get passed => failures.isEmpty;

  /// The JSON form used by `--json`.
  JsonMap toJson() =>
      {'name': name, 'passed': passed, 'trace': trace, 'failures': failures};
}

const _scenarioKeys = {
  'name', 'spec', 'definition', 'flows', 'stores', 'registry', 'start', //
  'steps', 'expectIssues',
};
const _stepKeys = {'send', 'back', 'advance', 'setStore', 'expect'};

/// Runs [scenario] (SPEC §7 and §13.3) against [definition] and the
/// subflows in [flows]: the scenario's `definition` and `flows` with file
/// paths already read.
ScenarioResult runScenario(JsonMap scenario, Object? definition,
    {required String fallbackName, List<Object?>? flows}) {
  final result = ScenarioResult._(scenario['name'] as String? ?? fallbackName);
  try {
    for (final key in scenario.keys) {
      _require(_scenarioKeys.contains(key), 'unknown key "$key"');
    }
    _require(definition is JsonMap, 'the definition must be a JSON object');
    final json = definition! as JsonMap;
    final rawFlows = flows ?? scenario['flows'] ?? const <Object?>[];
    _require(rawFlows is List<Object?> && rawFlows.every((f) => f is JsonMap),
        '"flows" must be a list of flow definitions');
    final flowsJson = (rawFlows as List).cast<JsonMap>();
    final recorder = _Recorder();
    final stores = _stores(scenario['stores'], [json, ...flowsJson]);
    FlowRegistry registry() => switch (scenario['registry']) {
          null => recorder.permissive([json, ...flowsJson], stores),
          final JsonMap stubs => recorder.fromStubs(stubs, stores),
          _ => throw const _Malformed('"registry" must be an object'),
        };
    FlowDefinition parse(JsonMap flow, String what) {
      try {
        return FlowDefinition.parse(flow);
      } on FlowDefinitionException catch (e) {
        throw _Malformed('$what is invalid:\n    ${e.issues.join('\n    ')}');
      }
    }

    if (scenario['expectIssues'] case final Object expected) {
      _require(expected is List<Object?> && expected.every((e) => e is JsonMap),
          '"expectIssues" must be a list of {code, path}');
      _expectIssues(
          result,
          json,
          () => [
                for (final f in flowsJson) parse(f, 'subflow "${f['id']}"'),
              ],
          registry,
          (expected as List).cast<JsonMap>());
    } else {
      final parsed = parse(json, 'the flow');
      final subflows = [
        for (final f in flowsJson) parse(f, 'subflow "${f['id']}"'),
      ];
      FakeAsync().run((clock) => _runSteps(result, scenario, parsed, subflows,
          registry(), stores, recorder, clock));
    }
  } on _Malformed catch (e) {
    result.failures.add(e.message);
  }
  return result;
}

void _expectIssues(
    ScenarioResult result,
    JsonMap json,
    List<FlowDefinition> Function() flows,
    FlowRegistry Function() registry,
    List<JsonMap> expected) {
  var issues = const <FlowIssue>[];
  try {
    FlowEngine(FlowDefinition.parse(json),
        flows: flows(), registry: registry());
  } on FlowDefinitionException catch (e) {
    issues = e.issues;
  }
  result.trace.addAll(issues.isEmpty
      ? ['no issues']
      : [for (final i in issues) 'issue ${i.code} at ${i.path}']);
  for (final e in expected) {
    if (!issues.any((i) => i.code == e['code'] && i.path == e['path'])) {
      result.failures.add('expected issue ${e['code']} at ${e['path']}');
    }
  }
}

/// The scenario's `stores` ({value, writable?} by name); without them,
/// every store the flows name, writable and empty (conformance/README.md).
Map<String, FlowStore> _stores(Object? given, List<JsonMap> flows) {
  if (given == null) {
    return {
      for (final json in flows)
        for (final name in _storesOf(json)) name: FlowStore(const {}),
    };
  }
  _require(given is JsonMap, '"stores" must be an object');
  return {
    for (final MapEntry(:key, :value) in (given as JsonMap).entries)
      key: switch (value) {
        {'value': final JsonMap v}
            when value.keys.every(const {'value', 'writable'}.contains) &&
                (value['writable'] ?? true) is bool =>
          _storeOf(key, v, writable: value['writable'] as bool? ?? true),
        _ => throw _Malformed(
            '"stores.$key" must be {value: {...}, writable?: bool}'),
      },
  };
}

FlowStore _storeOf(String name, JsonMap value, {required bool writable}) {
  try {
    return FlowStore(value, writable: writable);
  } on ArgumentError {
    throw _Malformed('"stores.$name" must hold JSON');
  }
}

Set<String> _storesOf(JsonMap json) {
  try {
    return FlowDefinition.parse(json).stores;
  } on FlowDefinitionException {
    return const {};
  }
}

void _runSteps(
    ScenarioResult result,
    JsonMap scenario,
    FlowDefinition parsed,
    List<FlowDefinition> flows,
    FlowRegistry registry,
    Map<String, FlowStore> stores,
    _Recorder recorder,
    FakeAsync clock) {
  final trace = _Trace();
  final epoch = DateTime.utc(2026);
  final FlowEngine engine;
  try {
    engine = FlowEngine(parsed,
        registry: registry,
        flows: flows,
        observer: trace,
        now: () => epoch.add(clock.elapsed));
  } on FlowDefinitionException catch (e) {
    throw _Malformed('the registry does not match the flow:\n'
        '    ${e.issues.join('\n    ')}');
  }

  var context = <String, String>{};
  void record(String label) {
    final now = {
      for (final e in engine.snapshot.context.entries)
        e.key: jsonEncode(e.value),
    };
    final changes = [
      for (final e in now.entries)
        if (context[e.key] != e.value) '${e.key} = ${_short(e.value)}',
      for (final k in context.keys)
        if (!now.containsKey(k)) '$k removed',
    ];
    context = now;
    final where = trace.entered.isEmpty
        ? '· ${_where(engine.snapshot)}'
        : '→ ${trace.entered.join(' → ')}';
    result.trace.add([
      label.padRight(18),
      where,
      ...trace.notes,
      if (changes.isNotEmpty) 'context: ${changes.join(', ')}',
    ].join('  '));
    trace.clear();
  }

  final start = scenario['start'] as JsonMap? ?? const {};
  engine.start(input: start['input'] as JsonMap? ?? const {});
  clock.flushMicrotasks();
  record('start');

  final steps = scenario['steps'] as List<Object?>? ?? const [];
  for (var i = 0; i < steps.length; i++) {
    final step = steps[i];
    _require(step is JsonMap, 'step $i must be an object');
    step as JsonMap;
    for (final key in step.keys) {
      _require(_stepKeys.contains(key), 'step $i: unknown key "$key"');
    }
    final label = <String>[];
    if (step['send'] case final Object send) {
      _require(send is JsonMap && send['type'] is String,
          'step $i: "send" must be {type, data?}');
      send as JsonMap;
      final data = send['data'] as JsonMap? ?? const {};
      label.add([send['type'], if (data.isNotEmpty) '{${data.keys.join(', ')}}']
          .join(' '));
      engine.send(FlowEvent(send['type']! as String, data: data));
      clock.flushMicrotasks();
    }
    if (step['back'] == true) {
      label.add('back');
      engine.back();
      clock.flushMicrotasks();
    }
    if (step['advance'] case final Object ms) {
      _require(ms is int && ms >= 0, 'step $i: "advance" must be milliseconds');
      label.add('advance ${formatDelay(ms as int)}');
      clock.elapse(Duration(milliseconds: ms));
    }
    if (step['setStore'] case final Object values) {
      _require(
          values is JsonMap &&
              values.entries.every(
                  (e) => stores.containsKey(e.key) && e.value is JsonMap),
          'step $i: "setStore" must map known stores to objects');
      for (final e in (values as JsonMap).entries) {
        label.add('setStore ${e.key}');
        try {
          stores[e.key]!.set(e.value! as JsonMap);
        } on ArgumentError {
          throw _Malformed('step $i: "setStore.${e.key}" must hold JSON');
        }
      }
      clock.flushMicrotasks();
    }
    final what = label.isEmpty ? 'check' : label.join(' + ');
    record(what);
    final expected = step['expect'] ?? const <String, Object?>{};
    _require(expected is JsonMap, 'step $i: "expect" must be an object');
    _check(result, 'step $i', what, '', expected as JsonMap, engine.snapshot,
        (key) => _actual(key, engine, recorder, stores));
    recorder.clear();
  }
}

/// Checks [expected] against [snapshot]; `child` recurses into the running
/// subflow's snapshot, with keys reported as `child.state` and so on, and
/// `"child": null` means none runs (SPEC §7).
void _check(ScenarioResult result, String step, String label, String prefix,
    JsonMap expected, FlowSnapshot snapshot, Object? Function(String) actual) {
  void mismatch(String key, Object? want, Object? got) =>
      result.failures.add('$step ($label): expected $prefix$key '
          '${jsonEncode(want)}, got ${jsonEncode(got)}');
  for (final e in expected.entries) {
    if (e.key == 'child') {
      final child = snapshot.child;
      final want = e.value;
      if (want == null || child == null) {
        if (want != child) mismatch('child', want, child?.toJson());
      } else if (want is! JsonMap) {
        result.failures
            .add('$step: "${prefix}child" must be an object or null');
      } else {
        _check(
            result,
            step,
            label,
            '${prefix}child.',
            want,
            child,
            (key) =>
                _isSnapshotKey(key) ? _snapshotValue(key, child) : _unknown);
      }
      continue;
    }
    var value = actual(e.key);
    // `stores` checks the stores it names, not every store the app has.
    if ((value, e.value) case (final JsonMap all, final JsonMap want)
        when e.key == 'stores') {
      value = {for (final name in want.keys) name: all[name]};
    }
    if (value == _unknown) {
      result.failures.add('$step: unknown expect key "$prefix${e.key}"');
    } else if (!_jsonEquals(value, e.value)) {
      mismatch(e.key, e.value, value);
    }
  }
}

/// Keys that describe a snapshot rather than the engine, so `child` may use
/// them.
bool _isSnapshotKey(String key) => !const {
      'canGoBack',
      'actionsCalled',
      'servicesCalled',
      'stores',
    }.contains(key);

/// Where the user is: the root's state, or the deepest subflow's.
String _where(FlowSnapshot snapshot) {
  var prefix = '';
  var s = snapshot;
  for (FlowSnapshot? c = s.child; c != null; c = c.child) {
    prefix = '$prefix${c.flowId}:';
    s = c;
  }
  return '$prefix${s.state}';
}

const _unknown = Object();

/// The value an `expect` key checks (conformance/README.md).
Object? _actual(String key, FlowEngine engine, _Recorder recorder,
        Map<String, FlowStore> stores) =>
    switch (key) {
      'canGoBack' => engine.canGoBack,
      'actionsCalled' => recorder.actions,
      'servicesCalled' => recorder.services,
      'stores' => {for (final e in stores.entries) e.key: e.value.value},
      _ => _snapshotValue(key, engine.snapshot),
    };

Object? _snapshotValue(String key, FlowSnapshot s) {
  return switch (key) {
    'state' => s.state,
    'status' => s.status.name,
    'errorCode' => s.error?.code,
    'context' => s.context,
    'output' => s.output,
    'history' => s.history,
    'formErrors' => {
        for (final e in s.formErrors.entries) e.key: e.value.toJson()
      },
    'timers' => [
        for (final t in s.timers) {'state': t.state, 'delay': t.delay}
      ],
    _ => _unknown,
  };
}

bool _jsonEquals(Object? a, Object? b) => switch ((a, b)) {
      (final Map<Object?, Object?> x, final Map<Object?, Object?> y) =>
        x.length == y.length &&
            x.keys.every((k) => y.containsKey(k) && _jsonEquals(x[k], y[k])),
      (final List<Object?> x, final List<Object?> y) => x.length == y.length &&
          [for (var i = 0; i < x.length; i++) i]
              .every((i) => _jsonEquals(x[i], y[i])),
      _ => a == b,
    };

String _short(String json) =>
    json.length <= 40 ? json : '${json.substring(0, 39)}…';

void _require(bool ok, String message) {
  if (!ok) throw _Malformed(message);
}

final class _Malformed implements Exception {
  const _Malformed(this.message);
  final String message;
}

/// Collects what happened during one step, for the trace. A subflow's
/// states are prefixed with its flow id, as in `addr:pick`, and its notes
/// name it, as in `addr done`, so a note never reads like a state.
final class _Trace extends FlowObserver {
  _Trace() : this._('', [], []);

  _Trace._(this.prefix, this.entered, this.notes);

  final String prefix;
  final List<String> entered;

  /// `addr ` for a subflow's notes; empty for the root.
  String get _flow =>
      prefix.isEmpty ? '' : '${prefix.substring(0, prefix.length - 1)} ';
  final List<String> notes;

  void clear() {
    entered.clear();
    notes.clear();
  }

  @override
  FlowObserver child(String invokeId, String flowId) =>
      _Trace._('$prefix$flowId:', entered, notes);

  @override
  void onTransition(String? from, String to, FlowEvent event) =>
      entered.add('$prefix$to');

  @override
  void onUnhandled(String state, FlowEvent event) =>
      notes.add('(${event.type} ignored)');

  @override
  void onFormInvalid(String state, Map<String, FieldError> errors) =>
      notes.add('form rejected: ${[
        for (final e in errors.entries) '${e.key} ${e.value.code}'
      ].join(', ')}');

  @override
  void onError(FlowErrorInfo error) => notes.add('${_flow}error ${error.code}');

  @override
  void onDone(Object? output) => notes.add('${_flow}done');
}

/// Builds a registry from a scenario's stubs and records what was called.
final class _Recorder {
  final actions = <String>[];
  final services = <JsonMap>[];

  void clear() {
    actions.clear();
    services.clear();
  }

  FlowRegistry fromStubs(JsonMap stubs, Map<String, FlowStore> stores) {
    final guards = stubs['guards'] ?? const <String, Object?>{};
    final actionNames = stubs['actions'] ?? const <Object?>[];
    final serviceStubs = stubs['services'] ?? const <String, Object?>{};
    _require(guards is JsonMap && guards.values.every((v) => v is bool),
        '"registry.guards" must map names to true or false');
    _require(
        actionNames is List<Object?> && actionNames.every((n) => n is String),
        '"registry.actions" must be a list of names');
    _require(
        serviceStubs is JsonMap &&
            serviceStubs.values.every((v) => v is JsonMap),
        '"registry.services" must map names to {resolve} or {reject}');
    return FlowRegistry(
      stores: stores,
      guards: {
        for (final e in (guards as JsonMap).entries)
          e.key: (_) => e.value! as bool,
      },
      actions: {
        for (final n in (actionNames as List).cast<String>()) n: _action(n)
      },
      services: {
        for (final e in (serviceStubs as JsonMap).entries)
          e.key: _service(e.key, e.value! as JsonMap),
      },
    );
  }

  /// Registers every name [definitions] reference: guards pass, services
  /// resolve null.
  FlowRegistry permissive(
      List<JsonMap> definitions, Map<String, FlowStore> stores) {
    final guards = <String>{}, actions = <String>{}, services = <String>{};
    for (final d in definitions) {
      final names = referencedNames(d);
      guards.addAll(names.guards);
      actions.addAll(names.actions);
      services.addAll(names.services);
    }
    return FlowRegistry(
      stores: stores,
      guards: {for (final n in guards) n: (_) => true},
      actions: {for (final n in actions) n: _action(n)},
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
}
