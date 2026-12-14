part of 'flow.dart';

const _maxAlwaysPerStep = 100;

/// An event sent to a running flow.
final class FlowEvent {
  /// Creates an event. [data] must be JSON; it is readable at `/event/data`.
  const FlowEvent(this.type, {this.data = const {}})
      : output = null,
        error = null;

  const FlowEvent._(this.type, {this.output, this.error}) : data = const {};

  /// The event name, such as `SUBMIT`.
  final String type;

  /// The event payload.
  final JsonMap data;

  /// For the engine's internal `sdflow.done.*` events: the service output.
  final Object? output;

  /// For the engine's internal `sdflow.error.*` events: the failure.
  final FlowErrorInfo? error;

  JsonMap get _scope =>
      {'type': type, 'data': data, 'output': output, 'error': error?.toJson()};

  @override
  String toString() => 'FlowEvent($type)';
}

/// Thrown by [FlowEngine.restore] when a snapshot does not belong to the
/// definition.
final class FlowRestoreException implements Exception {
  /// Creates the exception.
  const FlowRestoreException(this.message);

  /// What did not match.
  final String message;

  @override
  String toString() => 'FlowRestoreException: $message';
}

/// Receives engine notifications, for analytics and logging. Override only
/// what you need. Exceptions thrown here are caught and ignored, so observer
/// code can never break a flow.
abstract class FlowObserver {
  /// Creates an observer.
  const FlowObserver();

  /// The flow entered [to]. [from] is null for the initial state.
  void onTransition(String? from, String to, FlowEvent event) {}

  /// [event] matched no transition in [state] and was ignored.
  void onUnhandled(String state, FlowEvent event) {}

  /// A submit of [state]'s form was rejected with [errors] (SPEC §3.10).
  void onFormInvalid(String state, Map<String, FieldError> errors) {}

  /// A service started.
  void onInvokeStart(String invokeId, JsonMap input) {}

  /// A service finished. Not called for results discarded after cancellation.
  void onInvokeEnd(String invokeId, {Object? output, FlowErrorInfo? error}) {}

  /// A guard or action threw, or the flow stopped with an error.
  void onError(FlowErrorInfo error) {}

  /// The flow reached a final state.
  void onDone(Object? output) {}
}

/// Runs one flow instance. Not thread-safe; use from one isolate.
final class FlowEngine {
  /// Creates an engine for [definition].
  ///
  /// Throws [FlowDefinitionException] if the definition references a guard,
  /// action or service that [registry] does not have, and [ArgumentError] if
  /// [registry] redefines a built-in action.
  FlowEngine(this.definition, {required this.registry, this.observer}) {
    for (final name in _builtinActions) {
      if (registry.actions.containsKey(name)) {
        throw ArgumentError.value(
            name, 'registry.actions', 'collides with a built-in action');
      }
    }
    final issues = [
      for (final state in definition._states.values)
        for (final (ref, kind) in state.refs)
          if (_isMissing(ref, kind))
            FlowIssue('unknown_${kind.name}', ref.path,
                '"${ref.name}" is not a registered ${kind.name}'),
    ];
    if (issues.isNotEmpty) {
      throw FlowDefinitionException(List.unmodifiable(issues));
    }
  }

  /// Rebuilds an engine from a [snapshot]. If the flow is active in a state
  /// with an `invoke`, the service starts again: services must tolerate
  /// being called twice.
  ///
  /// Throws [FlowRestoreException] if the snapshot is for another flow,
  /// another version, or a state the definition does not have.
  factory FlowEngine.restore(
    FlowDefinition definition,
    FlowSnapshot snapshot, {
    required FlowRegistry registry,
    FlowObserver? observer,
  }) {
    if (snapshot.flowId != definition.id ||
        snapshot.flowVersion != definition.version) {
      throw FlowRestoreException(
          'snapshot is for ${snapshot.flowId}@${snapshot.flowVersion}, '
          'definition is ${definition.id}@${definition.version}');
    }
    final state = snapshot.state;
    final known = definition._states.containsKey;
    if ((snapshot.status != FlowStatus.idle &&
            (state == null || !known(state))) ||
        !snapshot.history.every(known)) {
      throw const FlowRestoreException(
          'snapshot refers to a state the definition does not have');
    }
    final engine =
        FlowEngine(definition, registry: registry, observer: observer)
          .._status = snapshot.status
          .._state = state
          .._context = copyJson(snapshot.context) as JsonMap
          .._history = [...snapshot.history]
          .._output = snapshot.output
          .._error = snapshot.error
          .._formErrors = snapshot.formErrors;
    if (engine._status == FlowStatus.active && engine._node.invoke != null) {
      engine._startInvoke(engine._node, const FlowEvent._('sdflow.restore'));
    }
    return engine;
  }

  /// The definition this engine runs.
  final FlowDefinition definition;

  /// The registry names resolve against.
  final FlowRegistry registry;

  /// Receives notifications. May be null.
  final FlowObserver? observer;

  FlowStatus _status = FlowStatus.idle;
  String? _state;
  JsonMap _context = {};
  List<String> _history = [];
  Object? _output;
  FlowErrorInfo? _error;
  Map<String, FieldError> _formErrors = const {};

  final _queue = Queue<_Queued>();
  final _changes = StreamController<FlowSnapshot>.broadcast();
  final _waiters = <Completer<void>>[];
  bool _stepping = false;
  bool _disposed = false;
  int _alwaysCount = 0;
  int _pending = 0;
  int _invokeSeq = 0;
  _ActiveInvoke? _invoke;

  /// Enters the initial state. [input] is deep-merged over the definition's
  /// context.
  ///
  /// Throws [StateError] if already started or disposed, and [ArgumentError]
  /// if [input] is not JSON.
  void start({JsonMap input = const {}}) {
    _checkLive();
    if (_status != FlowStatus.idle) {
      throw StateError('The flow has already started.');
    }
    if (!isJson(input)) {
      throw ArgumentError.value(input, 'input', 'must be JSON');
    }
    _context = deepMerge(definition._context, input);
    _status = FlowStatus.active;
    _step(() {
      _enter(definition.initial, const FlowEvent._('sdflow.init'), from: null);
      return true;
    });
    _drain();
  }

  /// Sends [event]. Events are processed one at a time, in order; an event
  /// sent from inside an action is processed after the current one finishes.
  /// Once the flow is done or failed, events are ignored and reported to
  /// [FlowObserver.onUnhandled].
  ///
  /// Throws [StateError] before [start] or after [dispose], and
  /// [ArgumentError] for a reserved event name or non-JSON data.
  void send(FlowEvent event) {
    _checkLive();
    if (_status == FlowStatus.idle) {
      throw StateError('Call start() before send().');
    }
    if (event.type.startsWith(_reservedEventPrefix)) {
      throw ArgumentError.value(event.type, 'event.type', 'is reserved');
    }
    if (!isJson(event.data)) {
      throw ArgumentError.value(event.data, 'event.data', 'must be JSON');
    }
    _queue.add(_Queued(FlowEvent(event.type,
        data: copyJson(event.data, frozen: true) as JsonMap)));
    _drain();
  }

  /// Sends `BACK` (SPEC §5.6).
  void back() => send(const FlowEvent('BACK'));

  /// Whether [back] would move the flow.
  bool get canGoBack {
    if (_status != FlowStatus.active) return false;
    final node = _node;
    return node.on.containsKey('BACK') ||
        (node.allowBack && _history.isNotEmpty);
  }

  /// The current state of the flow.
  FlowSnapshot get snapshot => FlowSnapshot._(
        flowId: definition.id,
        flowVersion: definition.version,
        status: _status,
        state: _state,
        context: copyJson(_context, frozen: true) as JsonMap,
        history: List.unmodifiable(_history),
        output: _output,
        error: _error,
        meta: _state == null ? null : _node.meta,
        formErrors: _formErrors,
      );

  /// Emits a snapshot after every event that changed the flow.
  Stream<FlowSnapshot> get changes => _changes.stream;

  /// Completes when no event is queued and no service is in flight.
  Future<void> get settled {
    if (_disposed || _isIdle) return Future.value();
    final waiter = Completer<void>();
    _waiters.add(waiter);
    return waiter.future;
  }

  /// Cancels any running service and closes [changes]. The engine cannot be
  /// used afterwards.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _cancelInvoke();
    _queue.clear();
    unawaited(_changes.close());
    _releaseWaiters();
  }

  // ---------------------------------------------------------------- stepping

  _State get _node => definition._states[_state]!;

  bool get _isIdle => _pending == 0 && _queue.isEmpty && !_stepping;

  void _checkLive() {
    if (_disposed) throw StateError('The engine is disposed.');
  }

  /// Runs one macrostep and emits a snapshot if it changed the flow.
  void _step(bool Function() body) {
    _alwaysCount = 0;
    _stepping = true;
    bool changed;
    try {
      changed = body();
    } on _Halt {
      changed = true;
    } finally {
      _stepping = false;
    }
    if (changed && !_changes.isClosed) _changes.add(snapshot);
  }

  void _drain() {
    if (_stepping) return;
    while (_queue.isNotEmpty && !_disposed) {
      final queued = _queue.removeFirst();
      if (_status != FlowStatus.active) {
        if (queued.token == null) {
          _notify((o) => o.onUnhandled(_state ?? '', queued.event));
        }
        continue;
      }
      _step(() => _process(queued));
    }
    if (_isIdle) _releaseWaiters();
  }

  void _releaseWaiters() {
    for (final waiter in _waiters) {
      waiter.complete();
    }
    _waiters.clear();
  }

  bool _process(_Queued queued) {
    final node = _node;
    final event = queued.event;
    if (queued.token != null) return _processResult(node, queued);
    if (event.type == 'BACK' && !node.on.containsKey('BACK')) {
      return _processBack(node, event);
    }
    final form = node.form;
    final submitted = form != null && event.type == form.event;
    if (submitted && !_submit(node, form, event)) return true;
    final transition = _select(node.on[event.type] ?? const [], event);
    if (transition == null) {
      _notify((o) => o.onUnhandled(node.key, event));
      return submitted; // a valid submit saved its values
    }
    _take(node, transition, event);
    return true;
  }

  /// Checks a form submit (SPEC §3.10). Valid values are saved to context;
  /// invalid ones are recorded in [_formErrors]. Returns whether it was valid.
  bool _submit(_State node, FlowForm form, FlowEvent event) {
    final errors = form._validate(
        event.data,
        _scope(event),
        (condition, error) => _notify((o) => o.onError(FlowErrorInfo(
            'expression_failed',
            'rule at "${condition.path}" ${error.message}'))));
    _formErrors = errors;
    if (errors.isNotEmpty) {
      _notify((o) => o.onFormInvalid(node.key, errors));
      return false;
    }
    if (form._bind(event.data, _context) case final pointer?) {
      _fail(FlowErrorInfo(
          'assign_conflict', 'form cannot write context at "$pointer"'));
    }
    return true;
  }

  bool _processBack(_State node, FlowEvent event) {
    if (!node.allowBack || _history.isEmpty) {
      _notify((o) => o.onUnhandled(node.key, event));
      return false;
    }
    final previous = _history.removeLast();
    _exit(node, event);
    _enter(previous, event, from: node.key);
    return true;
  }

  bool _processResult(_State node, _Queued queued) {
    final active = _invoke;
    if (active == null || active.token != queued.token) return false;
    _invoke = null;
    final event = queued.event;
    final failure = event.error;
    final candidates =
        failure == null ? node.invoke!.onDone : node.invoke!.onError;
    if (failure != null && candidates.isEmpty) _fail(failure);
    final transition = _select(candidates, event);
    if (transition == null) {
      _notify((o) => o.onUnhandled(node.key, event));
      return false;
    }
    _take(node, transition, event);
    return true;
  }

  // ------------------------------------------------------------- transitions

  _Transition? _select(List<_Transition> candidates, FlowEvent event) {
    for (final t in candidates) {
      final passes = switch ((t.guard, t.condition)) {
        (final guard?, _) => _passes(guard, event),
        (_, final condition?) => _holds(condition, event),
        _ => true,
      };
      if (passes) return t;
    }
    return null;
  }

  bool _holds(_Condition condition, FlowEvent event) {
    try {
      return condition.test(_scope(event));
    } on _ExpressionError catch (error) {
      _notify((o) => o.onError(FlowErrorInfo('expression_failed',
          'guard at "${condition.path}" ${error.message}')));
      return false;
    }
  }

  bool _passes(_Ref guard, FlowEvent event) {
    try {
      return registry.guards[guard.name]!(
          GuardArgs._(_frozenContext, event, guard.params));
    } catch (error) {
      _notify((o) => o.onError(FlowErrorInfo(
          'guard_failed', 'guard "${guard.name}" threw: $error')));
      return false;
    }
  }

  void _take(_State node, _Transition t, FlowEvent event,
      {bool viaAlways = false}) {
    final target = t.target;
    if (target == null || (target == node.key && !t.reenter)) {
      _runActions(t.actions, event);
      _checkAlways(_node, event);
      return;
    }
    _exit(node, event);
    _runActions(t.actions, event);
    if (!viaAlways && node.recordHistory && target != node.key) {
      _history.add(node.key);
    }
    _enter(target, event, from: node.key);
  }

  void _exit(_State node, FlowEvent event) {
    _runActions(node.exit, event);
    _cancelInvoke();
  }

  void _enter(String key, FlowEvent event, {required String? from}) {
    final seen = _history.lastIndexOf(key);
    if (seen >= 0) _history = _history.sublist(0, seen);
    _state = key;
    _formErrors = const {};
    _notify((o) => o.onTransition(from, key, event));
    final node = _node;
    _runActions(node.entry, event);
    if (node.isFinal) {
      _status = FlowStatus.done;
      _output = copyJson(node.output?.read(_scope(event)), frozen: true);
      _notify((o) => o.onDone(_output));
      return;
    }
    if (_checkAlways(node, event)) return;
    if (node.invoke != null) _startInvoke(node, event);
  }

  bool _checkAlways(_State node, FlowEvent event) {
    if (node.always.isEmpty) return false;
    final transition = _select(node.always, event);
    if (transition == null) return false;
    if (++_alwaysCount > _maxAlwaysPerStep) {
      _fail(const FlowErrorInfo('always_loop',
          'more than $_maxAlwaysPerStep eventless transitions in one step'));
    }
    _take(node, transition, event, viaAlways: true);
    return true;
  }

  // ----------------------------------------------------------------- actions

  void _runActions(List<_Ref> refs, FlowEvent event) {
    for (final ref in refs) {
      final builtin = ref.builtin;
      if (builtin != null) {
        _apply(builtin, event);
        continue;
      }
      try {
        registry.actions[ref.name]!(
            ActionArgs._(_frozenContext, event, ref.params));
      } catch (error) {
        _notify((o) => o.onError(FlowErrorInfo(
            'action_failed', 'action "${ref.name}" threw: $error')));
      }
    }
  }

  void _apply(_Builtin b, FlowEvent event) {
    final bool ok;
    switch (b.op) {
      case 'assign':
        final value = b.from == null ? b.value : b.from!.read(_scope(event));
        ok = b.path.write(_context, copyJson(value));
      case 'increment':
        final current = b.path.read(_context) ?? 0;
        ok = current is num && b.path.write(_context, current + b.by);
      default:
        b.path.remove(_context);
        ok = true;
    }
    if (!ok) {
      _fail(FlowErrorInfo(
          'assign_conflict', '${b.op} cannot write context at "${b.path}"'));
    }
  }

  // ---------------------------------------------------------------- services

  void _startInvoke(_State node, FlowEvent event) {
    final invoke = node.invoke!;
    final scope = _scope(event);
    final input = copyJson({
      for (final e in invoke.input.entries) e.key: e.value.resolve(scope),
    }, frozen: true) as JsonMap;
    final active =
        _ActiveInvoke(++_invokeSeq, invoke.id, CancellationSignal._());
    _invoke = active;
    _pending++;
    _notify((o) => o.onInvokeStart(invoke.id, input));

    Future<Object?> result;
    try {
      result = registry
          .services[invoke.src.name]!(ServiceArgs._(input, active.signal));
    } catch (error) {
      result = Future.error(error);
    }
    unawaited(result.then(
      (output) => _complete(active, output, null),
      onError: (Object error) => _complete(active, null, _errorInfo(error)),
    ));
  }

  void _complete(_ActiveInvoke active, Object? output, FlowErrorInfo? error) {
    _pending--;
    if (!_disposed && !active.signal.isCancelled) {
      final failure = error ??
          (isJson(output)
              ? null
              : FlowErrorInfo('invalid_output',
                  'service "${active.id}" returned a value that is not JSON'));
      _notify((o) => o.onInvokeEnd(active.id,
          output: failure == null ? output : null, error: failure));
      _queue.add(_Queued(
        failure == null
            ? FlowEvent._('sdflow.done.${active.id}',
                output: copyJson(output, frozen: true))
            : FlowEvent._('sdflow.error.${active.id}', error: failure),
        active.token,
      ));
    }
    _drain();
  }

  void _cancelInvoke() {
    _invoke?.signal._cancel();
    _invoke = null;
  }

  static FlowErrorInfo _errorInfo(Object error) => error is FlowServiceException
      ? FlowErrorInfo(error.code, error.message,
          data: isJson(error.data) ? copyJson(error.data, frozen: true) : null)
      : FlowErrorInfo('unknown', '$error');

  // ----------------------------------------------------------------- helpers

  JsonMap get _frozenContext => copyJson(_context, frozen: true) as JsonMap;

  JsonMap _scope(FlowEvent event) =>
      {'context': _context, 'event': event._scope};

  Never _fail(FlowErrorInfo info) {
    _status = FlowStatus.error;
    _error = info;
    _cancelInvoke();
    _notify((o) => o.onError(info));
    throw const _Halt();
  }

  void _notify(void Function(FlowObserver o) call) {
    final o = observer;
    if (o == null) return;
    try {
      call(o);
    } catch (_) {
      // SPEC §4.5: observer failures must never break a flow.
    }
  }

  bool _isMissing(_Ref ref, _RefKind kind) => switch (kind) {
        _RefKind.guard => !registry.guards.containsKey(ref.name),
        _RefKind.action =>
          ref.builtin == null && !registry.actions.containsKey(ref.name),
        _RefKind.service => !registry.services.containsKey(ref.name),
      };
}

final class _Queued {
  _Queued(this.event, [this.token]);

  final FlowEvent event;

  /// Set for service results: the invoke they belong to.
  final int? token;
}

final class _ActiveInvoke {
  _ActiveInvoke(this.token, this.id, this.signal);

  final int token;
  final String id;
  final CancellationSignal signal;
}

/// Unwinds the current macrostep after [FlowEngine._fail].
final class _Halt implements Exception {
  const _Halt();
}
