# RFC 0004: Delayed transitions (sdflow 0.5.0)

- **Status:** Accepted, shipped in 0.5.0. SPEC §3.12 and §5.8 are normative; [Changes while building](#changes-while-building) lists where it differs from this proposal.
- **Resolves:** SPEC §1.2 "Delayed transitions (`after`)"
- **Target:** `sdflow` 0.5.0 and `sdflow_flutter` 0.5.0

## Problem

Time matters in real flows, and sdflow has no way to say so:

- **Codes expire.** "This code is valid for 5 minutes" means the app has to run its own
  timer and send an event, so the rule lives in app code, not in the flow.
- **Cooldowns.** "Resend available in 30 s" needs the same app-side timer, plus context
  the server can't see.
- **Slow steps.** "Still waiting? Try again" after 10 s on a loading step, or a section
  that expires ("Your basket is held for 10 minutes").
- **Auto-advance.** A success screen that moves on after 3 s.

A server can't change any of these without an app release, which is what server-driven
flows are meant to avoid.

## Goals

1. A state can say "after N milliseconds, take this transition", in the definition.
2. The timer is part of the state: it starts on entry and is cancelled on exit, like
   `invoke`, so a stale timer can never move the flow.
3. Deterministic and testable: a conformance fixture can advance a virtual clock, and
   two timers that fire together are always handled in the same order.
4. A restored flow keeps its deadlines: a code that expires in 2 minutes still expires
   in 2 minutes after the app is killed and reopened.
5. Views can show a countdown from the snapshot, without timers of their own.

Not goals: repeating timers (re-enter the state instead), timers driven by app code
(send an event), and delays read from context (see Open questions).

## Options considered

How a delay is written:

| | Literal ms keys (proposed) | Named delays from the registry | Delay from context |
|---|---|---|---|
| Same as XState | Yes (`after: { 1000: … }`) | Yes (`setup({ delays })`) | Only through a named delay function |
| Server can change it without an app release | Yes | No | Yes |
| Checked at load | Yes | Yes (name exists) | Only that the pointer is valid |
| Deterministic from the definition alone | Yes | Depends on the app | Depends on context |

Literal milliseconds cover every case in Problem and keep the definition the single
source of truth. Named and context delays can be added later without breaking anything.

What a restored flow does with a running timer:

| | Store each timer's due time (proposed) | Restart from the full delay |
|---|---|---|
| "Expires in 5 minutes" survives a restart | Yes | No: the user gets a fresh 5 minutes |
| Countdown views | Read the due time from the snapshot | Must guess |
| Snapshot format | Adds `timers` | Unchanged |
| Reads the wall clock | Only when starting and restoring a timer | Never |

## Proposal

A non-final state may have `after`: a map from a delay in milliseconds to transition(s).

```json
"otp": {
  "meta": { "view": "otp_entry" },
  "entry": [{ "type": "assign", "params": { "path": "/canResend", "value": false } }],
  "after": {
    "30000":  { "actions": [{ "type": "assign", "params": { "path": "/canResend", "value": true } }] },
    "300000": "expired"
  },
  "on": {
    "VERIFY": "verifying",
    "RESEND": { "target": "sendingOtp", "guard": { "==": [{ "var": "context.canResend" }, true] } }
  }
}
```

| Key | On | Meaning |
|---|---|---|
| `after` | atomic and compound states | Map of delay → transition(s). A delay is a positive integer number of milliseconds written as a string (`"30000"`), at most 2147483647 (about 24.8 days). |

The transitions are ordinary transitions (§3.4): guarded lists, targetless (internal)
transitions and `reenter` all work.

### Semantics

1. **Start.** When a state is entered, one timer starts for each of its delays. In a
   macrostep that enters several states, timers start for the states still active when
   the macrostep ends, outermost first, shorter delays first. A state left again in the
   same macrostep (by `always` or a section's `onDone`) starts no timers.
2. **Cancel.** Exiting a state cancels its timers. A timer whose state was exited and
   entered again belongs to the old entry and is discarded, as a stale service result is
   (§5.5). A transition that stays in the state (internal, or a parent's transition to a
   child) does not restart its timers; `reenter` does.
3. **Fire.** When a timer is due, the engine queues the internal event
   `sdflow.after.<delay>.<state>`. It is processed like any event (§5.2), but candidates
   come only from that state's `after[delay]`, with that state as the source. If no
   guard passes, nothing happens and the timer is done; it does not repeat.
4. **Order.** Timers due at the same moment are queued in the order they were started
   (rule 1). Each is processed as its own macrostep, so an earlier one can exit the
   state and cancel a later one.
5. **History.** A delayed transition is an event transition: leaving a leaf through one
   pushes it to history (§5.6). Use `meta.history: false` on states such as a success
   screen that auto-advances.
6. **Snapshots.** `snapshot.timers` lists the running timers:
   `[{ "state": "otp", "delay": 300000, "due": "2026-12-20T10:05:00.000Z" }]`, ordered as
   in rule 4. `due` is UTC, ISO 8601. On restore, each timer is scheduled for its
   remaining time; one already past is queued at once, in order. A snapshot without
   `timers` (from 0.4 or older) starts the active states' timers afresh.
7. **`settled`** does not wait for timers. It still completes when no event is queued
   and no service is running, so a 10-minute timer never blocks a test or a
   `FlowNavigator`.
8. **Final states** have no `after` (`final_has_transitions`). Reaching a top-level
   final state, or failing, cancels every timer. `dispose` cancels every timer.

### Load-time validation

| Code | When |
|---|---|
| `invalid_value` | A delay key that is not a positive integer string, or above 2147483647; `after` not an object |
| `final_has_transitions` | A final state has `after` (in addition to `on`, `always`, `invoke`, `states`) |
| `unknown_target` etc. | As for any transition |

### Dart API

```dart
// snapshot.dart
final List<FlowTimer> timers;   // running timers, in firing order
final class FlowTimer {
  final String state;
  final int delay;              // milliseconds, as written in the definition
  final DateTime due;           // UTC
}
```

The engine schedules with `dart:async` `Timer` and reads `DateTime.now()` only to set
`due` and to compute what is left on restore, so `package:fake_async` controls both in
tests. No new constructor parameters.

### Conformance fixtures

Fixtures gain a step `{ "advance": <ms> }`: move the runner's virtual clock forward,
firing every timer that falls due, in order, and waiting for `settled` after each.
`expect` gains `timers` (`[{state, delay}]`; `due` is left out so fixtures don't depend
on a start time). Fixtures cover each rule above: start and cancel, firing, guards that
fail, internal transitions, timers on a section, same-time ordering, a stale timer after
re-entry, history, `always` and `onDone` starting no timers, and the load codes.
Restoring with due times is covered by unit tests, which can fix the clock.

### Flutter binding

No change to rendering: a delayed transition is a snapshot like any other. `FlowStep`
gains `timers` (this step's running timers, empty unless the step is current) so a view
can draw "Resend in 0:24" from `due`. The playground's sign-in preset gets a resend
cooldown and an expiring code.

## Open questions

1. **Delays from context** (`"after": { "/context/expiresInMs": … }`)? A server that
   knows the code's lifetime only at runtime would want it. Recommendation: not in 0.5;
   literal delays cover the cases in Problem, and adding a pointer form later doesn't
   break anything.
2. **Wall clock on restore.** If the device clock jumps, a restored timer fires early or
   late. Recommendation: accept it; the alternative (restart from the full delay) is
   wrong in the common case.
3. **Should `settled` have a variant that waits for timers?** Recommendation: no; tests
   use `fake_async` and the fixture `advance` step.
4. **Ship multi-select fields (`type: array`) in 0.5 too?** Recommendation: separately,
   in its own small RFC, so each release keeps one theme.

## Changes while building

- **The engine takes a clock.** `FlowEngine(..., now:)` and `FlowEngine.restore(..., now:)`
  default to the system clock in UTC. `package:fake_async` controls timers but not
  `DateTime.now()`, so tests and the conformance runner pass a clock built from the
  fake elapsed time. `sdflow` still has no runtime dependencies.
- **The semantics are SPEC §5.8**, after the errors summary (§5.7), so older fixtures
  keep their section numbers.
- **A timer with no passing guard reports `onUnhandled`**, as an unmatched service
  result does, instead of doing nothing silently.
- **Restoring a timer the active states do not have** is a `FlowRestoreException`.
- **The playground shows an expiring code** with a countdown (`meta.countdown` maps a
  delay to a label). The resend cooldown was left out: it needs a second button in the
  playground's form view, which is unrelated to timers.

## Effort

About the size of 0.4.0: timer bookkeeping in the engine (~100 lines), `FlowTimer` and
snapshot serialisation, `after` parsing, a virtual-clock runner and ~15 fixtures, schema,
docs, `FlowStep.timers` and the playground change.
