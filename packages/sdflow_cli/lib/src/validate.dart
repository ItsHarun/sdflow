import 'package:sdflow/sdflow.dart';

import 'flow_json.dart';

/// What one app version provides (SPEC §13.2). A null list is not checked.
final class AppManifest {
  AppManifest._(this.guards, this.actions, this.services, this.views);

  /// Reads a manifest. Throws [FormatException] if it is not one.
  factory AppManifest.fromJson(Object? json) {
    if (json is! JsonMap) {
      throw const FormatException('an app manifest must be a JSON object');
    }
    const keys = {'guards', 'actions', 'services', 'views'};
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
    return AppManifest._(
        names('guards'), names('actions'), names('services'), names('views'));
  }

  /// Registered guard names.
  final Set<String>? guards;

  /// Registered action names.
  final Set<String>? actions;

  /// Registered service names.
  final Set<String>? services;

  /// View names the app can draw (`meta.view`).
  final Set<String>? views;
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

/// Checks one flow: SPEC §6, then the names against [app] if given.
List<Problem> validateFlow(Object? json, {AppManifest? app}) {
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
    for (final w in definition.warnings) _problem('warning', w)
  ];
  if (app == null) return problems;

  final used = referencedNames(json);
  try {
    FlowEngine(definition,
        registry: FlowRegistry(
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
    problems.addAll([for (final i in e.issues) _problem('error', i)]);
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

Problem _problem(String severity, FlowIssue i) =>
    Problem(severity, i.code, i.path, i.message);
