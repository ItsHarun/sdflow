import 'package:flutter/widgets.dart';
import 'package:sdflow/sdflow.dart';

/// What one step's view sees and can do.
///
/// A step is bound to the state its page renders ([state]), which is the
/// current state unless the page is lower in the stack (visible only during a
/// back swipe). A step of a subflow (SPEC §3.7) reads its own flow's
/// [definition] and [snapshot]; [flowPath] names the invoking states above it.
@immutable
final class FlowStep {
  /// Creates a step for [state] of [engine], as of [snapshot]. For a step of
  /// a subflow, pass that flow's [definition] and snapshot, and the
  /// invoking states above it as [flowPath].
  const FlowStep(this.engine, this.state, this.snapshot,
      {this.flowPath = const [], FlowDefinition? definition})
      : _definition = definition;

  /// The step of the nearest enclosing flow page.
  ///
  /// Throws a [FlutterError] if [context] is not inside a `FlowNavigator`.
  static FlowStep of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<_FlowStepScope>();
    if (scope == null) {
      throw FlutterError(
          'FlowStep.of() called with a context that is not inside a '
          'FlowNavigator page.');
    }
    return scope.step;
  }

  /// The engine running the flow.
  final FlowEngine engine;

  /// The state this page renders.
  final String state;

  /// The latest snapshot of the flow [state] belongs to: the root flow's, or
  /// a subflow's (an entry of [FlowSnapshot.child]).
  final FlowSnapshot snapshot;

  /// The invoking states above this step, outermost first. Empty for a step
  /// of the root flow.
  final List<String> flowPath;

  final FlowDefinition? _definition;

  /// The definition [state] belongs to.
  FlowDefinition get definition => _definition ?? engine.definition;

  /// Names the step uniquely across every flow in the page stack:
  /// [flowPath] and [state] joined by `/`, such as `address/pick`.
  String get id => [...flowPath, state].join('/');

  /// Whether [state] is the flow's current state.
  bool get isCurrent =>
      snapshot.state == state && snapshot.flowId == definition.id;

  /// The current context of the flow [state] belongs to.
  JsonMap get context => snapshot.context;

  /// The `meta` of [state].
  JsonMap get meta => definition.metaOf(state);

  /// [state] and the sections (compound states) it is in, outermost first
  /// (SPEC §3.11). Read a section's meta with
  /// `definition.metaOf(path.first)`, e.g. for a stepper.
  List<String> get path => definition.pathOf(state);

  /// The `form` of [state] (SPEC §3.10), or null if it has none. Use
  /// [FlowForm.validate] to show errors while the user types.
  FlowForm? get form => definition.formOf(state);

  /// Values to prefill [form]'s fields with: the current context value of
  /// each bound field. So after BACK, a form shows what was entered before.
  JsonMap get initialValues => form?.initialValues(context) ?? const {};

  /// Why the last submit of [form] was rejected, by field name (`""` for
  /// form-wide rules). Empty unless [state] is current.
  Map<String, FieldError> get formErrors =>
      isCurrent ? snapshot.formErrors : const {};

  /// The running delayed transitions (SPEC §3.12) of [state] and of the
  /// sections it is in, soonest first. Empty unless [state] is current. Use
  /// [FlowTimer.due] to draw a countdown such as "Resend in 0:24".
  List<FlowTimer> get timers {
    if (!isCurrent) return const [];
    final path = this.path;
    return [
      for (final t in snapshot.timers)
        if (path.contains(t.state)) t
    ];
  }

  /// Whether [back] would move the flow.
  bool get canGoBack => engine.canGoBack;

  /// The current value of the store [name] (SPEC §5.9), or null if the
  /// engine's registry has none. A flow that names the store sends a new
  /// snapshot whenever it changes, so a view reading it here redraws.
  JsonMap? store(String name) => engine.registry.stores[name]?.value;

  /// Sends an event to the flow.
  void send(String type, [JsonMap data = const {}]) =>
      engine.send(FlowEvent(type, data: data));

  /// Sends `BACK` to the flow.
  void back() => engine.back();

  @override
  bool operator ==(Object other) =>
      other is FlowStep &&
      other.engine == engine &&
      other.id == id &&
      identical(other.snapshot, snapshot);

  @override
  int get hashCode => Object.hash(engine, id, snapshot);
}

/// Provides a [FlowStep] to a page's subtree.
final class FlowStepScope extends StatelessWidget {
  /// Makes [step] available to [child] through [FlowStep.of].
  const FlowStepScope({super.key, required this.step, required this.child});

  /// The step to provide.
  final FlowStep step;

  /// The page content.
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      _FlowStepScope(step: step, child: child);
}

final class _FlowStepScope extends InheritedWidget {
  const _FlowStepScope({required this.step, required super.child});

  final FlowStep step;

  @override
  bool updateShouldNotify(_FlowStepScope oldWidget) => step != oldWidget.step;
}
