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
  'name', 'spec', 'definition', 'registry', 'start', 'steps', 'expectIssues', //
};
const _stepKeys = {'send', 'back', 'advance', 'expect'};

/// Runs [scenario] (SPEC §7 and §13.3) against [definition], the scenario's
/// `definition` with a file path already read.
ScenarioResult runScenario(JsonMap scenario, Object? definition,
    {required String fallbackName}) {
  final result = ScenarioResult._(scenario['name'] as String? ?? fallbackName);
  try {
    for (final key in scenario.keys) {
      _require(_scenarioKeys.contains(key), 'unknown key "$key"');
    }
    _require(definition is JsonMap, 'the definition must be a JSON object');
    final json = definition! as JsonMap;
    final recorder = _Recorder();
    FlowRegistry registry(JsonMap valid) => switch (scenario['registry']) {
          null => recorder.permissive(valid),
          final JsonMap stubs => recorder.fromStubs(stubs),
          _ => throw const _Malformed('"registry" must be an object'),
        };

    if (scenario['expectIssues'] case final Object expected) {
      _require(expected is List<Object?> && expected.every((e) => e is JsonMap),
          '"expectIssues" must be a list of {code, path}');
      _expectIssues(result, json, registry, (expected as List).cast<JsonMap>());
    } else {
      final FlowDefinition parsed;
      try {
        parsed = FlowDefinition.parse(json);
      } on FlowDefinitionException catch (e) {
        throw _Malformed(
            'the flow is invalid:\n    ${e.issues.join('\n    ')}');
      }
      FakeAsync().run((clock) =>
          _runSteps(result, scenario, parsed, registry(json), recorder, clock));
    }
  } on _Malformed catch (e) {
    result.failures.add(e.message);
  }
  return result;
}

void _expectIssues(ScenarioResult result, JsonMap json,
    FlowRegistry Function(JsonMap) registry, List<JsonMap> expected) {
  var issues = const <FlowIssue>[];
  try {
    FlowEngine(FlowDefinition.parse(json), registry: registry(json));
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

void _runSteps(ScenarioResult result, JsonMap scenario, FlowDefinition parsed,
    FlowRegistry registry, _Recorder recorder, FakeAsync clock) {
  final trace = _Trace();
  final epoch = DateTime.utc(2026);
  final FlowEngine engine;
  try {
    engine = FlowEngine(parsed,
        registry: registry,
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
        ? '· ${engine.snapshot.state}'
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
    record(label.isEmpty ? 'check' : label.join(' + '));
    final expected = step['expect'] ?? const <String, Object?>{};
    _require(expected is JsonMap, 'step $i: "expect" must be an object');
    for (final e in (expected as JsonMap).entries) {
      final actual = _actual(e.key, engine, recorder);
      if (actual == _unknown) {
        result.failures.add('step $i: unknown expect key "${e.key}"');
      } else if (!_jsonEquals(actual, e.value)) {
        result.failures.add('step $i (${label.join(' + ')}): expected ${e.key} '
            '${jsonEncode(e.value)}, got ${jsonEncode(actual)}');
      }
    }
    recorder.clear();
  }
}

const _unknown = Object();

/// The value an `expect` key checks (conformance/README.md).
Object? _actual(String key, FlowEngine engine, _Recorder recorder) {
  final s = engine.snapshot;
  return switch (key) {
    'state' => s.state,
    'status' => s.status.name,
    'errorCode' => s.error?.code,
    'context' => s.context,
    'output' => s.output,
    'history' => s.history,
    'canGoBack' => engine.canGoBack,
    'formErrors' => {
        for (final e in s.formErrors.entries) e.key: e.value.toJson()
      },
    'timers' => [
        for (final t in s.timers) {'state': t.state, 'delay': t.delay}
      ],
    'actionsCalled' => recorder.actions,
    'servicesCalled' => recorder.services,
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

/// Collects what happened during one step, for the trace.
final class _Trace extends FlowObserver {
  final entered = <String>[];
  final notes = <String>[];

  void clear() {
    entered.clear();
    notes.clear();
  }

  @override
  void onTransition(String? from, String to, FlowEvent event) =>
      entered.add(to);

  @override
  void onUnhandled(String state, FlowEvent event) =>
      notes.add('(${event.type} ignored)');

  @override
  void onFormInvalid(String state, Map<String, FieldError> errors) =>
      notes.add('form rejected: ${[
        for (final e in errors.entries) '${e.key} ${e.value.code}'
      ].join(', ')}');

  @override
  void onError(FlowErrorInfo error) => notes.add('error ${error.code}');

  @override
  void onDone(Object? output) => notes.add('done');
}

/// Builds a registry from a scenario's stubs and records what was called.
final class _Recorder {
  final actions = <String>[];
  final services = <JsonMap>[];

  void clear() {
    actions.clear();
    services.clear();
  }

  FlowRegistry fromStubs(JsonMap stubs) {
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

  /// Registers every name [definition] references: guards pass, services
  /// resolve null.
  FlowRegistry permissive(JsonMap definition) {
    final names = referencedNames(definition);
    return FlowRegistry(
      guards: {for (final n in names.guards) n: (_) => true},
      actions: {for (final n in names.actions) n: _action(n)},
      services: {for (final n in names.services) n: _service(n, const {})},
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
