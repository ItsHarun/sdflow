import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:sdflow/sdflow.dart';

import 'flow_step.dart';

/// Builds the widget for one step.
typedef FlowViewBuilder = Widget Function(BuildContext context, FlowStep step);

/// Builds the [Page] that hosts one step. Pass every field of [config] through
/// to the page, or navigation will not stay in sync with the flow.
typedef FlowPageBuilder = Page<void> Function(FlowPageConfig config);

/// Everything a [FlowPageBuilder] must put on its [Page].
@immutable
final class FlowPageConfig {
  /// Creates a page configuration.
  const FlowPageConfig({
    required this.key,
    required this.name,
    required this.canPop,
    required this.step,
    required this.child,
  });

  /// Identifies the page across rebuilds. Derived from [FlowStep.id].
  final LocalKey key;

  /// The step's [FlowStep.id], as the route name.
  final String name;

  /// Whether the user may pop this page. Mirrors [FlowEngine.canGoBack] for
  /// the top page.
  final bool canPop;

  /// The step the page renders.
  final FlowStep step;

  /// The page content.
  final Widget child;
}

/// Renders a running flow as a stack of pages: one per entry in the flow's
/// history plus the current state (SPEC §11). While a state runs a subflow
/// (SPEC §3.7), the subflow's pages take that state's place.
///
/// Back navigation (iOS swipe, AppBar back button, `Navigator.maybePop`,
/// Android system back) calls [FlowEngine.back]; the page stack is rebuilt
/// from the engine's new snapshot.
///
/// The widget neither starts nor disposes [engine].
class FlowNavigator extends StatefulWidget {
  /// Creates a navigator for an already started [engine].
  const FlowNavigator({
    super.key,
    required this.engine,
    required this.views,
    this.fallback,
    this.pageBuilder,
    this.onDone,
    this.onError,
  });

  /// The running flow.
  final FlowEngine engine;

  /// View builders by `meta.view` name.
  final Map<String, FlowViewBuilder> views;

  /// Used for a state without `meta.view`, or whose view is not in [views].
  /// Defaults to an [ErrorWidget] naming the state and view.
  final FlowViewBuilder? fallback;

  /// Builds each page, so steps use your app's design system.
  ///
  /// Pass `MaterialPage` or `CupertinoPage` (from whichever package your app
  /// uses) for native transitions and the iOS back swipe. Defaults to a plain
  /// slide page that depends on no design system and has no back swipe.
  final FlowPageBuilder? pageBuilder;

  /// Called once when the flow reaches a final state.
  final void Function(Object? output)? onDone;

  /// Called once when the flow stops with an error.
  final void Function(FlowErrorInfo error)? onError;

  @override
  State<FlowNavigator> createState() => _FlowNavigatorState();
}

class _FlowNavigatorState extends State<FlowNavigator> {
  final _navigatorKey = GlobalKey<NavigatorState>();
  StreamSubscription<FlowSnapshot>? _subscription;
  FlowStatus? _reportedStatus;
  List<FlowStep>? _steps;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(FlowNavigator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.engine != widget.engine) {
      unawaited(_subscription?.cancel());
      _reportedStatus = null;
      _steps = null;
      _listen();
    }
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    super.dispose();
  }

  void _listen() {
    _subscription = widget.engine.changes.listen((_) => setState(() {}));
  }

  /// Calls [FlowNavigator.onDone] / [FlowNavigator.onError] once per outcome.
  /// Runs after the frame, so hosts may navigate from these callbacks.
  void _reportOutcome(FlowSnapshot snapshot) {
    if (snapshot.status == _reportedStatus) return;
    switch (snapshot.status) {
      case FlowStatus.done:
        _reportedStatus = snapshot.status;
        widget.onDone?.call(snapshot.output);
      case FlowStatus.error:
        _reportedStatus = snapshot.status;
        widget.onError?.call(snapshot.error!);
      case FlowStatus.idle || FlowStatus.active:
        break;
    }
  }

  void _onDidRemovePage(Page<Object?> page) {
    // A user pop of the top page (SPEC §11.2 rule 3): let the engine decide
    // where back goes, then rebuild from its snapshot. Some Flutter versions
    // (seen on 3.32 and 3.35) also call this, during build, for pages this
    // widget removed after the engine moved (e.g. a view calling step.back());
    // those need nothing.
    if (page.name != _currentId(widget.engine.snapshot)) return;
    widget.engine.back();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final engine = widget.engine;
    final snapshot = engine.snapshot;
    assert(snapshot.status != FlowStatus.idle,
        'Call engine.start() before building a FlowNavigator.');
    WidgetsBinding.instance
        .addPostFrameCallback((_) => mounted ? _reportOutcome(snapshot) : null);

    final current = snapshot.state;
    final List<FlowStep> steps;
    if (_steps != null &&
        snapshot.status != FlowStatus.active &&
        (current == null ||
            engine.definition.metaOf(current)['view'] == null)) {
      // The flow ended in a state with nothing to show: keep the last pages
      // until the host reacts to onDone / onError (SPEC §11.2 rule 7).
      steps = [
        for (final s in _steps!)
          s.flowPath.isEmpty ? FlowStep(engine, s.state, snapshot) : s,
      ];
    } else if (current == null) {
      return const SizedBox.shrink();
    } else {
      steps = _stepsOf(engine, snapshot);
    }
    _steps = steps;
    final pageBuilder = widget.pageBuilder ?? _FlowPage.new;
    return NavigatorPopHandler(
      onPopWithResult: (_) => _navigatorKey.currentState?.maybePop(),
      child: Navigator(
        key: _navigatorKey,
        onDidRemovePage: _onDidRemovePage,
        pages: [
          for (final step in steps)
            pageBuilder(_config(step, isTop: identical(step, steps.last))),
        ],
      ),
    );
  }

  /// One step per page: each flow's history, then its current state or, if
  /// that state runs a subflow, the subflow's steps (SPEC §11.2).
  static List<FlowStep> _stepsOf(FlowEngine engine, FlowSnapshot root) {
    final steps = <FlowStep>[];
    var snapshot = root;
    var definition = engine.definition;
    var flowPath = const <String>[];
    while (true) {
      for (final state in snapshot.history) {
        // BACK into a finished subflow starts it afresh (SPEC §5.6): show
        // its first step, with this flow's snapshot until BACK enters it.
        var (s, d, p) = (state, definition, flowPath);
        for (var id = d.flowOf(s); id != null; id = d.flowOf(s)) {
          p = [...p, s];
          d = engine.flows[id]!;
          s = d.leafOf(d.initial);
        }
        steps.add(FlowStep(engine, s, snapshot, flowPath: p, definition: d));
      }
      final child = snapshot.child;
      if (child == null) {
        return steps
          ..add(FlowStep(engine, snapshot.state!, snapshot,
              flowPath: flowPath, definition: definition));
      }
      flowPath = [...flowPath, snapshot.state!];
      definition = engine.flows[child.flowId]!;
      snapshot = child;
    }
  }

  /// The [FlowStep.id] of the step the user is on.
  static String? _currentId(FlowSnapshot snapshot) {
    final path = <String>[];
    for (FlowSnapshot? s = snapshot; s != null; s = s.child) {
      if (s.state case final state?) path.add(state);
    }
    return path.isEmpty ? null : path.join('/');
  }

  FlowPageConfig _config(FlowStep step, {required bool isTop}) =>
      FlowPageConfig(
        key: ValueKey<String>('sdflow:${step.id}'),
        name: step.id,
        canPop: !isTop || step.canGoBack,
        step: step,
        child: FlowStepScope(
          step: step,
          child: Builder(builder: (context) => _view(context, step)),
        ),
      );

  Widget _view(BuildContext context, FlowStep step) {
    final view = step.meta['view'];
    final builder = (view is String ? widget.views[view] : null) ??
        widget.fallback ??
        (_, __) => ErrorWidget(FlutterError(view == null
            ? 'State "${step.id}" has no meta.view and FlowNavigator has '
                'no fallback.'
            : 'No view registered for "$view" (state "${step.id}").'));
    return builder(context, step);
  }
}

/// The default page: a slide-in route built from widgets only, so the binding
/// works the same under flutter/material, material_ui, cupertino_ui or none.
final class _FlowPage extends Page<void> {
  _FlowPage(FlowPageConfig config)
      : child = config.child,
        super(key: config.key, name: config.name, canPop: config.canPop);

  final Widget child;

  static final _slide = Tween(begin: const Offset(1, 0), end: Offset.zero)
      .chain(CurveTween(curve: Curves.easeOutCubic));

  @override
  Route<void> createRoute(BuildContext context) {
    late final PageRouteBuilder<void> route;
    return route = PageRouteBuilder<void>(
      settings: this,
      // Read the route's current page, not this one: the Navigator swaps in a
      // new page with the same key on every snapshot, and the view must
      // rebuild from it (SPEC §11.2 rule 5).
      pageBuilder: (_, __, ___) => (route.settings as _FlowPage).child,
      transitionsBuilder: (_, animation, __, child) =>
          SlideTransition(position: animation.drive(_slide), child: child),
    );
  }
}
