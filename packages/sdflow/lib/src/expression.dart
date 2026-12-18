part of 'flow.dart';

const _maxExpressionDepth = 32;
const _maxExpressionNodes = 256;

/// Arity of each operator: (min, max), max null for unbounded (SPEC §3.9).
const _operators = <String, (int, int?)>{
  'var': (1, 1),
  'missing': (1, null),
  '==': (2, 2),
  '!=': (2, 2),
  '<': (2, 3),
  '<=': (2, 3),
  '>': (2, 2),
  '>=': (2, 2),
  'and': (1, null),
  'or': (1, null),
  '!': (1, 1),
  'in': (2, 2),
};

/// Value types, used both at load time (static, [any] when unknown) and at
/// runtime, so the two always agree on what is a mismatch.
enum _T { any, nil, bool, num, string, list, object }

_T _typeOf(Object? v) => switch (v) {
      null => _T.nil,
      bool() => _T.bool,
      num() => _T.num,
      String() => _T.string,
      List<Object?>() => _T.list,
      _ => _T.object,
    };

/// Why [op] cannot take arguments of types [ts], or null if it can. [_T.any]
/// is compatible with everything.
String? _typeError(String op, List<_T> ts) {
  bool all(Set<_T> ok) => ts.every((t) => t == _T.any || ok.contains(t));
  final known = ts.where((t) => t != _T.any).toSet();
  final names = ts.map((t) => t.name).join(', ');
  switch (op) {
    case 'and' || 'or':
      return all({_T.bool}) ? null : '"$op" needs booleans, got $names';
    case '!':
      return all({_T.bool, _T.list})
          ? null
          : '"!" needs a boolean or a list, got $names';
    case '==' || '!=':
      if (ts.contains(_T.nil)) return null;
      return all({_T.bool, _T.num, _T.string}) && known.length <= 1
          ? null
          : '"$op" needs two values of the same type, got $names';
    case '<' || '<=' || '>' || '>=':
      return all({_T.num, _T.string}) && known.length <= 1
          ? null
          : '"$op" needs numbers or strings, all the same type, got $names';
    case 'in':
      final ok = switch (ts[1]) {
        _T.list => ts[0] != _T.list && ts[0] != _T.object,
        _T.string => ts[0] == _T.string || ts[0] == _T.any,
        _T.any => ts[0] != _T.list && ts[0] != _T.object,
        _ => false,
      };
      return ok
          ? null
          : '"in" needs (value, list) or (string, string), '
              'got $names';
  }
  return null;
}

/// Thrown while evaluating an expression whose values have the wrong types.
final class _ExpressionError implements Exception {
  _ExpressionError(this.message);

  final String message;
}

typedef _Eval = Object? Function(JsonMap scope);

/// A compiled guard expression (SPEC §3.9).
final class _Condition {
  _Condition(this.path, this._eval);

  /// Where the expression is in the definition, for error messages.
  final String path;
  final _Eval _eval;

  /// Throws [_ExpressionError] on a runtime type mismatch.
  bool test(JsonMap scope) {
    final value = _eval(scope);
    if (value is bool) return value;
    throw _ExpressionError('produced ${_typeOf(value).name}, not a boolean');
  }
}

/// Compiles one guard expression, reporting problems through [add].
final class _ExpressionCompiler {
  _ExpressionCompiler(this.add, {this.onStore});

  final void Function(String code, String path, String message) add;

  /// Records a `var` path into a store. Null where stores can't be read
  /// (form rules), which makes such a path `invalid_pointer`.
  final void Function(String name, String path)? onStore;
  int _nodes = 0;
  bool _tooLarge = false;
  String _root = '';
  bool _failed = false;

  _Condition? compile(Object? raw, String path) {
    _root = path;
    final (type, eval) = _node(raw, path, 1);
    if (type != _T.bool && type != _T.any) {
      _fail('type_mismatch', path,
          'a guard expression must produce a boolean, not ${type.name}');
    }
    return _failed ? null : _Condition(path, eval);
  }

  void _fail(String code, String path, String message) {
    _failed = true;
    add(code, path, message);
  }

  (_T, _Eval) _node(Object? raw, String path, int depth) {
    if (++_nodes > _maxExpressionNodes || depth > _maxExpressionDepth) {
      if (!_tooLarge) {
        _tooLarge = true;
        _fail(
            'expression_too_large',
            _root, // at the guard itself, so every implementation agrees
            'expressions are limited to $_maxExpressionNodes nodes and '
                'depth $_maxExpressionDepth');
      }
      return (_T.any, (_) => null);
    }
    switch (raw) {
      case null || bool() || num() || String():
        return (_typeOf(raw), (_) => raw);
      case final List<Object?> items:
        final evals = [
          for (var i = 0; i < items.length; i++)
            _node(items[i], '$path/$i', depth + 1).$2,
        ];
        return (_T.list, (scope) => [for (final e in evals) e(scope)]);
      case final JsonMap map when map.length == 1:
        return _operation(map.keys.single, map.values.single, path, depth);
      default:
        _fail('invalid_value', path,
            'an operation is an object with exactly one operator key');
        return (_T.any, (_) => null);
    }
  }

  (_T, _Eval) _operation(String op, Object? value, String path, int depth) {
    final opPath = '$path/${JsonPointer.escape(op)}';
    final arity = _operators[op];
    if (arity == null) {
      _fail('unknown_operator', opPath, '"$op" is not a supported operator');
      return (_T.any, (_) => null);
    }
    final args = value is List<Object?> ? value : [value];
    String argPath(int i) => value is List ? '$opPath/$i' : opPath;
    final (min, max) = arity;
    if (args.length < min || (max != null && args.length > max)) {
      final want = max == null
          ? 'at least $min'
          : min == max
              ? '$min'
              : '$min to $max';
      _fail('invalid_arity', opPath,
          '"$op" takes $want arguments, got ${args.length}');
      return (_T.any, (_) => null);
    }

    if (op == 'var' || op == 'missing') {
      final paths = <(String, JsonPointer)>[];
      final store = onStore;
      for (var i = 0; i < args.length; i++) {
        final pointer = _dotPath(args[i]);
        final intoStore = pointer?.tokens.first == 'store';
        if (pointer == null || (intoStore && store == null)) {
          _fail(
              'invalid_pointer',
              argPath(i),
              store == null
                  ? 'must be a dot path starting with context or event, '
                      'such as "context.user.age"'
                  : 'must be a dot path starting with context, event or '
                      'store.<name>, such as "context.user.age"');
        } else {
          if (intoStore) store!(pointer.tokens[1], argPath(i));
          paths.add((args[i]! as String, pointer));
        }
      }
      if (op == 'var') {
        final pointer = paths.isEmpty ? null : paths.single.$2;
        return (_T.any, (scope) => pointer?.read(scope));
      }
      return (
        _T.list,
        (scope) => [
              for (final (name, pointer) in paths)
                if (pointer.read(scope) case null || '') name,
            ],
      );
    }

    final compiled = [
      for (var i = 0; i < args.length; i++)
        _node(args[i], argPath(i), depth + 1),
    ];
    final evals = [for (final c in compiled) c.$2];
    final types = [for (final c in compiled) c.$1];
    // and/or check each argument on its own, since they short-circuit.
    final checks = op == 'and' || op == 'or'
        ? [
            for (final t in types) _typeError(op, [t])
          ]
        : [_typeError(op, types)];
    for (final error in checks.whereType<String>()) {
      _fail('type_mismatch', opPath, error);
    }

    List<Object?> values(JsonMap scope) {
      final vs = [for (final e in evals) e(scope)];
      if (_typeError(op, [for (final v in vs) _typeOf(v)]) case final e?) {
        throw _ExpressionError(e);
      }
      return vs;
    }

    bool logic(JsonMap scope, {required bool stopOn}) {
      for (final e in evals) {
        final v = e(scope);
        if (v is! bool) {
          throw _ExpressionError(
              '"$op" needs booleans, got ${_typeOf(v).name}');
        }
        if (v == stopOn) return v;
      }
      return !stopOn;
    }

    final _Eval eval = switch (op) {
      '==' => (s) => _eq(values(s)),
      '!=' => (s) => !_eq(values(s)),
      '<' => (s) => _chain(values(s), (c) => c < 0),
      '<=' => (s) => _chain(values(s), (c) => c <= 0),
      '>' => (s) => _chain(values(s), (c) => c > 0),
      '>=' => (s) => _chain(values(s), (c) => c >= 0),
      'and' => (s) => logic(s, stopOn: false),
      'or' => (s) => logic(s, stopOn: true),
      '!' => (s) => switch (values(s).single) {
            final bool b => !b,
            final v => (v! as List).isEmpty,
          },
      _ => (s) => switch (values(s)) {
            [final String a, final String b] => b.contains(a),
            [final a, final List<Object?> b] => b.contains(a),
            _ => throw StateError('unreachable'),
          },
    };
    return (_T.bool, eval);
  }

  static bool _eq(List<Object?> vs) => vs[0] == vs[1];

  /// `a op b`, or `a op b && b op c` for the three-argument form.
  static bool _chain(List<Object?> vs, bool Function(int) test) {
    for (var i = 0; i + 1 < vs.length; i++) {
      if (!test(_compare(vs[i], vs[i + 1]))) return false;
    }
    return true;
  }

  static int _compare(Object? a, Object? b) {
    if (a is num && b is num) {
      // Operators, not compareTo, so -0.0 equals 0.0 as in JSONLogic.
      return a < b ? -1 : (a > b ? 1 : 0);
    }
    return (a! as String).compareTo(b! as String);
  }

  /// `context.user.age` → `/context/user/age`; null if malformed.
  static JsonPointer? _dotPath(Object? raw) {
    if (raw is! String) return null;
    final tokens = raw.split('.');
    if (tokens.any((t) => t.isEmpty) || !_isScopePath(tokens)) return null;
    return JsonPointer.tryParse('/${tokens.map(JsonPointer.escape).join('/')}');
  }
}
