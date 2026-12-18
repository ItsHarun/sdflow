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
    this.stores = const {},
  });

  /// Guards by name.
  final Map<String, FlowGuard> guards;

  /// Actions by name. Must not use a built-in name.
  final Map<String, FlowAction> actions;

  /// Services by name.
  final Map<String, FlowService> services;

  /// Stores by name (SPEC §5.9): state the app owns and flows share. A
  /// store name matches `^[a-zA-Z][a-zA-Z0-9_]*$`.
  final Map<String, FlowStore> stores;
}

/// A JSON object the app owns and flows share, such as a cart or a session
/// (SPEC §5.9). Flows read it through `/store/<name>` pointers and
/// `store.<name>` paths, and write it with a built-in action's `store`
/// param if it is [writable].
///
/// One store can be in several registries, so engines share its value.
/// When it changes, every running flow that names it re-checks its `always`
/// transitions.
final class FlowStore {
  /// Creates a store holding a copy of [initial].
  ///
  /// Throws [ArgumentError] if [initial] is not JSON.
  FlowStore(JsonMap initial, {this.writable = true})
      : _value = _copyOf(initial, 'initial');

  /// Whether flows may write it. A flow that writes a read-only store fails
  /// to load (`read_only_store`); the app can always [set] it.
  final bool writable;

  JsonMap _value;
  JsonMap? _frozen;
  final _changes = StreamController<JsonMap>.broadcast();
  final _listeners = <(FlowEngine, String)>[];

  /// The current value (read-only).
  JsonMap get value => _frozen ??= copyJson(_value, frozen: true) as JsonMap;

  /// Emits the new value after each change, once per change by the app and
  /// once per macrostep in which a flow changed it.
  Stream<JsonMap> get changes => _changes.stream;

  /// Replaces the value with a copy of [value]. Running flows that name this
  /// store re-check their `always` transitions.
  ///
  /// Throws [ArgumentError] if [value] is not JSON.
  ///
  /// Called from inside sdflow (an action, a guard or an observer), it takes
  /// effect once the current step, and the changes it set off, are done
  /// (SPEC §5.9 rule 5).
  void set(JsonMap value) {
    final copy = _copyOf(value, 'value');
    _deferred.add(() {
      _value = copy;
      _changed(null);
    });
    _runDeferred();
  }

  static JsonMap _copyOf(JsonMap value, String name) {
    if (!isJson(value)) throw ArgumentError.value(value, name, 'must be JSON');
    return copyJson(value) as JsonMap;
  }

  /// A flow wrote [_value] in place.
  void _touch() => _frozen = null;

  /// Tells the app, then queues a re-check for every listening engine but
  /// [origin].
  void _changed(FlowEngine? origin) {
    _frozen = null;
    if (_changes.hasListener) _changes.add(value);
    for (final (engine, name) in [..._listeners]) {
      if (!identical(engine, origin)) {
        _deferred.add(() => engine._storeChanged(name));
      }
    }
  }
}

/// Store work waiting until no engine is in a macrostep (SPEC §5.9). It runs
/// in order and never nested, so engines reacting to each other take turns
/// instead of recursing. Empty between calls into sdflow.
final _deferred = Queue<void Function()>();
var _enginesStepping = 0;
var _runningDeferred = false;

/// Engines re-checked by the current run, whose counts reset when it ends.
final _reacting = <FlowEngine>{};

void _runDeferred() {
  if (_enginesStepping > 0 || _runningDeferred) return;
  _runningDeferred = true;
  (Object, StackTrace)? failure;
  try {
    while (_deferred.isNotEmpty) {
      try {
        _deferred.removeFirst()();
      } catch (e, s) {
        // Hand out the rest of the changes before reporting it.
        failure ??= (e, s);
      }
    }
    if (failure case (final e, final s)) Error.throwWithStackTrace(e, s);
  } finally {
    _runningDeferred = false;
    for (final engine in _reacting) {
      engine._storeRechecks = 0;
    }
    _reacting.clear();
  }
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
