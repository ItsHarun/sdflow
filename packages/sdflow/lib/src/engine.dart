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
  ///
  /// [now] reads the current time for delayed transitions (SPEC §3.12). Tests
  /// can pass a fake clock; the default is the system clock in UTC.
  FlowEngine(this.definition,
      {required this.registry,
      this.observer,
      DateTime Function() now = _utcNow})
      : _now = now {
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
    DateTime Function() now = _utcNow,
  }) {
    if (snapshot.flowId != definition.id ||
        snapshot.flowVersion != definition.version) {
      throw FlowRestoreException(
          'snapshot is for ${snapshot.flowId}@${snapshot.flowVersion}, '
          'definition is ${definition.id}@${definition.version}');
    }
    final state = snapshot.state;
    bool known(String key) =>
        definition._states[key]?.initial == null &&
        definition._states.containsKey(key);
    if ((snapshot.status != FlowStatus.idle &&
            (state == null || !known(state))) ||
        !snapshot.history.every(known)) {
      throw const FlowRestoreException(
          'snapshot refers to a state the definition does not have');
    }
    final engine =
        FlowEngine(definition, registry: registry, observer: observer, now: now)
          .._status = snapshot.status
          .._state = state
          .._context = copyJson(snapshot.context) as JsonMap
          .._history = [...snapshot.history]
          .._output = snapshot.output
          .._error = snapshot.error
          .._formErrors = snapshot.formErrors;
    if (engine._status == FlowStatus.active) {
      engine._restoreTimers(snapshot);
      if (engine._node.invoke != null) {
        engine._startInvoke(engine._node, const FlowEvent._('sdflow.restore'));
      }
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

  final DateTime Function() _now;
  final _timers = <_Delay>[];
  int _timerSeq = 0;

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
      final leaf = definition._leafOf(definition.initial);
      _enter([
        for (final k in definition._lineage(leaf).toList().reversed)
          definition._states[k]!,
      ], const FlowEvent._('sdflow.init'), from: null);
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
    return _handles('BACK') || (_node.allowBack && _history.isNotEmpty);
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
        timers: List.unmodifiable([
          for (final t in _timers)
            if (!t.fired) FlowTimer(t.state, t.delay, t.due),
        ]),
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
    _cancelTimers();
    _queue.clear();
    unawaited(_changes.close());
    _releaseWaiters();
  }

  // ---------------------------------------------------------------- stepping

  /// The active leaf.
  _State get _node => definition._states[_state]!;

  /// The active leaf and the compound states containing it, innermost first.
  Iterable<_State> get _active =>
      definition._lineage(_state!).map((k) => definition._states[k]!);

  bool _handles(String type) => _active.any((s) => s.on.containsKey(type));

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
        if (queued.token == null && queued.timer == null) {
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
    if (queued.timer case final timer?) return _processTimer(timer);
    if (queued.token != null) return _processResult(node, queued);
    if (event.type == 'BACK' && !_handles('BACK')) {
      return _processBack(node, event);
    }
    final form = node.form;
    final submitted = form != null && event.type == form.event;
    if (submitted && !_submit(node, form, event)) return true;
    // Events bubble from the leaf up through its compound states (SPEC §5.2).
    for (final source in _active) {
      final transition = _select(source.on[event.type] ?? const [], event);
      if (transition != null) {
        _take(source, transition, event);
        return true;
      }
    }
    _notify((o) => o.onUnhandled(node.key, event));
    return submitted; // a valid submit saved its values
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
    _move(node, previous, const [], event, record: false);
    return true;
  }

  /// A delayed transition is due (SPEC §5.8).
  bool _processTimer(_Delay timer) {
    if (timer.cancelled) return false; // its state was exited meanwhile
    _timers.remove(timer);
    final source = definition._states[timer.state]!;
    final event = _timerEvent(timer);
    final transition = _select(source.after[timer.delay]!, event);
    if (transition == null) {
      _notify((o) => o.onUnhandled(_node.key, event));
    } else {
      _take(source, transition, event);
    }
    return true; // the timer left the snapshot either way
  }

  static FlowEvent _timerEvent(_Delay t) =>
      FlowEvent._('sdflow.after.${t.delay}.${t.state}');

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

  void _take(_State source, _Transition t, FlowEvent event,
      {bool viaAlways = false}) {
    final target = t.target;
    if (target == null || (target == source.key && !t.reenter)) {
      _runActions(t.actions, event);
      _checkAlways(event);
      return;
    }
    _move(source, target, t.actions, event,
        record: !viaAlways, reenter: t.reenter);
  }

  /// Leaves the states below the transition's domain, runs [actions], and
  /// enters the path down to [target] and its initial children (SPEC §5.2).
  void _move(_State source, String target, List<_Ref> actions, FlowEvent event,
      {required bool record, bool reenter = false}) {
    final states = definition._states;
    final targetLine = definition._lineage(target).toList();
    // The deepest state that stays active: the source itself when the target
    // is inside it, else the deepest compound state containing both.
    final String? domain;
    if (!reenter && targetLine.contains(source.key)) {
      domain = source.key;
    } else {
      final sourceAncestors = definition._lineage(source.key).skip(1).toSet();
      domain = targetLine.skip(1).where(sourceAncestors.contains).firstOrNull;
    }

    final leaving = _node;
    for (final s in _active.takeWhile((s) => s.key != domain)) {
      _runActions(s.exit, event);
      if (s.invoke != null) _cancelInvoke();
      _cancelTimers(s.key);
    }
    _runActions(actions, event);
    final leaf = definition._leafOf(target);
    if (record && leaving.recordHistory && leaf != leaving.key) {
      _history.add(leaving.key);
    }
    final entering = [
      ...targetLine.takeWhile((k) => k != domain).toList().reversed,
      ...definition
          ._lineage(leaf)
          .takeWhile((k) => k != target)
          .toList()
          .reversed,
    ];
    _enter(entering.map((k) => states[k]!).toList(), event, from: leaving.key);
  }

  /// Enters [path], outermost first; its last element is a leaf.
  void _enter(List<_State> path, FlowEvent event, {required String? from}) {
    final node = path.last;
    final key = node.key;
    final seen = _history.lastIndexOf(key);
    if (seen >= 0) _history = _history.sublist(0, seen);
    _state = key;
    _formErrors = const {};
    _notify((o) => o.onTransition(from, key, event));
    for (final s in path) {
      _runActions(s.entry, event);
    }
    for (final s in path) {
      for (final delay in s.after.keys) {
        _schedule(s.key, delay, _now().add(Duration(milliseconds: delay)));
      }
    }
    if (node.isFinal) {
      final output = copyJson(node.output?.read(_scope(event)), frozen: true);
      final parent = node.parent;
      if (parent == null) {
        _status = FlowStatus.done;
        _output = output;
        _notify((o) => o.onDone(_output));
        return;
      }
      // A section is done (SPEC §5.4): its onDone is an eventless transition.
      final section = definition._states[parent]!;
      final done = FlowEvent._('sdflow.done.state.$parent', output: output);
      final transition = _select(section.onDone, done);
      if (transition != null) {
        _countEventless();
        _take(section, transition, done, viaAlways: true);
        return;
      }
      _checkAlways(event);
      return;
    }
    if (_checkAlways(event)) return;
    if (node.invoke != null) _startInvoke(node, event);
  }

  /// Takes the first passing `always` transition, leaf first (SPEC §5.4).
  bool _checkAlways(FlowEvent event) {
    for (final source in _active) {
      if (source.always.isEmpty) continue;
      final transition = _select(source.always, event);
      if (transition == null) continue;
      _countEventless();
      _take(source, transition, event, viaAlways: true);
      return true;
    }
    return false;
  }

  void _countEventless() {
    if (++_alwaysCount > _maxAlwaysPerStep) {
      _fail(const FlowErrorInfo('always_loop',
          'more than $_maxAlwaysPerStep eventless transitions in one step'));
    }
  }

  // ------------------------------------------------------------------ timers

  void _schedule(String state, int delay, DateTime due) {
    final timer = _Delay(state, delay, due.toUtc(), ++_timerSeq);
    final wait = due.difference(_now());
    timer.timer = Timer(wait.isNegative ? Duration.zero : wait, () {
      if (_disposed || timer.cancelled) return;
      timer.fired = true;
      _queue.add(_Queued(_timerEvent(timer), timer: timer));
      _drain();
    });
    _timers
      ..add(timer)
      ..sort((a, b) {
        final byDue = a.due.compareTo(b.due);
        return byDue != 0 ? byDue : a.seq.compareTo(b.seq);
      });
  }

  /// Cancels the timers of [state], or every timer.
  void _cancelTimers([String? state]) {
    _timers.removeWhere((t) {
      if (state != null && t.state != state) return false;
      t
        ..cancelled = true
        ..timer?.cancel();
      return true;
    });
  }

  /// Resumes a snapshot's timers at their due times, or starts the active
  /// states' timers afresh for a snapshot written before timers were saved.
  void _restoreTimers(FlowSnapshot snapshot) {
    final active = {for (final s in _active) s.key: s};
    if (!snapshot._hasTimers) {
      for (final s in active.values.toList().reversed) {
        for (final delay in s.after.keys) {
          _schedule(s.key, delay, _now().add(Duration(milliseconds: delay)));
        }
      }
      return;
    }
    for (final t in snapshot.timers) {
      if (active[t.state]?.after.containsKey(t.delay) != true) {
        throw FlowRestoreException(
            'snapshot has a timer for "${t.state}" that the definition '
            'does not have in the active states');
      }
      _schedule(t.state, t.delay, t.due);
    }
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
        token: active.token,
        failure == null
            ? FlowEvent._('sdflow.done.${active.id}',
                output: copyJson(output, frozen: true))
            : FlowEvent._('sdflow.error.${active.id}', error: failure),
      ));
    }
    _drain();
  }

  void _cancelInvoke() {
    _invoke?.signal._cancel();
    _invoke = null;
  }

  static DateTime _utcNow() => DateTime.now().toUtc();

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
    _cancelTimers();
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
  _Queued(this.event, {this.token, this.timer});

  final FlowEvent event;

  /// Set for service results: the invoke they belong to.
  final int? token;

  /// Set for delayed transitions: the timer that fired.
  final _Delay? timer;
}

/// One running delayed transition (SPEC §3.12).
final class _Delay {
  _Delay(this.state, this.delay, this.due, this.seq);

  final String state;
  final int delay;
  final DateTime due;

  /// Start order, to break ties between timers due at the same time.
  final int seq;
  Timer? timer;

  /// Due and queued, not yet processed.
  bool fired = false;

  /// Its state was exited; a queued event for it is discarded.
  bool cancelled = false;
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
