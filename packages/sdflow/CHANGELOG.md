## 0.3.0

- Forms: a state can have a `form` whose fields the engine checks when its event
  (default `SUBMIT`) arrives (SPEC §3.10). Field keywords follow JSON Schema: `type`
  (`string`, `number`, `integer`, `boolean`), `required`, `minLength`, `maxLength`,
  `pattern`, `minimum`, `maximum`, `enum`, `const`, plus `title`, `description`,
  `messages` and `bind`. `rules` add cross-field checks as guard expressions.
- An invalid submit does not transition. `FlowSnapshot.formErrors` holds one
  `FieldError(code, message)` per field and `FlowObserver.onFormInvalid` is called.
- A valid submit saves each bound field into context before transitions are chosen, so
  guards can read it with no `assign`. An empty optional field removes its value.
- `FlowDefinition.formOf(state)` returns a `FlowForm` with its fields,
  `initialValues(context)` for prefill, and `validate(values)` for live checks.
- New load codes `invalid_pattern` and warning `unhandled_form_event`. Snapshots without
  `formErrors` (from 0.2) still restore.
- `flow.schema.json` covers forms; 21 new conformance fixtures.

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
