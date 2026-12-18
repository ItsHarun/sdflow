import 'package:sdflow/sdflow.dart';

import 'flow_json.dart';

/// What one app version provides (SPEC §13.2). A null list is not checked.
final class AppManifest {
  AppManifest._(
      this.guards, this.actions, this.services, this.views, this.stores);

  /// Reads a manifest. Throws [FormatException] if it is not one.
  factory AppManifest.fromJson(Object? json) {
    if (json is! JsonMap) {
      throw const FormatException('an app manifest must be a JSON object');
    }
    const keys = {'guards', 'actions', 'services', 'views', 'stores'};
    for (final key in json.keys) {
      if (!keys.contains(key)) {
        throw FormatException('unknown key "$key" in the app manifest; '
            'expected ${keys.join(', ')}');
      }
    }
    Set<String>? names(String key) => switch (json[key]) {
          null => null,
          final List<Object?> l when l.every((n) => n is String) =>
            l.cast<String>().toSet(),
          _ => throw FormatException(
              '"$key" in the app manifest must be a list of names'),
        };
    final stores = switch (json['stores']) {
      null => null,
      final JsonMap m when m.values.every((v) => v == 'read' || v == 'write') =>
        {for (final e in m.entries) e.key: e.value == 'write'},
      _ => throw const FormatException(
          '"stores" in the app manifest must map names to "read" or "write"'),
    };
    return AppManifest._(names('guards'), names('actions'), names('services'),
        names('views'), stores);
  }

  /// Registered guard names.
  final Set<String>? guards;

  /// Registered action names.
  final Set<String>? actions;

  /// Registered service names.
  final Set<String>? services;

  /// View names the app can draw (`meta.view`).
  final Set<String>? views;

  /// The app's stores (SPEC §5.9): name to whether flows may write it.
  final Map<String, bool>? stores;
}

/// One finding about a flow file.
final class Problem {
  /// Creates a finding.
  const Problem(this.severity, this.code, this.path, this.message);

  /// `error` or `warning`.
  final String severity;

  /// Stable code, such as `unknown_target`.
  final String code;

  /// JSON Pointer into the file.
  final String path;

  /// Human-readable explanation.
  final String message;

  /// Whether this is an error.
  bool get isError => severity == 'error';

  /// The JSON form used by `--json`.
  JsonMap toJson() =>
      {'severity': severity, 'code': code, 'path': path, 'message': message};
}

/// Which flows each flow runs, by flow id, for the flows given in one run
/// (SPEC §13.2). Files that don't parse are left out; they report their own
/// problems.
Map<String, Set<String>> subflowsOf(Iterable<Object?> flows) {
  final graph = <String, Set<String>>{};
  for (final json in flows) {
    if (json is! JsonMap) continue;
    try {
      final d = FlowDefinition.parse(json);
      (graph[d.id] ??= {}).addAll(d.stateKeys.map(d.flowOf).whereType());
    } on FlowDefinitionException {
      continue;
    }
  }
  return graph;
}

/// Checks one flow: SPEC §6, then the names against [app] if given. With
/// [flows] (from [subflowsOf]), also checks that every subflow it runs is
/// among them and that none runs it again.
List<Problem> validateFlow(Object? json,
    {AppManifest? app, Map<String, Set<String>>? flows}) {
  if (json is! JsonMap) {
    return const [
      Problem('error', 'not_an_object', '', 'a flow must be a JSON object')
    ];
  }
  final FlowDefinition definition;
  try {
    definition = FlowDefinition.parse(json);
  } on FlowDefinitionException catch (e) {
    return [for (final i in e.issues) _problem('error', i)];
  }
  final problems = [
    for (final w in definition.warnings) _problem('warning', w),
    if (flows != null) ..._subflowProblems(definition.id, json, flows),
  ];
  if (app == null) return problems;

  final used = referencedNames(json);
  // Each subflow's names are checked in its own file, so stand-ins do here.
  final standIns = {
    for (final s in statesOf(json))
      if (s.flow case final id?)
        id: FlowDefinition.parse({
          'sdflow': 1,
          'id': id,
          'version': '0',
          'initial': 'end',
          'states': {
            'end': {'type': 'final'},
          },
        }),
  };
  try {
    FlowEngine(definition,
        flows: standIns.values,
        registry: FlowRegistry(
          stores: {
            for (final MapEntry(:key, :value)
                in (app.stores ?? {for (final n in definition.stores) n: true})
                    .entries)
              key: FlowStore(const {}, writable: value),
          },
          guards: {for (final n in app.guards ?? used.guards) n: (_) => true},
          actions: {
            for (final n in app.actions ?? used.actions)
              if (!builtinActions.contains(n)) n: (_) {},
          },
          services: {
            for (final n in app.services ?? used.services) n: (_) async => null
          },
        ));
  } on FlowDefinitionException catch (e) {
    // Subflow wiring is _subflowProblems' job; the stand-ins can't judge it.
    problems.addAll([
      for (final i in e.issues)
        if (i.code != 'flow_cycle' && i.code != 'unknown_flow')
          _problem('error', i),
    ]);
  }
  if (app.views case final Set<String> views) {
    for (final state in statesOf(json)) {
      if (state.json['meta'] case {'view': final String view}
          when !views.contains(view)) {
        problems.add(Problem('error', 'unknown_view',
            '${state.pointer}/meta/view', 'the app has no view "$view"'));
      }
    }
  }
  return problems;
}

List<Problem> _subflowProblems(
    String self, JsonMap json, Map<String, Set<String>> flows) {
  bool reaches(String from) {
    final seen = <String>{}, pending = [from];
    while (pending.isNotEmpty) {
      final id = pending.removeLast();
      if (id == self) return true;
      if (seen.add(id)) pending.addAll(flows[id] ?? const {});
    }
    return false;
  }

  return [
    for (final s in statesOf(json))
      if (s.flow case final id?)
        if (reaches(id))
          Problem('error', 'flow_cycle', '${s.pointer}/invoke/flow',
              '"$id" runs "$self" again')
        else if (!flows.containsKey(id))
          Problem('error', 'unknown_flow', '${s.pointer}/invoke/flow',
              '"$id" is not one of the flows given'),
  ];
}

Problem _problem(String severity, FlowIssue i) =>
    Problem(severity, i.code, i.path, i.message);
