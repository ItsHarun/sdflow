/// Reads the shape of a definition that `FlowDefinition.parse` has accepted.
///
/// The engine keeps its parsed model private, so the commands walk the JSON.
/// It is only called on valid definitions, so it casts without checking.
library;

import 'package:sdflow/sdflow.dart';

/// Actions the engine provides (SPEC §3.6); an app never registers them.
const builtinActions = {'assign', 'unset', 'increment'};

/// One state of a definition, at any depth.
final class StateJson {
  StateJson._(this.key, this.json, this.parent, this.pointer);

  /// The state key, unique across the whole definition.
  final String key;

  /// The state's JSON.
  final JsonMap json;

  /// The compound state containing this one, or null at the top level.
  final String? parent;

  /// JSON Pointer to this state.
  final String pointer;

  /// Whether this state has child states (SPEC §3.11).
  bool get isCompound => json['states'] is JsonMap;

  /// Whether this is a final state.
  bool get isFinal => json['type'] == 'final';

  /// The child entered first, for a compound state.
  String? get initial => json['initial'] as String?;

  /// The flow this state runs as a subflow (SPEC §3.7), or null.
  String? get flow => switch (json['invoke']) {
        {'flow': final String id} => id,
        _ => null,
      };
}

/// What makes a transition fire.
enum Trigger {
  /// An event in `on`.
  event,

  /// `always`.
  always,

  /// A delay in `after` (SPEC §3.12).
  after,

  /// A compound state finished, or its service resolved.
  done,

  /// Its service rejected.
  error,
}

/// One transition candidate.
final class TransitionJson {
  TransitionJson._(this.source, this.trigger, this.name, Object? value)
      : target =
            value is String ? value : (value as JsonMap)['target'] as String?,
        guard = value is JsonMap ? value['guard'] : null,
        actions = value is JsonMap ? value['actions'] : null;

  /// The state that declares it.
  final StateJson source;

  /// What fires it.
  final Trigger trigger;

  /// The event type for [Trigger.event], the delay in milliseconds for
  /// [Trigger.after], the service or flow for an invoke's [Trigger.done] or
  /// [Trigger.error]; otherwise null.
  final String? name;

  /// The target state, or null for an internal transition.
  final String? target;

  /// The guard reference or expression, or null.
  final Object? guard;

  /// The action references, or null.
  final Object? actions;
}

/// Every state, parents before their children, in definition order.
List<StateJson> statesOf(JsonMap definition) {
  final states = <StateJson>[];
  void walk(JsonMap children, String? parent, String pointer) {
    for (final e in children.entries) {
      final state =
          StateJson._(e.key, e.value! as JsonMap, parent, '$pointer/${e.key}');
      states.add(state);
      if (state.json['states'] case final JsonMap nested) {
        walk(nested, e.key, '${state.pointer}/states');
      }
    }
  }

  walk(definition['states']! as JsonMap, null, '/states');
  return states;
}

/// The transitions [state] declares, in the order the engine tries them.
List<TransitionJson> transitionsOf(StateJson state) {
  final json = state.json;
  final out = <TransitionJson>[];
  void add(Trigger trigger, String? name, Object? value) {
    if (value == null) return;
    for (final t in value is List<Object?> ? value : [value]) {
      out.add(TransitionJson._(state, trigger, name, t));
    }
  }

  for (final e in (json['on'] as JsonMap? ?? const {}).entries) {
    add(Trigger.event, e.key, e.value);
  }
  add(Trigger.always, null, json['always']);
  for (final e in (json['after'] as JsonMap? ?? const {}).entries) {
    add(Trigger.after, e.key, e.value);
  }
  add(Trigger.done, null, json['onDone']);
  if (json['invoke'] case final JsonMap invoke) {
    final name = _refName(invoke['src']) ?? invoke['flow'] as String?;
    add(Trigger.done, name, invoke['onDone']);
    add(Trigger.error, name, invoke['onError']);
  }
  return out;
}

/// The guard, action and service names a definition references, which an
/// app must register (SPEC §3.5). Built-in actions are left out.
({Set<String> guards, Set<String> actions, Set<String> services})
    referencedNames(JsonMap definition) {
  final guards = <String>{}, actions = <String>{}, services = <String>{};
  void addActions(Object? refs) {
    for (final ref in refs is List<Object?> ? refs : [refs]) {
      if (_refName(ref) case final String name
          when !builtinActions.contains(name)) {
        actions.add(name);
      }
    }
  }

  for (final state in statesOf(definition)) {
    addActions(state.json['entry']);
    addActions(state.json['exit']);
    // A subflow's names are its own file's (SPEC §3.7).
    if (state.json['invoke'] case {'src': final Object src}) {
      services.add(_refName(src)!);
    }
    for (final t in transitionsOf(state)) {
      if (_refName(t.guard) case final String name) guards.add(name);
      addActions(t.actions);
    }
  }
  return (guards: guards, actions: actions, services: services);
}

/// The name in a reference: a string, or an object with a string `type`.
/// Anything else (an expression, null) names nothing.
String? _refName(Object? ref) => switch (ref) {
      final String name => name,
      {'type': final String name} => name,
      _ => null,
    };

/// [ms] as people say it: `2h`, `5min`, `30s` or `1500ms`.
String formatDelay(int ms) => switch (ms) {
      _ when ms > 0 && ms % 3600000 == 0 => '${ms ~/ 3600000}h',
      _ when ms > 0 && ms % 60000 == 0 => '${ms ~/ 60000}min',
      _ when ms > 0 && ms % 1000 == 0 => '${ms ~/ 1000}s',
      _ => '${ms}ms',
    };
