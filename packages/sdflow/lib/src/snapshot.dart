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
  });

  /// Reads a snapshot written by [toJson]. Throws [FormatException].
  factory FlowSnapshot.fromJson(JsonMap json) {
    final status = _field<String>(json, 'status');
    final error = json['error'];
    final meta = json['meta'];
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
      };
}

T _field<T>(JsonMap json, String key) {
  final value = json[key];
  if (value is T) return value;
  throw FormatException('"$key" must be a $T, got ${value.runtimeType}');
}
