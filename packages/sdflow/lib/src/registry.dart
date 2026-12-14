part of 'flow.dart';

/// Decides whether a transition may be taken. Must be synchronous and free of
/// side effects. A guard that throws counts as `false`.
typedef FlowGuard = bool Function(GuardArgs args);

/// A named side effect (analytics, haptics, logging). Actions cannot change
/// context: only the built-in `assign`, `unset` and `increment` can.
typedef FlowAction = void Function(ActionArgs args);

/// Asynchronous work started by a state's `invoke`, such as an API call. The
/// result must be a JSON value. Throw [FlowServiceException] for a structured
/// error.
typedef FlowService = Future<Object?> Function(ServiceArgs args);

/// The behaviour a definition may reference, by name. Definitions can only
/// call what the host app registers here.
final class FlowRegistry {
  /// Creates a registry.
  const FlowRegistry({
    this.guards = const {},
    this.actions = const {},
    this.services = const {},
  });

  /// Guards by name.
  final Map<String, FlowGuard> guards;

  /// Actions by name. Must not use a built-in name.
  final Map<String, FlowAction> actions;

  /// Services by name.
  final Map<String, FlowService> services;
}

/// What a [FlowGuard] can see.
final class GuardArgs {
  GuardArgs._(this.context, this.event, this.params);

  /// The current context (read-only).
  final JsonMap context;

  /// The event being processed.
  final FlowEvent event;

  /// The `params` from the guard reference.
  final JsonMap params;
}

/// What a [FlowAction] can see.
final class ActionArgs {
  ActionArgs._(this.context, this.event, this.params);

  /// The current context (read-only).
  final JsonMap context;

  /// The event being processed.
  final FlowEvent event;

  /// The `params` from the action reference.
  final JsonMap params;
}

/// What a [FlowService] receives.
final class ServiceArgs {
  ServiceArgs._(this.input, this.signal);

  /// The invoke's `input`, resolved when the state was entered (read-only).
  final JsonMap input;

  /// Cancelled when the state is left or the engine is disposed. A result
  /// that arrives after cancellation is discarded.
  final CancellationSignal signal;
}

/// Tells a [FlowService] that its result is no longer wanted.
final class CancellationSignal {
  CancellationSignal._();

  final _cancelled = Completer<void>();

  /// Whether the service's state was left or the engine was disposed.
  bool get isCancelled => _cancelled.isCompleted;

  /// Completes on cancellation.
  Future<void> get whenCancelled => _cancelled.future;

  void _cancel() {
    if (!_cancelled.isCompleted) _cancelled.complete();
  }
}

/// Throw from a [FlowService] to give `onError` a structured error.
final class FlowServiceException implements Exception {
  /// Creates a service error.
  const FlowServiceException(this.code, this.message, {this.data});

  /// Machine-readable code, available as `/event/error/code`.
  final String code;

  /// Human-readable message.
  final String message;

  /// Optional JSON details. Dropped if not JSON.
  final Object? data;

  @override
  String toString() => 'FlowServiceException($code): $message';
}
