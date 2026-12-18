part of 'flow.dart';

/// Lifecycle of a flow.
enum FlowStatus {
  /// Created, not started.
  idle,

  /// Running and accepting events.
  active,

  /// Reached a final state.
  done,

  /// Stopped by an unrecoverable error; see [FlowSnapshot.error].
  error,
}

/// A structured error, as seen at `/event/error` and in [FlowSnapshot.error].
final class FlowErrorInfo {
  /// Creates an error.
  const FlowErrorInfo(this.code, this.message, {this.data});

  /// Reads an error written by [toJson]. Throws [FormatException].
  factory FlowErrorInfo.fromJson(JsonMap json) => FlowErrorInfo(
        _field<String>(json, 'code'),
        _field<String>(json, 'message'),
        data: json['data'],
      );

  /// Machine-readable code.
  final String code;

  /// Human-readable message.
  final String message;

  /// Optional JSON details.
  final Object? data;

  /// JSON form.
  JsonMap toJson() => {'code': code, 'message': message, 'data': data};

  @override
  String toString() => 'FlowErrorInfo($code): $message';
}

/// A running delayed transition (SPEC §3.12), as listed in
/// [FlowSnapshot.timers].
final class FlowTimer {
  /// Creates a timer record.
  const FlowTimer(this.state, this.delay, this.due);

  /// Reads a timer written by [toJson]. Throws [FormatException].
  factory FlowTimer.fromJson(JsonMap json) => FlowTimer(
        _field<String>(json, 'state'),
        _field<int>(json, 'delay'),
        DateTime.parse(_field<String>(json, 'due')).toUtc(),
      );

  /// The state whose `after` entry this is.
  final String state;

  /// The delay in milliseconds, as written in the definition.
  final int delay;

  /// When the timer fires, in UTC.
  final DateTime due;

  /// JSON form; [due] is ISO 8601 UTC.
  JsonMap toJson() =>
      {'state': state, 'delay': delay, 'due': due.toUtc().toIso8601String()};

  @override
  bool operator ==(Object other) =>
      other is FlowTimer &&
      other.state == state &&
      other.delay == delay &&
      other.due == due;

  @override
  int get hashCode => Object.hash(state, delay, due);

  @override
  String toString() => 'FlowTimer($state, $delay ms, due $due)';
}

/// An immutable, serializable view of a flow at one moment. Persist
/// [toJson] and pass [FlowSnapshot.fromJson] to [FlowEngine.restore] to
/// resume.
final class FlowSnapshot {
  FlowSnapshot._({
    required this.flowId,
    required this.flowVersion,
    required this.status,
    required this.state,
    required this.context,
    required this.history,
    required this.output,
    required this.error,
    required this.meta,
    this.formErrors = const {},
    this.timers = const [],
    this.child,
    bool hasTimers = true,
  }) : _hasTimers = hasTimers;

  /// Reads a snapshot written by [toJson]. Throws [FormatException].
  factory FlowSnapshot.fromJson(JsonMap json) {
    final status = _field<String>(json, 'status');
    final error = json['error'];
    final meta = json['meta'];
    final formErrors = json['formErrors'];
    final timers = json['timers'];
    final child = json['child'];
    return FlowSnapshot._(
      flowId: _field<String>(json, 'flowId'),
      flowVersion: _field<String>(json, 'flowVersion'),
      status: FlowStatus.values.firstWhere(
        (s) => s.name == status,
        orElse: () => throw FormatException('unknown status "$status"'),
      ),
      state: _field<String?>(json, 'state'),
      context:
          copyJson(_field<JsonMap>(json, 'context'), frozen: true) as JsonMap,
      history: List.unmodifiable(_field<List<Object?>>(json, 'history').map(
          (s) => s is String
              ? s
              : throw FormatException('"history" must hold strings'))),
      output: copyJson(json['output'], frozen: true),
      error: error is JsonMap ? FlowErrorInfo.fromJson(error) : null,
      meta: meta is JsonMap ? copyJson(meta, frozen: true) as JsonMap : null,
      formErrors: formErrors is JsonMap
          ? Map.unmodifiable({
              for (final e in formErrors.entries)
                e.key: FieldError.fromJson(_field<JsonMap>(formErrors, e.key)),
            })
          : const {},
      timers: timers is List<Object?>
          ? List.unmodifiable(timers.map((t) => t is JsonMap
              ? FlowTimer.fromJson(t)
              : throw const FormatException('"timers" must hold objects')))
          : const [],
      child: switch (child) {
        null => null,
        final JsonMap c => FlowSnapshot.fromJson(c),
        _ => throw const FormatException('"child" must be an object'),
      },
      hasTimers: timers != null,
    );
  }

  /// The definition's id.
  final String flowId;

  /// The definition's version.
  final String flowVersion;

  /// Lifecycle status.
  final FlowStatus status;

  /// The current state key, or null before [FlowEngine.start].
  final String? state;

  /// The current context.
  final JsonMap context;

  /// States BACK can return to, oldest first.
  final List<String> history;

  /// The flow's output once [status] is [FlowStatus.done].
  final Object? output;

  /// The failure once [status] is [FlowStatus.error].
  final FlowErrorInfo? error;

  /// The current state's `meta`, for renderers.
  final JsonMap? meta;

  /// Why the last submit of the current state's form was rejected: field
  /// name → error, `""` for form-wide rules. Empty after a valid submit and
  /// whenever a state is entered (SPEC §3.10).
  final Map<String, FieldError> formErrors;

  /// Running delayed transitions (SPEC §3.12), in the order they will fire.
  final List<FlowTimer> timers;

  /// The running subflow's snapshot, if the current state invokes a flow
  /// (SPEC §4.4). Its fields are the subflow's own; walk [child] down to
  /// find the step the user is on.
  final FlowSnapshot? child;

  /// False for a snapshot written before timers were recorded (0.4 or
  /// older): restoring it starts the active states' timers afresh.
  final bool _hasTimers;

  /// JSON form, for persistence.
  JsonMap toJson() => {
        'flowId': flowId,
        'flowVersion': flowVersion,
        'status': status.name,
        'state': state,
        'context': context,
        'history': history,
        'output': output,
        'error': error?.toJson(),
        'meta': meta,
        'formErrors': {
          for (final e in formErrors.entries) e.key: e.value.toJson(),
        },
        'timers': [for (final t in timers) t.toJson()],
        if (child case final child?) 'child': child.toJson(),
      };
}

T _field<T>(JsonMap json, String key) {
  final value = json[key];
  if (value is T) return value;
  throw FormatException('"$key" must be a $T, got ${value.runtimeType}');
}
