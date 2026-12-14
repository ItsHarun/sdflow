## 0.1.0-dev.2

- Add `FlowDefinition.metaOf(state)` so renderers can read any state's `meta`.

## 0.1.0-dev.1

- Engine: guarded transitions, eventless (`always`) transitions, entry/exit/transition
  actions, built-in `assign`/`unset`/`increment`, invoked services with cancellation,
  BACK with history and stack truncation, final output, snapshots and `restore`.
- Definition parser that reports every issue with a JSON Pointer path and a stable code.
- Language-neutral conformance suite (20 fixtures) and runner.
