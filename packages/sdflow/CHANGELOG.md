## 0.9.0

- Stores: JSON objects the app owns and flows share, such as a cart or a session (SPEC
  §5.9). Register them with `FlowRegistry(stores: {'cart': FlowStore({...})})`; several
  engines, and the app's own widgets, can share one `FlowStore`. `set` replaces its
  value and `changes` reports every change.
- Flows read a store through the new scope root `/store/<name>` (in `from`, `input` and
  `output`) and `var store.<name>...` in guards. They write one with the built-ins'
  new `store` param, only if it was registered writable. Construction reports a store
  the registry lacks as `unknown_store` and a write to a read-only store as
  `read_only_store`. Form rules can't read stores (`invalid_pointer`).
- When a store changes, every running flow that names it checks its `always`
  transitions again, so "an empty cart leaves checkout" holds whoever emptied the cart.
  A change from the app or another engine always emits a snapshot. A `set` made during
  a step waits until the step ends, and engines that keep changing a store back fail
  with `always_loop`. Restore checks them once too, since a store may have changed while
  the flow was saved. Stores are not in snapshots.
- **Breaking:** built-in actions reject params they don't know (`builtin_params`).
  0.8 ignored them, which is why an 0.8 app writes a store-writing `assign` into
  context: send such flows only to 0.9 apps (`sdflow validate --app` checks this).
- `FlowDefinition.stores` and `writtenStores` list the stores a flow names and writes.

## 0.8.0

- Subflows: an `invoke` can name another flow with `flow` instead of a service with
  `src` (SPEC §3.7). The subflow starts on the invoke's `input`, keeps its own context,
  and its `output` reaches `onDone` (or its error `onError`), the way a service result
  does. Subflows can run subflows.
- Pass the flows a flow may run to `FlowEngine(..., flows: [...])` and
  `FlowEngine.restore(..., flows: [...])`. Construction checks every flow reachable from
  the root: a missing one is `unknown_flow`, one that runs itself through any chain is
  `flow_cycle`, and each subflow's names are checked against the same registry.
- One flow for the app: `send`, `back`, `canGoBack`, `changes` and `settled` stay on the
  root engine. Events reach the deepest running flow first and bubble up through the
  invoking states; BACK goes back inside the subflow, then out of it (SPEC §5.2, §5.6).
  Leaving the invoking state stops the subflow and cancels its services and timers.
- `FlowSnapshot.child` holds the running subflow's snapshot, nested in `toJson`, so
  restore brings back the step the user was on inside it.
- `FlowObserver.child` gives each subflow its observer (by default the same one), and
  `onSubflowStart` / `onSubflowEnd` report its input and output.
- `FlowDefinition.flowOf` and `leafOf`, for renderers. New warning `unused_view` for a
  `meta.view` on a state that runs a subflow; `form` is not allowed there.
- 21 new conformance fixtures; fixtures take `flows`, and `expect.child` checks the
  subflow's snapshot. `flow.schema.json` covers `invoke.flow`.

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
