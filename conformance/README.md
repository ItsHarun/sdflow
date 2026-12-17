# sdflow conformance suite

Language-neutral fixtures for the rules in [`SPEC.md`](../SPEC.md). Any implementation
(Dart, TypeScript, Kotlin, Swift, or a server-side validator) should pass all of them.

## Fixture format

```json
{
  "name": "human-readable rule under test",
  "spec": ["5.2"],
  "definition": { "...": "a flow definition (SPEC §3)" },
  "registry": { "guards": {}, "actions": [], "services": {} },
  "start": { "input": {} },
  "steps": [ { "send": { "type": "NEXT", "data": {} }, "expect": {} }, { "advance": 1000 } ],
  "expectIssues": [ { "code": "unknown_target", "path": "/states/a/on/NEXT/target" } ]
}
```

A fixture has **either** `steps` (runtime behaviour) **or** `expectIssues` (rejected at
parse time or at engine construction).

### Registry stubs

| Key | Shape | Meaning |
|---|---|---|
| `guards` | `{ "name": true \| false }` | Guard always returns that value |
| `actions` | `["name", ...]` | Registered no-op actions whose calls are recorded |
| `services` | `{ "name": { "resolve": json } \| { "reject": { "code": "..." } } }` | Completes with that output or `FlowServiceException` |

If `registry` is absent, the runner registers **every** name the definition references
(guards return `true`, services resolve `null`). If `registry` is present, only what it
lists is registered.

### Steps

The runner calls `start(input)`, waits for `settled`, then runs each step in order:
`send` an event, `"back": true` to call `back()`, or `"advance": ms` to move the clock
forward. A step may contain only `expect`, which asserts the current state without
acting. After acting, it waits for `settled` again before checking `expect`.

Fixtures run on a **virtual clock** that starts at 0 and moves only on `advance`. An
`advance` fires every delayed transition (SPEC §3.12) that falls due within it, in due
order, letting the flow settle after each. Service stubs complete without the clock
moving.

### Expect keys

All keys are optional and only listed keys are checked.

| Key | Checks |
|---|---|
| `state`, `status` | `snapshot.state`, `snapshot.status` name |
| `errorCode` | `snapshot.error.code` (null when there is no error) |
| `context`, `output` | Deep JSON equality |
| `history` | `snapshot.history`, in order |
| `canGoBack` | `engine.canGoBack` |
| `formErrors` | `snapshot.formErrors`: field name → `{code, message?}` (§3.10) |
| `timers` | `snapshot.timers` as `[{state, delay}]`, in firing order (§3.12); `due` is not compared |
| `actionsCalled` | Named actions called **during this step**, in order |
| `servicesCalled` | `[{ "src", "input" }]` called during this step (including start, for the first step) |

### `expectIssues`

Each listed `{code, path}` must appear in `FlowDefinitionException.issues`. Extra issues
are allowed, so a fixture tests one rule without breaking when unrelated checks are added.
