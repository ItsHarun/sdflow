part of 'flow.dart';

final _fieldNamePattern = RegExp(r'^[a-zA-Z][a-zA-Z0-9_]*$');

/// Field types (SPEC §3.10).
const _fieldTypes = {'string', 'number', 'integer', 'boolean'};

/// Field keywords and the types they apply to; null means every type.
const _fieldKeywords = <String, Set<String>?>{
  'type': null,
  'required': null,
  'title': null,
  'description': null,
  'bind': null,
  'messages': null,
  'const': null,
  'minLength': {'string'},
  'maxLength': {'string'},
  'pattern': {'string'},
  'minimum': {'number', 'integer'},
  'maximum': {'number', 'integer'},
  'enum': {'string', 'number', 'integer'},
};

/// Error codes a field check can report, in the order checks run.
const _fieldCodes = [
  'required',
  'type',
  'minLength',
  'maxLength',
  'pattern',
  'minimum',
  'maximum',
  'enum',
  'const',
];

/// Why a field or the whole form failed validation (SPEC §3.10).
final class FieldError {
  /// Creates an error.
  const FieldError(this.code, [this.message]);

  /// Reads an error written by [toJson]. Throws [FormatException].
  factory FieldError.fromJson(JsonMap json) => FieldError(
      _field<String>(json, 'code'), _field<String?>(json, 'message'));

  /// The failed check: `required`, `type`, `minLength`, `maxLength`,
  /// `pattern`, `minimum`, `maximum`, `enum`, `const` or `rule`.
  final String code;

  /// The definition's message for this check, if it has one. Apps can show
  /// their own text for [code] instead.
  final String? message;

  /// JSON form.
  JsonMap toJson() => {'code': code, if (message != null) 'message': message};

  @override
  bool operator ==(Object other) =>
      other is FieldError && other.code == code && other.message == message;

  @override
  int get hashCode => Object.hash(code, message);

  @override
  String toString() =>
      'FieldError($code${message == null ? '' : ': $message'})';
}

/// One field of a [FlowForm].
final class FlowField {
  FlowField._({
    required this.name,
    required this.type,
    required this.isRequired,
    required this.schema,
    required JsonPointer? bind,
    required RegExp? pattern,
  })  : _bind = bind,
        _pattern = pattern;

  /// The key the value is sent under in `event.data`.
  final String name;

  /// `string`, `number`, `integer` or `boolean`.
  final String type;

  /// Whether an empty value (missing, null or `""`) is an error.
  final bool isRequired;

  /// The field's definition as written, for renderers: `title`,
  /// `description`, `enum`, `minLength` and so on.
  final JsonMap schema;

  final JsonPointer? _bind;
  final RegExp? _pattern;

  /// The `title` annotation, if any.
  String? get title => schema['title'] as String?;

  /// The `description` annotation, if any.
  String? get description => schema['description'] as String?;

  /// The context pointer valid values are saved to, if any.
  String? get bind => _bind?.source;

  FieldError? _check(Object? value) {
    if (_isEmpty(value)) return isRequired ? _error('required') : null;
    final s = schema;
    bool fails(String code) => switch (code) {
          'type' => !switch (type) {
              'string' => value is String,
              'boolean' => value is bool,
              'integer' => value is num && value.isFinite && value % 1 == 0,
              _ => value is num && value.isFinite,
            },
          'minLength' => (value! as String).runes.length < (s[code]! as num),
          'maxLength' => (value! as String).runes.length > (s[code]! as num),
          'pattern' => !_pattern!.hasMatch(value! as String),
          'minimum' => (value! as num) < (s[code]! as num),
          'maximum' => (value! as num) > (s[code]! as num),
          'enum' => !(s[code]! as List<Object?>).contains(value),
          'const' => value != s[code],
          _ => false,
        };
    for (final code in _fieldCodes.skip(1)) {
      if ((code == 'type' || s.containsKey(code)) && fails(code)) {
        return _error(code);
      }
    }
    return null;
  }

  FieldError _error(String code) =>
      FieldError(code, (schema['messages'] as JsonMap?)?[code] as String?);
}

final class _Rule {
  _Rule(this.condition, this.field, this.message);

  final _Condition condition;
  final String field;
  final String message;
}

/// A state's form: the fields its submit event must carry, and how they are
/// checked and saved (SPEC §3.10). Get one from [FlowDefinition.formOf].
final class FlowForm {
  FlowForm._(this.event, this.fields, this._rules);

  /// The event that submits the form, `SUBMIT` unless the definition says
  /// otherwise.
  final String event;

  /// The fields, in definition order.
  final List<FlowField> fields;

  final List<_Rule> _rules;

  /// Current values for every bound field that has one in [context], for
  /// prefilling a view.
  JsonMap initialValues(JsonMap context) => {
        for (final f in fields)
          if (f._bind?.read(context) case final value?)
            f.name: copyJson(value, frozen: true),
      };

  /// Checks [values] as the engine would on submit, without changing
  /// anything, so a view can show errors while the user types. Rules read
  /// [context] as `context.*` and [values] as `event.data.*`.
  ///
  /// Returns field name → error, with `""` for form-wide rule errors; empty
  /// when the values are valid.
  Map<String, FieldError> validate(JsonMap values,
          {JsonMap context = const {}}) =>
      _validate(values, {
        'context': context,
        'event': {'type': event, 'data': values, 'output': null, 'error': null},
      });

  Map<String, FieldError> _validate(JsonMap values, JsonMap scope,
      [void Function(_Condition, _ExpressionError)? onExpressionError]) {
    final errors = <String, FieldError>{
      for (final f in fields)
        if (f._check(values[f.name]) case final error?) f.name: error,
    };
    if (errors.isNotEmpty) return Map.unmodifiable(errors);
    for (final rule in _rules) {
      if (errors.containsKey(rule.field)) continue;
      bool holds;
      try {
        holds = rule.condition.test(scope);
      } on _ExpressionError catch (e) {
        onExpressionError?.call(rule.condition, e);
        holds = false;
      }
      if (!holds) errors[rule.field] = FieldError('rule', rule.message);
    }
    return Map.unmodifiable(errors);
  }

  /// Saves valid [values] to [context]. Returns the first pointer that could
  /// not be written, or null.
  JsonPointer? _bind(JsonMap values, JsonMap context) {
    for (final f in fields) {
      final pointer = f._bind;
      if (pointer == null) continue;
      final value = values[f.name];
      if (_isEmpty(value)) {
        pointer.remove(context);
      } else if (!pointer.write(context, copyJson(value))) {
        return pointer;
      }
    }
    return null;
  }
}

bool _isEmpty(Object? value) => value == null || value == '';

/// Parses a state's `form`, reporting problems through [add].
final class _FormParser {
  _FormParser(this.add);

  final void Function(String code, String path, String message) add;

  FlowForm? parse(Object? raw, String path) {
    if (raw is! JsonMap || !isJson(raw)) {
      add('invalid_value', path, 'must be a JSON object');
      return null;
    }
    for (final key in raw.keys) {
      if (!const {'event', 'fields', 'rules'}.contains(key)) {
        add('unknown_field', '$path/${JsonPointer.escape(key)}',
            'unknown key "$key"');
      }
    }
    final event = raw['event'] ?? 'SUBMIT';
    if (event is! String || !_eventPattern.hasMatch(event) || event == 'BACK') {
      add('invalid_value', '$path/event',
          'must be an event name other than BACK');
    }

    final fields = <FlowField>[];
    final rawFields = raw['fields'];
    if (rawFields == null) {
      add('missing_field', '$path/fields', 'required');
    } else if (rawFields is! JsonMap || rawFields.isEmpty) {
      add('invalid_value', '$path/fields', 'must be a non-empty object');
    } else {
      for (final e in rawFields.entries) {
        final field =
            _field(e.key, e.value, '$path/fields/${JsonPointer.escape(e.key)}');
        if (field != null) fields.add(field);
      }
    }

    final rules = <_Rule>[];
    final rawRules = raw['rules'] ?? const <Object?>[];
    if (rawRules is! List<Object?>) {
      add('invalid_value', '$path/rules', 'must be a list');
    } else {
      for (var i = 0; i < rawRules.length; i++) {
        final rule = _rule(rawRules[i], '$path/rules/$i',
            rawFields is JsonMap ? rawFields.keys.toSet() : const {});
        if (rule != null) rules.add(rule);
      }
    }
    return event is String
        ? FlowForm._(event, List.unmodifiable(fields), List.unmodifiable(rules))
        : null;
  }

  FlowField? _field(String name, Object? raw, String path) {
    if (!_fieldNamePattern.hasMatch(name)) {
      add('invalid_name', path,
          'field names must match ${_fieldNamePattern.pattern}');
    }
    if (raw is! JsonMap) {
      add('invalid_value', path, 'a field must be an object');
      return null;
    }
    final type = raw['type'];
    if (type == null) {
      add('missing_field', '$path/type', 'required');
      return null;
    }
    if (type is! String || !_fieldTypes.contains(type)) {
      add('invalid_value', '$path/type',
          'must be one of ${_fieldTypes.join(', ')}');
      return null;
    }
    var ok = true;
    void bad(String code, String key, String message) {
      ok = false;
      add(code, key.isEmpty ? path : '$path/$key', message);
    }

    for (final key in raw.keys) {
      if (!_fieldKeywords.containsKey(key)) {
        bad('unknown_field', JsonPointer.escape(key), 'unknown key "$key"');
      } else if (_fieldKeywords[key] case final types?
          when !types.contains(type)) {
        bad('invalid_value', key, '"$key" does not apply to $type fields');
      }
    }
    bool isValue(Object? v) => switch (type) {
          'string' => v is String,
          'boolean' => v is bool,
          'integer' => v is num && v % 1 == 0,
          _ => v is num,
        };

    if (raw['required'] case final v? when v is! bool) {
      bad('invalid_value', 'required', 'must be a boolean');
    }
    for (final key in const ['title', 'description']) {
      if (raw[key] case final v? when v is! String) {
        bad('invalid_value', key, 'must be a string');
      }
    }
    for (final (low, high, isCount) in const [
      ('minLength', 'maxLength', true),
      ('minimum', 'maximum', false),
    ]) {
      for (final key in [low, high]) {
        final v = raw[key];
        if (v != null && (v is! num || (isCount && (v < 0 || v % 1 != 0)))) {
          bad('invalid_value', key,
              isCount ? 'must be a non-negative integer' : 'must be a number');
        }
      }
      if ((raw[low], raw[high]) case (final num a, final num b) when a > b) {
        bad('invalid_value', low, '"$low" is greater than "$high"');
      }
    }
    if (raw['enum'] case final v?
        when v is! List<Object?> || v.isEmpty || !v.every(isValue)) {
      bad('invalid_value', 'enum', 'must be a non-empty list of $type values');
    }
    if (raw.containsKey('const') && !isValue(raw['const'])) {
      bad('invalid_value', 'const', 'must be a $type value');
    }

    RegExp? pattern;
    if (raw['pattern'] case final v?) {
      if (v is! String) {
        bad('invalid_value', 'pattern', 'must be a string');
      } else {
        try {
          pattern = RegExp(v);
        } on FormatException catch (e) {
          bad('invalid_pattern', 'pattern', e.message);
        }
        // Length is checked before the pattern, so a slow pattern only ever
        // sees bounded input.
        if (!raw.containsKey('maxLength')) {
          bad('missing_field', 'maxLength', 'a field with a pattern needs one');
        }
      }
    }

    JsonPointer? bind;
    if (raw['bind'] case final v?) {
      bind = v is String ? JsonPointer.tryParse(v) : null;
      if (bind == null || bind.tokens.isEmpty) {
        bad('invalid_pointer', 'bind',
            'must be a non-empty JSON Pointer into context');
      }
    }

    if (raw['messages'] case final v?) {
      if (v is! JsonMap) {
        bad('invalid_value', 'messages', 'must be an object');
      } else {
        for (final e in v.entries) {
          final p = 'messages/${JsonPointer.escape(e.key)}';
          if (!_fieldCodes.contains(e.key)) {
            bad('unknown_field', p, 'not a field error code');
          } else if (e.value is! String) {
            bad('invalid_value', p, 'must be a string');
          }
        }
      }
    }

    return ok
        ? FlowField._(
            name: name,
            type: type,
            isRequired: raw['required'] == true,
            schema: copyJson(raw, frozen: true) as JsonMap,
            bind: bind,
            pattern: pattern,
          )
        : null;
  }

  _Rule? _rule(Object? raw, String path, Set<String> fieldNames) {
    if (raw is! JsonMap) {
      add('invalid_value', path, 'a rule must be an object');
      return null;
    }
    for (final key in raw.keys) {
      if (!const {'check', 'field', 'message'}.contains(key)) {
        add('unknown_field', '$path/${JsonPointer.escape(key)}',
            'unknown key "$key"');
      }
    }
    final field = raw['field'] ?? '';
    if (field is! String || (field != '' && !fieldNames.contains(field))) {
      add('invalid_value', '$path/field', 'must name a field of this form');
    }
    final message = raw['message'];
    if (message is! String) {
      add(message == null ? 'missing_field' : 'invalid_value', '$path/message',
          'a rule needs a message string');
    }
    if (!raw.containsKey('check')) {
      add('missing_field', '$path/check', 'required');
      return null;
    }
    final condition =
        _ExpressionCompiler(add).compile(raw['check'], '$path/check');
    return condition != null && field is String && message is String
        ? _Rule(condition, field, message)
        : null;
  }
}
