# RFC 0007: Subflows (sdflow 0.8.0)

- **Status:** Accepted, shipped in 0.8.0. SPEC §3.7, §5.2, §5.5 and §5.6 are normative; [Changes while building](#changes-while-building) lists where it differs from this proposal.
- **Target:** `sdflow` 0.8.0 (engine and SPEC), `sdflow_flutter` and `sdflow_a2ui` (page
  keys), `sdflow_cli` (validate, simulate, graph). Format stays `"sdflow": 1`: the
  change is additive, and an older engine rejects the new key at parse time.

## Problem

A flow can't use another flow. Real apps are made of journeys that share parts:

- Checkout needs "add an address", and so do the profile and the first order.
- Sign-in sits in front of checkout, saved cards, and order history.
- Payment, with its 3-D Secure step and retry, is the same wherever money is taken.

Today there are three ways to share a part, and each one breaks something:

1. **Copy its states into every flow.** State keys must be unique in a definition
   (SPEC §3.3), so every copy is renamed, and a fix to "add address" has to land in each
   copy. The team that owns addresses can't own their flow.
2. **A nested state** (§3.11) groups states, but inside one definition. Same problem.
3. **A service that runs a second engine.** It works, but the app now has two back stacks,
   the child doesn't survive a restart, the CLI can't see it, and every app writes the
   same glue.

### Where this sits in the bigger goal

The aim of sdflow is native server-driven UI: the server composes journeys and screens
out of components the app ships, and changes them without a release. Today:

| Need | Today | Next |
|---|---|---|
| Steps, branching, API calls, back, restore | ✅ engine | |
| Screens from the server, drawn with your own native components | ✅ `sdflow_a2ui` with your catalog | |
| Real-time updates (push, sockets) | ✅ the app calls `engine.send` | |
| Opening at any step (deep links) | ✅ `start(input:)` and an `always` router as the initial state | |
| Checking a flow against each app version | ✅ `sdflow validate --app` | |
| **One flow using another** | ❌ | **this RFC** |
| State that outlives a flow (cart, session) | ❌ | a later RFC |
| An app shell: tabs, several stacks at once | ❌ (no parallel states) | a later RFC |

One limit stays on purpose: the server can only use what the app ships. It can't send
code, which the app stores forbid (App Store Review Guideline 2.5.2) and which would end
determinism (SPEC §2). A new kind of component still needs an app release; `validate --app`
and `fallback` views keep older apps safe until then.

## Goals

- A state can run another flow, pass it input, and get its output back, the way it calls
  a service today.
- The child's screens join the parent's page stack: one back stack, one navigator.
- BACK goes back inside the child first, then out of it to the parent.
- The whole tree is one snapshot: restore brings back the parent *and* the child at the
  step the user was on.
- Every reference is checked when the engine is built, as now (SPEC §2, principle 6): a missing
  child flow, or a flow that ends up invoking itself, fails at load.
- A child is reusable: it sees only its input, and the parent sees only its output.

### Non-goals

- **Fetching a child flow when it's entered.** Flows are given to the engine up front, so
  everything is checked at load. An app that wants lazy loading fetches the bundle first.
- **Several children at once.** One state runs one invoke (§3.3). Parallel work is the
  shell RFC.
- **Shared state between flows** (a cart). A child gets copies through `input`; the later
  app-state RFC covers state that outlives a flow.

## Options considered

| Option | For | Against |
|---|---|---|
| A. Leave it to apps (a service that runs a second engine) | No engine change | Two back stacks, no restore, invisible to the CLI and tests, every app rebuilds it |
| B. Include at parse time (`"$include": "add_address"` expands the child's states in place) | No runtime change | Key clashes need renaming rules; the child reads and writes the parent's context, so it isn't reusable; no input/output contract |
| **C. Invoke a flow** ✅ | Same shape as invoking a service, and as XState's invoked child machines. Isolated context, explicit input and output, owned and versioned on its own | A runtime change in the engine and the bindings |

## Proposal

### Definition

`invoke` takes `flow` instead of `src`:

```json
"address": {
  "invoke": {
    "flow": "add_address",
    "input": { "postcode": "/context/postcode", "mode": { "value": "delivery" } },
    "onDone":  { "target": "payment", "actions": { "type": "assign", "params": { "path": "/address", "from": "/event/output" } } },
    "onError": { "target": "cart" }
  },
  "on": { "CANCEL_CHECKOUT": "cart" },
  "after": { "900000": "cart" }
}
```

| Key | Meaning |
|---|---|
| `flow` | The `id` of another flow given to the engine. Exactly one of `flow` and `src`. |
| `id` | Optional. Default `"<stateKey>.<flow>"`. |
| `input` | As for services (§3.7). Becomes the child's `start(input:)`, deep-merged over its `context`. |
| `onDone` | Taken when the child reaches a top-level `final` state. `/event/output` is the child's `output`. |
| `onError` | Taken when the child's status becomes `error`. `/event/error` is the child's error. Missing ⇒ the parent fails with the same error, like a service. |

Rules, checked by `parse`:

- A state that invokes a flow is atomic (as now) and has no `form` (`invalid_value`):
  while the child runs, its pages take that state's place.
- Its `meta.view` is never drawn; `parse` warns `unused_view`.

### Engine API

```dart
FlowEngine(checkout, registry: registry, flows: [addAddress, signIn, payment]);
FlowEngine.restore(checkout, snapshot, registry: registry, flows: [...]);
```

- `flows` holds the definitions a flow may invoke, at any depth, keyed by their `id`. Two
  with the same `id` is an `ArgumentError`.
- Construction checks every `invoke.flow` reachable from the root: `unknown_flow` at
  `<state>/invoke/flow` for one that isn't given, and `flow_cycle` for a flow that invokes
  itself through any chain. Each child's guards, actions and services are checked against
  the same registry, with the child's own paths in the issue messages. There's one
  registry: it's what the app can do, whichever flow asks.
- `send`, `back`, `canGoBack`, `changes` and `settled` stay on the root engine. The app
  never handles a child engine.
- `settled` waits for services in children too.

### Running

Entering a state with `invoke.flow`, after its entry actions and eventless transitions
(§5.3 step 6):

1. Resolve `input` against the parent's scope and start a child engine on it, with the
   root's registry, flows, clock and observer (see Observer).
2. The child runs its own macrosteps. Each child macrostep that changes the child emits
   one root snapshot.
3. When the child finishes, the parent queues `sdflow.done.<invokeId>` with its output, or
   `sdflow.error.<invokeId>` with its error, exactly as for a service (§5.5).

The parent state's own timers keep running while the child does, so `after` on the
invoking state is a timeout for the whole subflow. Leaving the invoking state for any
reason (a parent timer, an event the parent handles, BACK out of the child) disposes the
child: its services are cancelled and its result, if any, is dropped.

### Events

An event goes to the deepest running flow first:

1. The active child processes it with the normal rules (§5.2), bubbling through its own
   compound states.
2. If nothing in the child handles it, it bubbles on to the parent, starting at the
   invoking state, and so up. A "cancel checkout" button on any page of the address flow
   reaches checkout's `on.CANCEL_CHECKOUT`.
3. Only when nothing at any level handles it is `onUnhandled` called, once, by the flow
   where the event started.

A form check (§3.10) belongs to the child state that has the form. A rejected submit stops
there and doesn't bubble.

### BACK

1. If the child can go back (§5.6), it does. Nothing reaches the parent.
2. If the child's current state, or a compound state containing it, has `meta.back:
   false`, BACK is unhandled. A child that forbids leaving keeps the user in it.
3. Otherwise BACK bubbles to the parent as from the invoking state: the parent's
   `on.BACK`, or its history. Leaving the invoking state disposes the child.

`canGoBack` follows the same steps. The invoking state is a normal leaf for the parent's
history: the step before it is pushed when it's entered, and it's pushed itself when its
`onDone` moves on (unless its `meta.history` is `false`).

**BACK into a finished subflow** (payment → BACK, with the address flow behind it)
enters the invoking state again, which starts the child fresh at its `initial` state, with
the same `input`. A flow that wants the user's earlier answers passes them back in through
`input`. Open question 1 is about returning to the child's last step instead.

### Snapshot

```dart
final FlowSnapshot? child;  // the running child's snapshot, recursively; null if none
```

- `state`, `history`, `context`, `meta` and `formErrors` stay the root's own. A renderer
  walks `child` down to the deepest running flow.
- `toJson` nests the child under `"child"`, with its own `flowId` and `flowVersion`.
- `restore` rebuilds each level from its snapshot and checks each version against the
  matching definition in `flows` (`FlowRestoreException` otherwise). A child's services
  restart as on any restore (§5.5).

### Observer

```dart
/// The observer for a child flow. Default: this observer.
FlowObserver child(String invokeId, String flowId) => this;
void onSubflowStart(String invokeId, String flowId, JsonMap input) {}
void onSubflowEnd(String invokeId, {Object? output, FlowErrorInfo? error}) {}
```

An analytics observer overrides `child` to tag a child's events with its flow id. One that
doesn't care gets every event as now.

### Flutter and A2UI

- **Pages:** `[...root.history, ...pages of the child]`, recursively: a level with a running
  child contributes its history and then the child's pages in place of its own state.
- **Page keys** become the path of state keys from the root, e.g. `address/pick`, so a
  child state named like a parent state can't clash. A `FlowStep` gets `flowPath` (the
  invoking states above it) and reads `meta` from the right definition.
- `views` is one map for every level: a child flow from the server uses the app's views like
  any other flow.
- A2UI surface ids use the same path.

### Command line

- `validate` resolves `invoke.flow` among all the flow files given in the same run and
  reports `unknown_flow` and `flow_cycle`. Checks against `--app` cover children too.
- Scenarios get a `flows` key: a list of definitions, or of file paths relative to the
  scenario. An `expect` may hold `child`, itself an `expect` checked against the child's
  snapshot, recursively.
- `graph` draws an invoking state with its child flow's id, e.g. `address ⟶ add_address`.
  Drawing the child inside it is open question 3.

### SPEC changes

§3.3 (`form` with `invoke.flow`), §3.7 (`flow`), §4.3 (`flows`), §4.4 (`child`), §4.5
(observer), §5.2 (events go to the child first), §5.5 (child results), §5.6 (BACK through
a child), §6 (`unknown_flow`, `flow_cycle`, `unused_view`), §7 (fixture `flows` and
`expect.child`), §11.2 (pages and keys), §13 (CLI). New decision D13.

### Conformance fixtures

About 14: input and output, child error with and without `onError`, an event bubbling from
child to parent, an event the child handles first, a parent timer disposing the child, BACK
inside the child, BACK out of the child, `meta.back: false` keeping the user in, BACK into a
finished subflow, restore mid-child, two levels deep, and the load errors `unknown_flow`
and `flow_cycle`.

## Risks

- **Bubbling couples a child to its parents.** A child that relies on a parent handling an
  event behaves differently when reused. That's the point for "cancel" buttons, but it
  should be written down where the child is documented. `validate` could warn when a
  child sends events that none of its parents handle; left out until someone needs it.
- **Bigger snapshots.** One nested level per running child. Depth is bounded by the number
  of flows, because cycles are rejected at load.
- **Two kinds of invoke.** Readers have to tell `src` from `flow`; the separate keys keep
  that visible and let each be checked against its own list.

## Open questions

1. **BACK into a finished subflow:** start it fresh (proposed), or keep the finished
   child's snapshot so BACK lands on its last step with the user's answers? The second
   is nicer for long subflows, but history entries would have to carry snapshots.
2. **Recursion:** forbidding cycles (proposed) rules out a flow that calls itself, such as
   nested category pickers. A depth limit at runtime would allow it, at the cost of a
   check that only fails while the user is in the flow.
3. **Graph:** draw the child's states inside the invoking state, or just name the child?
4. **Bundle format:** should the spec define one JSON document holding several flows, so a
   server sends checkout and its children in one response? Apps can do this today by
   sending an array; a standard shape would let the CLI read it too.

## Effort

Engine about 250 lines plus tests; bindings about 80; CLI about 100; SPEC and fixtures.
Roughly the size of nested states (RFC 0003).

## Changes while building

- **Open questions, as proposed:** BACK into a finished subflow starts it afresh; cycles
  are rejected at load; `graph` names the subflow (`address → add_address`, with `→`, which
  more fonts have than `⟶`) without drawing it; no bundle format.
- **A subflow's result is handled in the same macrostep**, not queued like a service
  result. A queued `sdflow.done.*` would let one snapshot show a finished subflow, and an
  event already queued behind it would reach a flow that had ended. Counts toward the
  loop limit (§5.4).
- **A subflow with an `on.BACK` owns BACK**, even when no guard passes, as `on.BACK`
  turns off history within one flow. Otherwise a guard such as "only when nothing is
  typed" would drop the user into the parent's history.
- **Restore without a `child`** starts the subflow again, as a service restarts, instead
  of failing. A subflow that ends while being restored moves its parent on. Restore is
  strict about the tree: a `child` that isn't active, or sits under a state that doesn't
  run a flow, is rejected, and a rejected restore disposes what it had scheduled.
- **A subflow that ends with no transition taken** leaves the parent in the invoking
  state with no subflow, as after a service, so that state's `meta.view` is drawn.
  `unused_view` stays a warning because that's rarely meant.
- **A history entry that runs a subflow is drawn as the subflow's first step** in
  `sdflow_flutter`. Without this, the page under the next step was the invoking state,
  which has no view, and showed an error during a back swipe. Needs two lookups in the
  core: `FlowDefinition.flowOf` and `leafOf`.
- **`FlowStep.id`** is the page key (`address/pick`). `FlowStep.isCurrent` also checks
  the flow, so a step drawn for a finished subflow is never current.
- **`validate` checks subflows without `--app` too**, each problem at its own file's path:
  every `invoke.flow` on a cycle is reported, not only where the engine's search closes
  it. With `--app`, a subflow's names are checked in its own file, never the parent's.
- **Fixtures:** 21 (`070`–`085`, `129`–`133`). Restore, observers, `settled` and dispose
  are unit tests, because fixtures can't express them.
- **All four packages move to 0.8.0** together.

