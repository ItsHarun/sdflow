# RFC 0003: Nested states (sdflow 0.4.0)

- **Status:** Accepted, shipped in 0.4.0. SPEC §3.11 is normative; [Changes while building](#changes-while-building) lists where it differs from this proposal.
- **Resolves:** SPEC §1.2 "Nested (compound) and parallel states" (the compound half)
- **Target:** `sdflow` 0.4.0 and `sdflow_flutter` 0.4.0

## Problem

Real flows have sections: "verify identity" is phone, OTP and selfie; "checkout" is
address, delivery slot and payment. Today every state is top-level, so:

- **Shared exits repeat.** "Cancel" or "Help" from anywhere in a section needs the same
  `on` entry copied into every state of it.
- **Sections can't be reused or swapped.** A server that wants a different KYC
  provider rewrites transitions across the whole flow instead of replacing one block.
- **"Section finished" is a convention.** The last state of a section must know where
  the flow goes next, so sections are coupled to each other.
- **Views can't tell where they are.** A stepper ("Step 2 of 3, Verify identity") needs
  the app to hard-code which states belong together.

## Goals

1. A state can contain states. Entering it enters its `initial` child.
2. Events a child does not handle bubble up to its parents, so a section declares
   shared transitions once.
3. A section ends by reaching one of its `final` children, and the parent's `onDone`
   says what happens next, with the final child's `output` as the event's output.
4. Nothing changes for flat flows: every 0.3 definition, snapshot and fixture means
   the same thing in 0.4.
5. The Flutter binding keeps rendering one page per step, and a view can see which
   sections it is in.

Not goals: parallel states (several states active at once), history pseudo-states
(`type: "history"`), and services or forms on a section (see Open questions).

## Options considered

How a transition names its target:

| | Unique keys, bare target (proposed) | XState rules: sibling key, `.child`, `#id` |
|---|---|---|
| Snapshot `state` | Still one key, the active leaf | Needs a path (`kyc.otp`) |
| History, BACK, Flutter page keys | Unchanged (leaf keys) | Every key becomes a path |
| 0.3 snapshots restore | Yes | Only for flat flows |
| Targets across sections | `"target": "done"` | `"target": "#signup.done"`, needs ids |
| XState reads it the same | Only when every target is a sibling of its source | Yes |

Unique keys keep the whole runtime surface (snapshot, history, BACK, conformance
`expect.state`, Flutter) as it is. The cost is that two sections can't both have a
state called `intro`; authors prefix (`kycIntro`), which flat flows already do.

## Proposal

A state with `states` is a **compound state**. It needs `initial`, one of its own
children:

```json
"kyc": {
  "meta": { "title": "Verify identity" },
  "initial": "kycPhone",
  "on": { "CANCEL": "cancelled" },
  "onDone": { "target": "checkout", "actions": [{ "type": "assign", "params": { "path": "/kyc", "from": "/event/output" } }] },
  "states": {
    "kycPhone":  { "meta": { "view": "phone" },  "on": { "SUBMIT": "kycOtp" } },
    "kycOtp":    { "meta": { "view": "otp" },    "on": { "VERIFY": "kycSelfie" } },
    "kycSelfie": { "meta": { "view": "selfie" }, "on": { "DONE": "kycDone" } },
    "kycDone":   { "type": "final", "output": "/context/kycResult" }
  }
}
```

### New and changed keys

| Key | On | Meaning |
|---|---|---|
| `states` | any non-final state | Child states. Makes the state compound. Non-empty. |
| `initial` | compound states, required | Key of the child entered first. |
| `onDone` | compound states | Transition(s) taken when a `final` child is entered. `/event/output` is that child's `output`. |
| `type` | | `"atomic"`, `"compound"` or `"final"`. Default: `"compound"` if `states` is present, else `"atomic"`. |

State keys are **unique across the whole definition**, at every depth. A `target` and a
history entry name a state by its key, wherever it is.

### Semantics

The flow is always in exactly one **leaf** (an atomic or final state) and in every
compound state above it. `snapshot.state` is the leaf.

1. **Entering** a compound state enters its `initial` child, recursively, until a leaf.
   Entry actions run outer to inner.
2. **Events bubble.** For event `E`, candidates are looked up in the leaf's `on`, then
   its parent's, up to the top. The first level with a candidate whose guard passes
   wins; a level whose guards all fail passes the event up. A form submit (§3.10) still
   runs first, on the leaf.
3. **Leaving.** A transition belongs to the state that declared it (the *source*).
   The states exited are those below the deepest compound state that contains both the
   source and the target; the states entered are the path from there down to the
   target, then its `initial` children. Exit actions run inner to outer, then
   transition actions, then entry actions outer to inner.
   - A target that is the source or inside it does not exit the source, unless
     `reenter` is `true`. `reenter` on a compound source exits and re-enters it, so its
     `initial` child is entered again (a "restart section" button).
   - A transition with no `target` stays internal, as today.
4. **Eventless transitions** (`always`) are checked leaf first, then each parent, after
   every entry and every internal transition; the first passing one is taken. The
   100-step loop limit counts them together with `onDone` transitions.
5. **Section done.** Entering a `final` child of compound state `P` runs its entry
   actions, then selects from `P.onDone` (guards apply) as an eventless transition from
   `P`, with event `sdflow.done.state.P` whose `output` is the child's `output`. If none
   passes, the flow stays in the final child: events still bubble to `P` and above. A
   top-level `final` state ends the flow, as today.
6. **History and BACK** keep using leaf keys:
   - A history push happens when an event transition leaves leaf `L` for another
     leaf, unless `meta.history` is `false` on `L` **or any of its ancestors** (so one
     flag hides a whole section of loading states).
   - BACK resolution: `on.BACK` on the leaf or any ancestor (bubbling, as step 2);
     else unhandled if `meta.back` is `false` on the leaf or any ancestor, or history
     is empty; else pop leaf `H` and transition to it, exiting and entering whatever
     sections lie between.
   - Stack truncation is unchanged.
   - Leaving a final child through `onDone` is eventless, so it is never pushed.
7. **Snapshots** are unchanged: `state` is a leaf key and `history` holds leaf keys.
   Restoring into a compound state is a `FlowRestoreException`.

### Load-time validation

| Code | When |
|---|---|
| `duplicate_state` | A state key is used more than once, at any depth (new) |
| `missing_field` | A compound state has no `initial` |
| `unknown_initial` | A compound state's `initial` is not one of its own children |
| `invalid_value` | `states` empty or not an object; `type` contradicts `states`; `onDone`, `invoke` or `form` where not allowed (below) |
| `final_has_transitions` | A final state has `states` (in addition to `on`, `always`, `invoke`) |
| `unhandled_done` | **Warning:** a compound state has a final child but no `onDone` |

`unreachable_state` and `unhandled_form_event` look at the nesting: a child is reachable
when its parent is and it is the `initial` or a target, and a form's event is handled
if the leaf or any ancestor has an `on` entry for it.

Only leaves have `invoke` and `form` in 0.4; `onDone` is only on compound states.

### Dart API

```dart
definition.pathOf('kycOtp');   // ['kyc', 'kycOtp']: outermost first, ends with the state
definition.parentOf('kycOtp'); // 'kyc'; null for top-level states
definition.stateKeys;          // every key, depth-first in definition order (was top-level only)
```

`FlowObserver.onTransition(from, to, event)` keeps leaf keys. No new observer methods.

### Flutter binding

Pages stay `[...history, state]`, keyed by leaf, so navigation and animations are
unchanged. `FlowStep` gains:

```dart
List<String> get path;   // definition.pathOf(state)
```

A view can then read a section's meta (`step.engine.definition.metaOf(step.path.first)`)
to draw a stepper or section title. The playground gets a preset with a section.

### Also in 0.4.0

- `flow.schema.json` covers `states`, `initial`, `onDone` and `type: "compound"`.
- Conformance fixtures for each semantics step above and each new load code. No
  fixture format change: `expect.state` stays a leaf key.

## Open questions

1. **Services and forms on a section?** A section-wide `invoke` (poll a status while
   the user moves through steps) means several services at once and per-state
   cancellation. Recommendation: leaves only in 0.4; revisit with real use.
2. **Parallel states?** They make "the current state" a set, which breaks one page per
   step. Recommendation: not scheduled; a flow that needs it can run two engines.
3. **Inherit `meta.view`?** Recommendation: no. A section's `meta` is for the section;
   views read it through `path`.
4. **Unique keys vs XState paths?** Recommendation: unique keys (Options above). If
   XState fidelity becomes a need, `#key` targets can be added later without breaking
   anything.

## Changes while building

- **`type: "compound"` without `states`** is `missing_field` at `…/states`, and a final
  state with `states` is `final_has_transitions`, matching how §6 reports the same
  mistakes elsewhere.
- **A section targeting itself without `reenter`** is an internal transition (actions
  only), the same rule as for any other state, rather than restarting the section.
- **The flow's top-level `initial` must be a top-level state** (`unknown_initial`);
  start inside a section by making the section the initial state.

## Effort

Smaller than 0.3.0: tree parsing and validation (~150 lines), entry/exit sets and
bubbling in the engine (~120 lines), `pathOf` / `parentOf`, `FlowStep.path`, ~18
fixtures, schema, docs and one playground preset.
