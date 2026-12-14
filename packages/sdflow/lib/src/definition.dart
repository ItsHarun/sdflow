part of 'flow.dart';

final _flowIdPattern = RegExp(r'^[a-zA-Z][a-zA-Z0-9_.-]*$');
final _stateKeyPattern = RegExp(r'^[a-zA-Z][a-zA-Z0-9_]*$');
final _eventPattern = RegExp(r'^[A-Z][A-Z0-9_.]*$');
final _refPattern = RegExp(r'^[a-zA-Z][a-zA-Z0-9_.]*$');
const _builtinActions = {'assign', 'unset', 'increment'};
const _reservedEventPrefix = 'sdflow.';

/// One problem found in a flow definition.
final class FlowIssue {
  /// Creates an issue.
  const FlowIssue(this.code, this.path, this.message);

  /// Stable, machine-readable code such as `unknown_target` (SPEC §6).
  final String code;

  /// JSON Pointer into the definition where the problem is.
  final String path;

  /// Human-readable explanation.
  final String message;

  @override
  String toString() => '$code at "$path": $message';
}

/// Thrown when a definition is invalid, either by [FlowDefinition.parse] or by
/// the [FlowEngine] constructor (for names missing from the registry).
final class FlowDefinitionException implements Exception {
  /// Creates an exception listing [issues].
  const FlowDefinitionException(this.issues);

  /// Every problem found, not just the first.
  final List<FlowIssue> issues;

  @override
  String toString() =>
      'FlowDefinitionException:\n  ${issues.map((i) => '$i').join('\n  ')}';
}

/// A parsed and structurally valid flow definition (SPEC §3).
final class FlowDefinition {
  FlowDefinition._({
    required this.id,
    required this.version,
    required this.initial,
    required this.warnings,
    required JsonMap context,
    required Map<String, _State> states,
  })  : _context = context,
        _states = states;

  /// Parses and validates [json]. Registry names are checked later, by the
  /// [FlowEngine] constructor.
  ///
  /// Throws [FlowDefinitionException] listing every problem found.
  factory FlowDefinition.parse(JsonMap json) => _Parser(json).parse();

  /// The flow id.
  final String id;

  /// The definition version, compared on [FlowEngine.restore].
  final String version;

  /// Key of the first state.
  final String initial;

  /// Non-fatal findings, such as `unreachable_state` and `no_final_state`.
  final List<FlowIssue> warnings;

  final JsonMap _context;
  final Map<String, _State> _states;

  /// Keys of every state, in definition order.
  Iterable<String> get stateKeys => _states.keys;

  /// The `meta` of [state] (read-only), for renderers.
  ///
  /// Throws [ArgumentError] if [state] is not a state of this definition.
  JsonMap metaOf(String state) =>
      _states[state]?.meta ??
      (throw ArgumentError.value(state, 'state', 'is not a state of "$id"'));

  /// The `form` of [state] (SPEC §3.10), or null if it has none.
  ///
  /// Throws [ArgumentError] if [state] is not a state of this definition.
  FlowForm? formOf(String state) {
    final node = _states[state];
    if (node == null) {
      throw ArgumentError.value(state, 'state', 'is not a state of "$id"');
    }
    return node.form;
  }
}

enum _RefKind { guard, action, service }

final class _Ref {
  _Ref(this.name, this.params, this.path, {this.builtin});

  final String name;
  final JsonMap params;
  final String path;
  final _Builtin? builtin;
}

final class _Builtin {
  _Builtin(this.op, this.path, {this.from, this.value, this.by = 1});

  final String op;
  final JsonPointer path;
  final JsonPointer? from;
  final Object? value;
  final num by;
}

final class _Transition {
  _Transition({
    this.target,
    this.guard,
    this.condition,
    this.actions = const [],
    this.reenter = false,
  });

  final String? target;
  final _Ref? guard;
  final _Condition? condition;
  final List<_Ref> actions;
  final bool reenter;
}

final class _Input {
  _Input.pointer(JsonPointer this.pointer) : literal = null;
  _Input.literal(this.literal) : pointer = null;

  final JsonPointer? pointer;
  final Object? literal;

  Object? resolve(JsonMap scope) => pointer?.read(scope) ?? literal;
}

final class _Invoke {
  _Invoke({
    required this.id,
    required this.src,
    required this.input,
    required this.onDone,
    required this.onError,
  });

  final String id;
  final _Ref src;
  final Map<String, _Input> input;
  final List<_Transition> onDone;
  final List<_Transition> onError;
}

final class _State {
  _State({
    required this.key,
    required this.isFinal,
    required this.on,
    required this.always,
    required this.entry,
    required this.exit,
    required this.invoke,
    required this.form,
    required this.meta,
    required this.output,
    required this.recordHistory,
    required this.allowBack,
  });

  final String key;
  final bool isFinal;
  final Map<String, List<_Transition>> on;
  final List<_Transition> always;
  final List<_Ref> entry;
  final List<_Ref> exit;
  final _Invoke? invoke;
  final FlowForm? form;
  final JsonMap meta;
  final JsonPointer? output;
  final bool recordHistory;
  final bool allowBack;

  Iterable<_Transition> get _transitions => [
        ...on.values.expand((t) => t),
        ...always,
        ...?invoke?.onDone,
        ...?invoke?.onError,
      ];

  Iterable<String> get targets =>
      _transitions.map((t) => t.target).whereType<String>();

  Iterable<(_Ref, _RefKind)> get refs sync* {
    for (final t in _transitions) {
      if (t.guard case final guard?) yield (guard, _RefKind.guard);
      for (final a in t.actions) {
        yield (a, _RefKind.action);
      }
    }
    for (final a in [...entry, ...exit]) {
      yield (a, _RefKind.action);
    }
    if (invoke case final invoke?) yield (invoke.src, _RefKind.service);
  }
}

final class _Parser {
  _Parser(this.json);

  final JsonMap json;
  final _issues = <FlowIssue>[];
  Set<String> _stateKeys = const {};

  void _add(String code, String path, String message) =>
      _issues.add(FlowIssue(code, path, message));

  FlowDefinition parse() {
    _keys(json, '', const {
      r'$schema',
      'sdflow',
      'id',
      'version',
      'initial',
      'context',
      'states',
    });
    if (!json.containsKey('sdflow')) {
      _add('missing_field', '/sdflow', 'required');
    } else if (json['sdflow'] != 1) {
      _add('unsupported_version', '/sdflow',
          'this engine reads sdflow 1, got ${json['sdflow']}');
      // A different major version may change every other rule: stop here.
      throw FlowDefinitionException(List.unmodifiable(_issues));
    }
    final id = _string(json, 'id', '', pattern: _flowIdPattern);
    final version = _string(json, 'version', '');
    final initial = _string(json, 'initial', '');

    final context = json['context'] ?? const <String, Object?>{};
    if (context is! JsonMap || !isJson(context)) {
      _add('invalid_value', '/context', 'must be a JSON object');
    }

    final states = <String, _State>{};
    final rawStates = json['states'];
    if (rawStates == null) {
      _add('missing_field', '/states', 'required');
    } else if (rawStates is! JsonMap || rawStates.isEmpty) {
      _add('invalid_value', '/states', 'must be a non-empty object');
    } else {
      _stateKeys = rawStates.keys.toSet();
      for (final e in rawStates.entries) {
        final state = _state(e.key, e.value, '/states/${_esc(e.key)}');
        if (state != null) states[e.key] = state;
      }
      if (initial != null && !_stateKeys.contains(initial)) {
        _add('unknown_initial', '/initial', '"$initial" is not a state');
      }
    }

    if (_issues.isNotEmpty) {
      throw FlowDefinitionException(List.unmodifiable(_issues));
    }
    return FlowDefinition._(
      id: id!,
      version: version!,
      initial: initial!,
      context: copyJson(context, frozen: true) as JsonMap,
      states: Map.unmodifiable(states),
      warnings: _warnings(states, initial),
    );
  }

  _State? _state(String key, Object? raw, String path) {
    if (!_stateKeyPattern.hasMatch(key)) {
      _add('invalid_name', path,
          'state keys must match ${_stateKeyPattern.pattern}');
    }
    if (raw is! JsonMap) {
      _add('invalid_value', path, 'a state must be an object');
      return null;
    }
    _keys(raw, path, const {
      'type',
      'on',
      'always',
      'entry',
      'exit',
      'invoke',
      'form',
      'meta',
      'output',
    });

    final type = raw['type'] ?? 'atomic';
    if (type != 'atomic' && type != 'final') {
      _add('invalid_value', '$path/type', 'must be "atomic" or "final"');
    }
    final isFinal = type == 'final';
    if (isFinal &&
        (raw.containsKey('on') ||
            raw.containsKey('always') ||
            raw.containsKey('invoke'))) {
      _add('final_has_transitions', path,
          'final states cannot have on, always or invoke');
    }
    if (isFinal && raw.containsKey('form')) {
      _add('invalid_value', '$path/form', 'final states cannot have a form');
    }

    var meta = const <String, Object?>{};
    final rawMeta = raw['meta'];
    if (rawMeta != null) {
      if (rawMeta is! JsonMap || !isJson(rawMeta)) {
        _add('invalid_value', '$path/meta', 'must be a JSON object');
      } else {
        meta = copyJson(rawMeta, frozen: true) as JsonMap;
        if (meta['view'] case final v? when v is! String) {
          _add('invalid_value', '$path/meta/view', 'must be a string');
        }
        for (final flag in const ['history', 'back']) {
          if (meta[flag] case final v? when v is! bool) {
            _add('invalid_value', '$path/meta/$flag', 'must be a boolean');
          }
        }
      }
    }

    JsonPointer? output;
    if (raw.containsKey('output')) {
      if (!isFinal) {
        _add('output_on_non_final', '$path/output',
            'only final states have an output');
      } else {
        output = _scopePointer(raw['output'], '$path/output');
      }
    }

    final on = <String, List<_Transition>>{};
    final rawOn = raw['on'];
    if (rawOn != null) {
      if (rawOn is! JsonMap) {
        _add('invalid_value', '$path/on', 'must be an object');
      } else {
        for (final e in rawOn.entries) {
          final p = '$path/on/${_esc(e.key)}';
          if (e.key.startsWith(_reservedEventPrefix)) {
            _add('reserved_event', p,
                'event names starting with "$_reservedEventPrefix" are reserved');
          } else if (!_eventPattern.hasMatch(e.key)) {
            _add('invalid_name', p,
                'event names must match ${_eventPattern.pattern}');
          }
          on[e.key] = _transitions(e.value, p);
        }
      }
    }

    return _State(
      key: key,
      isFinal: isFinal,
      on: Map.unmodifiable(on),
      always: _transitions(raw['always'], '$path/always'),
      entry: _refs(raw['entry'], '$path/entry'),
      exit: _refs(raw['exit'], '$path/exit'),
      invoke: raw.containsKey('invoke')
          ? _invoke(raw['invoke'], '$path/invoke', key)
          : null,
      form: raw.containsKey('form') && !isFinal
          ? _FormParser(_add).parse(raw['form'], '$path/form')
          : null,
      meta: meta,
      output: output,
      recordHistory: meta['history'] != false,
      allowBack: meta['back'] != false,
    );
  }

  List<_Transition> _transitions(Object? raw, String path) {
    if (raw == null) return const [];
    final items = raw is List<Object?> ? raw : [raw];
    final out = <_Transition>[];
    for (var i = 0; i < items.length; i++) {
      final t = _transition(items[i], raw is List ? '$path/$i' : path);
      if (t != null) out.add(t);
    }
    return List.unmodifiable(out);
  }

  _Transition? _transition(Object? raw, String path) {
    if (raw is String) {
      _target(raw, path);
      return _Transition(target: raw);
    }
    if (raw is! JsonMap) {
      _add('invalid_value', path, 'a transition is a state key or an object');
      return null;
    }
    _keys(raw, path, const {'target', 'guard', 'actions', 'reenter'});
    final target = raw['target'];
    if (target != null) {
      if (target is String) {
        _target(target, '$path/target');
      } else {
        _add('invalid_value', '$path/target', 'must be a state key');
      }
    }
    final reenter = raw['reenter'] ?? false;
    if (reenter is! bool) {
      _add('invalid_value', '$path/reenter', 'must be a boolean');
    }
    final rawGuard = raw['guard'];
    // A name or {type, params} is a registered guard; anything else is an
    // expression (SPEC §3.9).
    final isRef = rawGuard is String ||
        (rawGuard is JsonMap &&
            (rawGuard.containsKey('type') || rawGuard.containsKey('params')));
    return _Transition(
      target: target is String ? target : null,
      guard: rawGuard != null && isRef
          ? _ref(rawGuard, '$path/guard', _RefKind.guard)
          : null,
      condition: rawGuard != null && !isRef
          ? _ExpressionCompiler(_add).compile(rawGuard, '$path/guard')
          : null,
      actions: _refs(raw['actions'], '$path/actions'),
      reenter: reenter == true,
    );
  }

  void _target(String name, String path) {
    if (!_stateKeys.contains(name)) {
      _add('unknown_target', path, '"$name" is not a state');
    }
  }

  List<_Ref> _refs(Object? raw, String path) {
    if (raw == null) return const [];
    final items = raw is List<Object?> ? raw : [raw];
    final out = <_Ref>[];
    for (var i = 0; i < items.length; i++) {
      final ref =
          _ref(items[i], raw is List ? '$path/$i' : path, _RefKind.action);
      if (ref != null) out.add(ref);
    }
    return List.unmodifiable(out);
  }

  _Ref? _ref(Object? raw, String path, _RefKind kind) {
    final String name;
    Object? params = const <String, Object?>{};
    if (raw is String) {
      name = raw;
    } else if (raw is JsonMap) {
      _keys(raw, path, const {'type', 'params'});
      final type = raw['type'];
      if (type is! String) {
        _add('missing_field', '$path/type', 'a reference needs a "type" name');
        return null;
      }
      name = type;
      params = raw['params'] ?? const <String, Object?>{};
      if (params is! JsonMap || !isJson(params)) {
        _add('invalid_value', '$path/params', 'must be a JSON object');
        return null;
      }
    } else {
      _add('invalid_value', path, 'a reference is a name or {type, params}');
      return null;
    }
    if (!_refPattern.hasMatch(name)) {
      _add('invalid_name', path, 'names must match ${_refPattern.pattern}');
      return null;
    }
    final frozen = copyJson(params, frozen: true) as JsonMap;
    final builtin = kind == _RefKind.action && _builtinActions.contains(name)
        ? _builtin(name, frozen, path)
        : null;
    return _Ref(name, frozen, path, builtin: builtin);
  }

  _Builtin? _builtin(String op, JsonMap params, String path) {
    final rawPath = params['path'];
    final target = rawPath is String ? JsonPointer.tryParse(rawPath) : null;
    if (rawPath is String && target == null) {
      _add('invalid_pointer', '$path/params/path',
          'must be a JSON Pointer into context');
      return null;
    }
    if (target == null || target.tokens.isEmpty) {
      _add('builtin_params', path,
          '$op needs "path": a non-empty JSON Pointer into context');
      return null;
    }
    switch (op) {
      case 'assign':
        final hasValue = params.containsKey('value');
        if (hasValue == params.containsKey('from')) {
          _add('builtin_params', path,
              'assign needs exactly one of "value" or "from"');
          return null;
        }
        if (hasValue) return _Builtin(op, target, value: params['value']);
        final from = _scopePointer(params['from'], '$path/params/from');
        return from == null ? null : _Builtin(op, target, from: from);
      case 'increment':
        final by = params['by'] ?? 1;
        if (by is! num) {
          _add('builtin_params', path, '"by" must be a number');
          return null;
        }
        return _Builtin(op, target, by: by);
      default:
        return _Builtin(op, target);
    }
  }

  _Invoke? _invoke(Object? raw, String path, String stateKey) {
    if (raw is! JsonMap) {
      _add('invalid_value', path, 'must be an object');
      return null;
    }
    _keys(raw, path, const {'id', 'src', 'input', 'onDone', 'onError'});
    final src = raw['src'];
    if (src is! String) {
      _add(src == null ? 'missing_field' : 'invalid_value', '$path/src',
          'needs a service name');
      return null;
    }
    if (!_refPattern.hasMatch(src)) {
      _add('invalid_name', '$path/src',
          'names must match ${_refPattern.pattern}');
    }
    final id = raw['id'] ?? '$stateKey.$src';
    if (id is! String) {
      _add('invalid_value', '$path/id', 'must be a string');
      return null;
    }

    final input = <String, _Input>{};
    final rawInput = raw['input'];
    if (rawInput != null && rawInput is! JsonMap) {
      _add('invalid_value', '$path/input', 'must be an object');
    } else if (rawInput is JsonMap) {
      for (final e in rawInput.entries) {
        final p = '$path/input/${_esc(e.key)}';
        final v = e.value;
        if (v is String) {
          final pointer = _scopePointer(v, p);
          if (pointer != null) input[e.key] = _Input.pointer(pointer);
        } else if (v is JsonMap &&
            v.length == 1 &&
            v.containsKey('value') &&
            isJson(v['value'])) {
          input[e.key] = _Input.literal(copyJson(v['value'], frozen: true));
        } else {
          _add('invalid_value', p, 'must be a pointer or {"value": json}');
        }
      }
    }

    return _Invoke(
      id: id,
      src: _Ref(src, const {}, '$path/src'),
      input: Map.unmodifiable(input),
      onDone: _transitions(raw['onDone'], '$path/onDone'),
      onError: _transitions(raw['onError'], '$path/onError'),
    );
  }

  JsonPointer? _scopePointer(Object? raw, String path) {
    final pointer = raw is String ? _parseScope(raw) : null;
    if (pointer == null) {
      _add('invalid_pointer', path,
          'must be a JSON Pointer starting with /context or /event');
    }
    return pointer;
  }

  static JsonPointer? _parseScope(String raw) {
    final pointer = JsonPointer.tryParse(raw);
    if (pointer == null || pointer.tokens.isEmpty) return null;
    final root = pointer.tokens.first;
    return root == 'context' || root == 'event' ? pointer : null;
  }

  String? _string(JsonMap map, String key, String base, {RegExp? pattern}) {
    final path = '$base/$key';
    if (!map.containsKey(key)) {
      _add('missing_field', path, 'required');
      return null;
    }
    final value = map[key];
    if (value is! String) {
      _add('invalid_value', path, 'must be a string');
      return null;
    }
    if (pattern != null && !pattern.hasMatch(value)) {
      _add('invalid_name', path, 'must match ${pattern.pattern}');
      return null;
    }
    return value;
  }

  void _keys(JsonMap map, String path, Set<String> allowed) {
    for (final key in map.keys) {
      if (!allowed.contains(key)) {
        _add('unknown_field', '$path/${_esc(key)}', 'unknown key "$key"');
      }
    }
  }

  static List<FlowIssue> _warnings(Map<String, _State> states, String initial) {
    final seen = {initial};
    final pending = [initial];
    while (pending.isNotEmpty) {
      for (final target in states[pending.removeLast()]!.targets) {
        if (seen.add(target)) pending.add(target);
      }
    }
    return List.unmodifiable([
      for (final key in states.keys)
        if (!seen.contains(key))
          FlowIssue('unreachable_state', '/states/${_esc(key)}',
              'not reachable from "$initial"'),
      for (final s in states.values)
        if (s.form case final form? when !s.on.containsKey(form.event))
          FlowIssue('unhandled_form_event', '/states/${_esc(s.key)}/form',
              '"${form.event}" has no transition in "${s.key}"'),
      if (!states.values.any((s) => s.isFinal))
        const FlowIssue(
            'no_final_state', '/states', 'the flow has no final state'),
    ]);
  }

  static String _esc(String key) => JsonPointer.escape(key);
}
