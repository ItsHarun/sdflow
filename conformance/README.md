# sdflow conformance suite

Language-neutral fixtures for the rules in [`SPEC.md`](../SPEC.md). Any implementation
(Dart, TypeScript, Kotlin, Swift, or a server-side validator) should pass all of them.

## Fixture format

```json
{
  "name": "human-readable rule under test",
  "spec": ["5.2"],
  "definition": { "...": "a flow definition (SPEC §3)" },
  "flows": [ { "...": "definitions it may run as subflows (SPEC §3.7)" } ],
  "stores": { "cart": { "value": {} }, "session": { "value": {}, "writable": false } },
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

`flows` is optional: the definitions passed to the engine as `flows`, for `invoke.flow`.

`stores` is optional: the stores (SPEC §5.9) by name, each `{"value": {...}}` and
`"writable": false` for a read-only one. Without it, every store the definition and its
`flows` name is registered writable and empty `{}`. Stores go into the registry whether or
not `registry` is present.

If `registry` is absent, the runner registers **every** name the definition and its `flows` reference
(guards return `true`, services resolve `null`). If `registry` is present, only what it
lists is registered.

### Steps

The runner calls `start(input)`, waits for `settled`, then runs each step in order:
`send` an event, `"back": true` to call `back()`, `"advance": ms` to move the clock
forward, or `"setStore": {"cart": {...}}` to replace stores' values, as the app's
`FlowStore.set` does. A step may contain only `expect`, which asserts the current state without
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
| `stores` | Each store it names: deep JSON equality with the store's value (SPEC §5.9) |
| `servicesCalled` | `[{ "src", "input" }]` called during this step (including start, for the first step), in any flow |
| `child` | The running subflow's snapshot (SPEC §3.7): an object of the snapshot keys above (`state`, `status`, `errorCode`, `context`, `output`, `history`, `formErrors`, `timers`, `child`), checked the same way, or `null` for no subflow |

### `expectIssues`

Each listed `{code, path}` must appear in `FlowDefinitionException.issues`. Extra issues
are allowed, so a fixture tests one rule without breaking when unrelated checks are added.
