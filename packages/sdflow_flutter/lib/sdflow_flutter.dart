/// Flutter binding for sdflow: render each step of a server-driven flow from a
/// view registry, with back navigation kept in sync with the flow.
///
/// Start a [FlowEngine], then build a [FlowNavigator] with a `views` map keyed
/// by each state's `meta.view`. Views read [FlowStep.of] and call
/// [FlowStep.send] to move the flow.
library;

export 'package:sdflow/sdflow.dart';

export 'src/flow_navigator.dart';
export 'src/flow_step.dart';
