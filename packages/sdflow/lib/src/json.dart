/// JSON value helpers and RFC 6901 JSON Pointer, shared by the parser and
/// the engine.
library;

/// A JSON object.
typedef JsonMap = Map<String, Object?>;

/// Whether [value] is a JSON value: null, bool, finite num, String, or a
/// List / String-keyed Map of JSON values.
bool isJson(Object? value) => switch (value) {
      null || bool() || String() => true,
      final num n => n.isFinite,
      final List<Object?> l => l.every(isJson),
      final Map<String, Object?> m => m.values.every(isJson),
      _ => false,
    };

/// Deep-copies a JSON value. With [frozen], every Map and List in the copy is
/// unmodifiable.
Object? copyJson(Object? value, {bool frozen = false}) => switch (value) {
      final Map<String, Object?> m => frozen
          ? Map<String, Object?>.unmodifiable({
              for (final e in m.entries) e.key: copyJson(e.value, frozen: true),
            })
          : <String, Object?>{
              for (final e in m.entries) e.key: copyJson(e.value),
            },
      final List<Object?> l => frozen
          ? List<Object?>.unmodifiable([
              for (final v in l) copyJson(v, frozen: true),
            ])
          : <Object?>[for (final v in l) copyJson(v)],
      _ => value,
    };

/// Returns a mutable copy of [base] with [over] merged in. Objects merge
/// recursively; any other value from [over] replaces the one in [base].
JsonMap deepMerge(JsonMap base, JsonMap over) {
  final out = copyJson(base) as JsonMap;
  for (final e in over.entries) {
    final current = out[e.key];
    final next = e.value;
    out[e.key] = current is JsonMap && next is JsonMap
        ? deepMerge(current, next)
        : copyJson(next);
  }
  return out;
}

final _arrayIndex = RegExp(r'^(0|[1-9][0-9]*)$');
final _badEscape = RegExp(r'~(?![01])');

/// An RFC 6901 JSON Pointer.
final class JsonPointer {
  JsonPointer._(this.source, this.tokens);

  /// The pointer as written, e.g. `/context/user/name`.
  final String source;

  /// Unescaped reference tokens.
  final List<String> tokens;

  /// Parses [source], or returns null if it is not a valid pointer.
  static JsonPointer? tryParse(String source) {
    if (source.isEmpty) return JsonPointer._(source, const []);
    if (!source.startsWith('/')) return null;
    final tokens = <String>[];
    for (final raw in source.substring(1).split('/')) {
      if (_badEscape.hasMatch(raw)) return null;
      tokens.add(raw.replaceAll('~1', '/').replaceAll('~0', '~'));
    }
    return JsonPointer._(source, List.unmodifiable(tokens));
  }

  /// Escapes one reference token for use in a pointer string.
  static String escape(String token) =>
      token.replaceAll('~', '~0').replaceAll('/', '~1');

  /// The value at this pointer in [root], or null if nothing is there.
  Object? read(Object? root) {
    Object? node = root;
    for (final token in tokens) {
      switch (node) {
        case final Map<String, Object?> m:
          node = m[token];
        case final List<Object?> l:
          final i = _index(token, l.length);
          if (i == null) return null;
          node = l[i];
        default:
          return null;
      }
    }
    return node;
  }

  /// Writes [value] at this pointer in [root], creating missing (or null)
  /// intermediate objects. Returns false if the path runs through a value
  /// that is not a container, or through a List index that does not exist.
  bool write(JsonMap root, Object? value) {
    if (tokens.isEmpty) return false;
    Object? node = root;
    for (final token in tokens.take(tokens.length - 1)) {
      switch (node) {
        case final Map<String, Object?> m:
          node = m[token] ??= <String, Object?>{};
        case final List<Object?> l:
          final i = _index(token, l.length);
          if (i == null) return false;
          node = l[i];
        default:
          return false;
      }
    }
    switch (node) {
      case final Map<String, Object?> m:
        m[tokens.last] = value;
        return true;
      case final List<Object?> l:
        final i = _index(tokens.last, l.length);
        if (i == null) return false;
        l[i] = value;
        return true;
      default:
        return false;
    }
  }

  /// Removes the value at this pointer in [root]. Does nothing if absent.
  void remove(JsonMap root) {
    if (tokens.isEmpty) return;
    final parent =
        JsonPointer._('', tokens.sublist(0, tokens.length - 1)).read(root);
    switch (parent) {
      case final Map<String, Object?> m:
        m.remove(tokens.last);
      case final List<Object?> l:
        final i = _index(tokens.last, l.length);
        if (i != null) l.removeAt(i);
    }
  }

  static int? _index(String token, int length) {
    if (!_arrayIndex.hasMatch(token)) return null;
    final i = int.parse(token);
    return i < length ? i : null;
  }

  @override
  String toString() => source;
}
