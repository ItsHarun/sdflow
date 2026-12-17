## 0.5.0

- Delayed transitions: a state can have `after`, a map from a delay in milliseconds to
  transition(s), e.g. `"after": { "300000": "expired" }` (SPEC §3.12). Guards, internal
  transitions, `reenter` and timers on sections all work.
- Timers start when their state is entered and are cancelled when it is exited, so a
  timer never moves a flow from a state it already left. They fire in a fixed order and
  do not repeat (SPEC §5.8).
- `FlowSnapshot.timers` lists running timers as `FlowTimer(state, delay, due)`. Restore
  resumes each for the time it had left, so deadlines survive an app restart. Snapshots
  from 0.4 start their timers afresh.
- `FlowEngine` and `FlowEngine.restore` take an optional `now` clock, for tests.
  `settled` does not wait for timers.
- `flow.schema.json` covers `after`; 17 new conformance fixtures, which now run on a
  virtual clock (`{"advance": ms}` steps, `expect.timers`).

## 0.4.0

- Nested states: a state with `states` and `initial` is a compound state, a section of
  the flow (SPEC §3.11). Entering it enters its `initial` child.
- Events a step does not handle bubble up to the sections containing it, so a shared
  transition such as `CANCEL` is declared once. `always` transitions bubble the same way.
- Entering a `final` child takes the section's `onDone`, with the child's `output` at
  `/event/output`. Only a top-level final state ends the flow.
- `reenter` on a section restarts it at its `initial` child. `meta.history: false` and
  `meta.back: false` on a section apply to every state inside it.
- State keys are unique across the whole definition, so targets, `snapshot.state`,
  history and observer callbacks still use plain leaf keys. Flat 0.3 definitions and
  snapshots behave exactly as before.
- `FlowDefinition.pathOf(state)` and `parentOf(state)`; `stateKeys` now lists nested
  states too, parents first.
- New load code `duplicate_state` and warning `unhandled_done`. `invoke` and `form` are
  allowed on atomic states only, `initial` and `onDone` on compound states only.
- `flow.schema.json` covers nesting; 28 new conformance fixtures.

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
