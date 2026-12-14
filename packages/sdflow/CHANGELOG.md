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
