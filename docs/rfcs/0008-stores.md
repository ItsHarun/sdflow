# RFC 0008: Stores, state shared by flows (sdflow 0.9.0)

- **Status:** Accepted, shipped in 0.9.0. SPEC §5.9 is normative; [Changes while building](#changes-while-building) lists where it differs from this proposal.
- **Target:** `sdflow` 0.9.0 (engine and SPEC), `sdflow_flutter` and `sdflow_a2ui` (reading
  a store in a view), `sdflow_cli` (manifest, scenarios). Format stays `"sdflow": 1`: the
  change is additive. An older engine rejects a `/store` pointer or `var` at parse time,
  but **not** the new `store` param (see Risks).

## Problem

Every flow's state lives in its own context, and nothing else can see it. That was the
point of RFC 0007: a subflow sees only its input, the parent sees only its output. But
real apps hold state that belongs to no single flow:

- **A cart.** The menu flow adds to it, checkout reads and empties it, and the app bar
  shows its count the whole time.
- **A session.** Who is signed in, their loyalty tier, their saved address. Many flows
  branch on it, and none should be able to change it.
- **Settings the app learns at runtime.** For example, the store the user picked, or
  whether notifications are on.

Today there are three ways to do this, and each one breaks something:

1. **Pass it in, pass it out.** `start(input:)` copies the cart in, and the final
   `output` copies it back. Two journeys open at once, such as checkout and a "reorder"
   sheet, each work on their own copy, and the last one to finish wins. The app bar sees
   nothing until a flow ends.
2. **Services** (`getCart`, `saveCart`). Every read is async, so a guard can't ask "is
   the cart empty?". Every flow fetches it again, and a flow can't react when the cart
   changes under it.
3. **Host code in actions.** A named action can write anything, but the server can't see
   what it writes, the CLI can't check it, and conformance fixtures can't express it.

### Where this sits in the bigger goal

| Need | Today | Next |
|---|---|---|
| Steps, branching, API calls, back, restore | ✅ engine | |
| Screens from the server, drawn with your own components | ✅ `sdflow_a2ui` | |
| One flow using another | ✅ subflows (0.8) | |
| **State shared by flows (a cart, a session)** | ❌ | **this RFC** |
| An app shell: tabs, several stacks at once | ❌ (no parallel states) | the next RFC |

## Goals

- The app owns named JSON documents, called **stores**, which outlive any flow.
- A flow can read a store anywhere it can read context: pointers, guard expressions,
  `invoke.input`, `output`.
- A flow can write a store only through the built-in actions, as with context, and only
  if the app made that store writable.
- When a store changes, every running flow that reads it re-checks its `always`
  transitions, so a rule like "an empty cart can't be in checkout" holds whoever emptied
  the cart.
- Every store name is checked when the engine is built (SPEC §2, principle 6).
- Determinism holds: the same definition, registry, store values, snapshot and event
  give the same result.

### Non-goals

- **Persistence and sync.** The app saves a store and talks to the server, through
  services as today. sdflow only holds the current value in memory.
- **Stores declared by the server.** The app decides which stores exist and their first
  value. A flow can't create a store or replace one.
- **Typed stores.** No schema per store in 0.9. A guard that meets the wrong type is
  false, as with context (§3.9).
- **Per-path permissions.** A store is either writable or read-only.

## Options considered

| Option | For | Against |
|---|---|---|
| A. Services only (today) | No engine change | Async reads, no guards, no reaction to changes, every flow fetches again |
| B. A `shared` area inside one engine tree, saved in the snapshot | Restore stays self-contained | Lives only as long as one journey; the app bar and other journeys can't see it |
| C. Subflows read the parent's context by path | No new concept | Undoes RFC 0007's isolation; a child is no longer reusable |
| **D. App-owned stores, named in the registry** ✅ | Same shape as guards and services: the app provides them, flows name them, construction checks them. One value for every engine and the app's own widgets | Restore needs the stores and the snapshot; flows are coupled through shared data |

## Proposal

### Host API

```dart
final cart = FlowStore({'items': <Object?>[]});           // writable
final session = FlowStore({'tier': 'gold'}, writable: false);

final registry = FlowRegistry(
  services: {...},
  stores: {'cart': cart, 'session': session},
);

cart.value;                 // JsonMap, frozen
cart.set({'items': []});    // the app writes; running flows react
cart.changes;               // Stream<JsonMap>, one event per change
```

- A store holds one JSON object. `set` replaces it with a copy.
- Several engines, and several registries, can share one `FlowStore`.
- `writable: false` is enforced at construction: a flow that writes to it fails to load
  (`read_only_store`).

### Reading

The scope (§3.8) gains a third root, `/store/<name>`:

```json
"input":  { "items": "/store/cart/items" }
"guard":  { "==": [{ "var": "store.session.tier" }, "gold"] }
"output": "/store/cart"
```

- A pointer or `var` path into an unknown store is `unknown_store` at construction, at
  that pointer's path.
- Reading a missing path gives `null`, as with context.

### Writing

The three built-ins (§3.6) take an optional `store` param. `path` is then a pointer into
that store instead of context:

```json
{ "type": "assign", "params": { "store": "cart", "path": "/items", "from": "/event/output/items" } }
{ "type": "unset",  "params": { "store": "cart", "path": "/promo" } }
```

- A write is visible at once to later actions in the same macrostep, as with context
  (§5.2 step 5).
- A store that isn't registered is `unknown_store`; one registered with
  `writable: false` is `read_only_store`. Both are construction errors at the action's
  path.
- `form.bind` stays a pointer into context in 0.9 (open question 1).
- Built-ins now reject params they don't know (`builtin_params`), so the next param
  added can't be silently ignored the way `store` is by 0.8.

### Reacting to a change

A flow **reads** a store if any pointer, `var` or `store` param in it, or in a subflow it
may run, names that store. This is worked out at construction.

1. **Same macrostep.** At the end of a macrostep that changed a store, the engine that
   made the change re-checks eventless transitions (§5.4) at every running level, deepest
   flow first, then up through each invoking state. The first passing candidate is taken,
   as an `always` transition from the state that declares it. This counts toward the loop
   limit, and the step emits one snapshot, as now.
2. **Other engines.** When a store changes (through `set`, or another engine's
   macrostep), every other engine that reads it queues an internal step,
   `sdflow.store.<name>`. That step runs the same re-check and **always emits a
   snapshot**, even when no transition is taken, so views that show the store redraw.
3. **Notifications** go out once per macrostep that changed a store, after the snapshot,
   never in the middle of a step.

```json
"checkout": {
  "always": { "target": "menu", "guard": { "==": [{ "var": "store.cart.items.0" }, null] } },
  "initial": "review",
  "states": { "...": "..." }
}
```

If the cart empties while the user is in checkout, whether the menu sheet, another
engine or the app did it, the flow goes back to `menu`.

### Snapshot and restore

- Stores are **not** in the snapshot. The app saves them as it saves anything else, and
  restoring needs both the snapshot and the stores.
- After a restore, an engine that reads a store queues one `sdflow.store` re-check, since
  the store may have changed while the flow was saved (open question 2).

### Observer

No new hook: the app can listen to `FlowStore.changes`. `onTransition` already reports
what a re-check takes.

### Flutter and A2UI

- `FlowStep.store(String name)` returns the store's current value, or `null` if the
  registry doesn't have it. A view that reads it redraws on the snapshot that every
  change produces (rule 2 above).
- `sdflow_a2ui` puts each store the flow reads under `/sdflow/stores/<name>` in the screen's
  data model, so a `Text` can show the cart count. As with the rest of `/sdflow`, a write
  there is replaced on the next update; screens change stores through events.

### Command line

- **Manifest:** `"stores": {"cart": "write", "session": "read"}`. A flow that reads a store
  the manifest lacks is `unknown_store`; one that writes a `"read"` store is
  `read_only_store`.
- **Scenarios and fixtures:** `stores` gives the stores and their first values:
  `{"cart": {"items": []}}`, all writable. A `stores` entry of
  `{"value": {...}, "writable": false}` makes a read-only store. Without `stores`, the
  permissive registry registers every store the flow names as writable `{}`. A step can
  `{"setStore": {"cart": {...}}}`, which the app would do with `set`, and an expect can
  assert `stores`.
- **Graph:** an edge whose guard reads a store keeps its label; nothing new is drawn.

### SPEC changes

§2 (principle 3: stores are an input), §3.6 (`store` param), §3.8 (`/store/<name>`), §3.9
(`var store.*`), §4.2 (`FlowRegistry.stores`, `FlowStore`), §5.4 (re-check after a store
change), new §5.9 (stores), §6 (`unknown_store`, `read_only_store`), §7 (fixture
`stores`, `setStore`, `expect.stores`), §11.1 (`FlowStep.store`), §12.3
(`/sdflow/stores`), §13.2 and §13.3. New decision D14.

### Conformance fixtures

About 12:

- reading a store in a guard, in `input` and in `output`
- writing with `assign`, `unset` and `increment`
- a write visible to later actions in the same step
- a re-check in the same step that leaves a state
- `setStore` moving a flow on, and `setStore` with no transition still producing a step
- a subflow's write re-checking its parent's `always`
- the load errors `unknown_store` (pointer, `var`, param) and `read_only_store`

## Risks

- **0.8 ignores the `store` param.** Built-ins don't check for unknown params today, so a
  0.8 app given `{"type": "assign", "params": {"store": "cart", ...}}` writes into the
  flow's context instead, with no error. A flow that also reads the store fails to load
  there (`/store` pointers are rejected), but a flow that only writes would not. Servers
  must send store-writing flows only to apps that have stores: `validate --app` with a
  manifest that has no `stores` reports `unknown_store`. 0.9 closes the gap for later
  params.

- **Hidden coupling.** Two flows that share a store affect each other. Mitigation: a
  store is always named in the definition (`/store/cart`, `"store": "cart"`), so a reader
  sees it and the CLI can list it. `validate --app` checks each name.
- **Restore is no longer self-contained.** A snapshot alone doesn't bring back the state:
  the cart has to be saved too. The re-check after restore keeps the flow consistent with
  whatever the cart is now.
- **Ping-pong between engines.** Engine A's `always` writes the cart, B reacts and writes
  it back, and so on, each in its own macrostep, so the loop limit doesn't catch it.
  That's an authoring bug. Logging repeated re-checks in debug builds could find it; left
  out until someone hits it.
- **More snapshots.** Every store change sends a snapshot to every engine that reads it.
  Stores change on user actions, not per frame, so this is cheap.

## Open questions

1. **Form binding into a store:** should a field `bind` to `/store/session/name`, so a
   profile form edits the session directly? Proposed: not in 0.9. Bind into context and
   copy it with `assign` on submit, which keeps a rejected or abandoned form from
   touching shared state.
2. **Re-check after restore:** proposed yes, for engines that read a store. The
   alternative leaves a restored flow as it was saved, even if its own rules now say it
   shouldn't be there.
3. **Store value shape:** a JSON object only (proposed), or any JSON value? An object
   leaves room to add fields without breaking pointers.
4. **Manifest shape:** `{"cart": "write", "session": "read"}` (proposed), or two lists,
   `stores` and `readOnlyStores`?

## Effort

Engine about 200 lines plus tests; bindings about 40; CLI about 80; SPEC and fixtures.
Smaller than subflows (RFC 0007).

## Changes while building

- **Open questions, as proposed:** no form `bind` into a store; restore checks the
  `always` transitions once; a store's value is a JSON object; the manifest maps each
  store to `"write"` or `"read"`.
- **Form rules can't read stores** (`invalid_pointer`). `FlowForm.validate` runs without
  an engine, while the user types, so a rule that read a store would pass there and fail
  on submit, or the other way round.
- **An engine never reacts to its own write twice.** The same-step check (rule 1) already
  ran, so the store tells every *other* engine that names it, not the writer.
- **A `set` during any engine's macrostep takes effect after it**, and every change and
  the steps it causes run one after another from one private queue, never nested. The
  first version applied `set` at once and ran other engines inside the caller's step, so
  a step could see a change in its middle, and two engines changing a store back and
  forth overflowed the stack. The queue is empty between calls into sdflow; it is the
  only state shared across engines, and only because stores already are.
- **Ping-pong fails the flow** with `always_loop` once an engine's re-check takes a
  transition that writes again more than 100 times for changes one call set off, instead
  of being left as an authoring bug that hangs the app. Re-checks that only look, or
  move without writing, don't count, so many engines reacting to one change are fine.
- **A step announces every store it wrote before any engine reacts**, and an error from
  a host callback while changes are handed out doesn't stop the rest; the first error
  is rethrown at the end.
- **One re-check per round** after a step that wrote several stores, not one per store:
  writing an unrelated store must not change which transition is taken.
- **"Reads" became "names":** a flow takes part in the re-check if it names the store
  anywhere, writes included. One rule for load checks, re-checks and A2UI's
  `/sdflow/stores`; a flow that only writes a store gets an extra snapshot when someone
  else changes it, which costs a redraw.
- **`expect.stores` checks only the stores it names**, as the other expect keys check only
  what they list, so a fixture can ignore stores it doesn't test.
- **The fixture format nests the value** for every store, `{"value": {...}}`, not only for
  read-only ones, so `writable` and any later option sit beside it without guessing which
  form an entry is in.
