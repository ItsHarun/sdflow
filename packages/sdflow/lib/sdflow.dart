/// Run server-driven, multi-step user workflows defined as JSON.
///
/// Parse a definition with [FlowDefinition.parse], register the guards,
/// actions and services it names in a [FlowRegistry], then drive a
/// [FlowEngine] with [FlowEvent]s. The format and behaviour are specified in
/// `SPEC.md` at the repository root.
library;

export 'src/flow.dart';
export 'src/json.dart' show JsonMap;
