## 0.2.0

- Guard expressions: a guard can be a strict subset of [JSONLogic](https://jsonlogic.com)
  instead of a registered name, e.g. `{"<": [{"var": "context.age"}, 18]}`. Operators:
  `var`, `missing`, `==`, `!=`, `<`, `<=`, `>`, `>=`, `and`, `or`, `!`, `in` (SPEC §3.9).
- Expressions are checked at load. New validation codes: `unknown_operator`,
  `invalid_arity`, `type_mismatch` and `expression_too_large`.
- A type mismatch at runtime makes the guard false and reports `expression_failed`.
- `flow.schema.json`: a JSON Schema (2020-12) for definitions, checked in CI against
  every conformance fixture.

## 0.1.0

Initial release.

- Engine: guarded transitions, eventless (`always`) transitions, entry/exit/transition
  actions, built-in `assign`/`unset`/`increment` over JSON Pointer, invoked services with
  cancellation, BACK with history and stack truncation, final output.
- Snapshots as plain JSON, with `FlowEngine.restore` to resume.
- `FlowDefinition.parse` reports every issue with a JSON Pointer path and a stable code;
  registry names are checked when the engine is built.
- `FlowDefinition.metaOf(state)` for renderers.
- Language-neutral conformance suite and runner.
