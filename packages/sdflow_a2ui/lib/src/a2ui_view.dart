import 'package:a2ui_core/a2ui_core.dart';
import 'package:flutter/widgets.dart';
import 'package:a2ui_flutter/a2ui_flutter.dart';
import 'package:sdflow_flutter/sdflow_flutter.dart';

/// A [FlowViewBuilder] that draws each step from its `meta.a2ui` (SPEC §12).
///
/// Register it under `a2ui` and give steps `meta.view: "a2ui"`. [catalogs]
/// are the A2UI catalogs the screens may use, such as `basicCatalog()` from
/// `package:a2ui_flutter/basic_catalog.dart` or your own design system. A
/// screen without a `catalogId` uses the first one.
FlowViewBuilder a2uiView({required List<CatalogImplementation> catalogs}) {
  if (catalogs.isEmpty) {
    throw ArgumentError.value(catalogs, 'catalogs', 'must not be empty');
  }
  return (context, step) =>
      A2uiStepView(key: ValueKey(step.id), step: step, catalogs: catalogs);
}

/// One step drawn as an A2UI surface. Use [a2uiView] rather than this widget.
class A2uiStepView extends StatefulWidget {
  /// Creates the view for [step].
  const A2uiStepView({super.key, required this.step, required this.catalogs});

  /// The step to draw.
  final FlowStep step;

  /// The catalogs the screen may use.
  final List<CatalogImplementation> catalogs;

  @override
  State<A2uiStepView> createState() => _A2uiStepViewState();
}

class _A2uiStepViewState extends State<A2uiStepView> {
  late final MessageProcessor<ComponentImplementation> _processor =
      MessageProcessor(catalogs: widget.catalogs);
  final _subscriptions = <Subscription>[];
  SurfaceModel<ComponentImplementation>? _surface;
  String? _problem;

  FlowStep get _step => widget.step;

  @override
  void initState() {
    super.initState();
    final screen = _step.meta['a2ui'];
    if (screen is! Map<String, Object?> || screen['components'] is! List) {
      _problem = 'meta.a2ui must be an object with a "components" list.';
      return;
    }
    final errors = _processor.processMessagesWithErrors([
      {
        'version': '1.0',
        'createSurface': {
          'surfaceId': _step.id,
          'catalogId': screen['catalogId'] ?? widget.catalogs.first.id,
          'components': screen['components'],
          'dataModel': {...?screen['dataModel'] as Map<String, Object?>?},
        },
      },
    ]);
    _surface = _processor.model.getSurface(_step.id);
    if (errors.isNotEmpty || _surface == null) {
      _problem = errors.map((e) => e.error.message).join('\n');
      return;
    }
    _subscriptions
      ..add(_processor.model.onAction.subscribe(_onAction))
      ..add(_processor.model.onError.subscribe(_onError));
    _publish();
  }

  @override
  void didUpdateWidget(A2uiStepView oldWidget) {
    super.didUpdateWidget(oldWidget);
    _publish();
  }

  @override
  void dispose() {
    for (final s in _subscriptions) {
      s.unsubscribe();
    }
    _processor.dispose();
    super.dispose();
  }

  /// Writes the flow's state to `/sdflow` while this step is on top.
  void _publish() {
    final surface = _surface;
    if (surface == null || !_step.isCurrent) return;
    surface.dataModel.set('/sdflow', {
      'state': _step.state,
      'context': _step.context,
      'errors': {
        for (final MapEntry(:key, :value) in _step.formErrors.entries)
          key: value.toJson(),
      },
      'canGoBack': _step.canGoBack,
      'stores': {
        for (final name in _step.definition.stores) name: _step.store(name),
      },
    });
  }

  void _onAction(A2uiRendererAction action) {
    // BACK needs no special case: it is the flow's reserved event (§5.6).
    if (_step.isCurrent) _step.send(action.name, action.context);
  }

  void _onError(A2uiRendererError error) {
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: FlutterError('A2UI ${error.code}: ${error.message}'),
        library: 'sdflow_a2ui',
        context: ErrorDescription('in the A2UI screen of state "${_step.id}"'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final surface = _surface;
    if (_problem != null || surface == null) {
      return ErrorWidget(
        FlutterError(
          'The A2UI screen of state "${_step.id}" cannot be drawn.\n'
          '$_problem',
        ),
      );
    }
    return A2uiSurface(surface: surface);
  }
}
