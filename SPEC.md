# sdflow — v0.1 Core Specification

> Working name `sdflow` ("server-driven flow"). Rename before first publish; check pub.dev availability.
> Status: **Draft v0.1** · Package: `sdflow` (pure Dart, zero dependencies) · Dart SDK `^3.6.0` (pub workspaces)

---

## 1. Purpose

`sdflow` runs **multi-step user workflows defined as JSON** (onboarding, KYC, checkout, surveys).
The server owns *what the steps are and how they connect*; the app owns *how each step looks and what each named action does*.

v0.1 is the **pure-Dart engine only**: no Flutter, no rendering. It must be usable in a Flutter app, a Dart server, a CLI and plain unit tests.

### 1.1 Goals (v0.1)

| # | Goal |
|---|---|
| G1 | Parse and validate a flow definition from JSON, with precise error paths |
| G2 | Run it: states, events, guarded transitions, entry/exit/transition actions |
| G3 | Async work (API calls) via **invoked services** with `onDone` / `onError` |
| G4 | Decision states via eventless (`always`) transitions |
| G5 | Back navigation with a history stack |
| G6 | Serializable snapshots: persist and resume a flow |
| G7 | Observer hooks for analytics/logging |
| G8 | A **language-neutral conformance suite** (JSON fixtures) |
| G9 | Zero runtime dependencies; 160/160 pub points |

### 1.2 Non-goals (v0.1) — planned later

| Not in v0.1 | Planned |
|---|---|
| Flutter widgets, navigation, rendering | 0.2 (`sdflow_flutter`) |
| Inline expressions in guards (`{"op": ...}`) | 0.3 |
| Forms, field validation, data binding to widgets | 0.3 |
| Nested (compound) and parallel states | 0.3+ |
| Delayed transitions (`after`), history pseudo-states | 0.4+ |
| Renderer adapters (Stac, genui/A2UI) | 0.4 |
| CLI (`validate`, `simulate`, graph export) | 0.5 |

---

## 2. Design principles

1. **XState-compatible shape.** Definitions follow the XState v5 JSON config shape (`id`, `initial`, `context`, `states`, `on`, `entry`, `exit`, `invoke`, `always`, `type: "final"`, `meta`). Guards, actions and services are **referenced by name**, never sent as code. sdflow-specific data lives in `meta` or in documented extension keys so a definition stays readable by XState tooling.
2. **Data, not code.** The server can only *reference* behaviour the host app registered. No URLs, scripts or expressions execute in v0.1.
3. **Deterministic.** Given the same definition, registry, snapshot and event, the engine always produces the same result (run-to-completion, one event at a time).
4. **JSON-only state.** Context is a JSON value tree (`null`, `bool`, `num`, `String`, `List`, `Map<String, Object?>`). Paths use **JSON Pointer (RFC 6901)**.
5. **Instance-scoped.** No singletons or global registries. Every engine gets its own registry.
6. **Fail loudly at load, never at runtime.** Every reference (target, guard, action, service) is checked when the engine is constructed.

---

## 3. Definition format

### 3.1 Example

```json
{
  "$schema": "https://<domain>/sdflow/v1/flow.schema.json",
  "sdflow": 1,
  "id": "signup",
  "version": "2026-12-14.1",
  "initial": "phone",
  "context": { "phone": null, "user": null, "attempts": 0 },
  "states": {
    "phone": {
      "meta": { "view": "phone_entry" },
      "on": {
        "SUBMIT": {
          "target": "sendingOtp",
          "guard": "isValidPhone",
          "actions": [{ "type": "assign", "params": { "path": "/phone", "from": "/event/data/phone" } }]
        }
      }
    },
    "sendingOtp": {
      "meta": { "view": "loading", "history": false },
      "invoke": {
        "src": "requestOtp",
        "input": { "phone": "/context/phone" },
        "onDone":  { "target": "otp" },
        "onError": { "target": "phone", "actions": ["showError"] }
      }
    },
    "otp": {
      "meta": { "view": "otp_entry" },
      "on": {
        "VERIFY": { "target": "verifying" },
        "RESEND": { "target": "sendingOtp" }
      }
    },
    "verifying": {
      "meta": { "view": "loading", "history": false, "back": false },
      "invoke": {
        "src": "verifyOtp",
        "input": { "phone": "/context/phone", "code": "/event/data/code" },
        "onDone": {
          "target": "route",
          "actions": [{ "type": "assign", "params": { "path": "/user", "from": "/event/output" } }]
        },
        "onError": { "target": "otp", "actions": ["showError"] }
      }
    },
    "route": {
      "always": [
        { "target": "profile", "guard": "isNewUser" },
        { "target": "done" }
      ]
    },
    "profile": {
      "meta": { "view": "profile_form", "back": false },
      "on": { "SAVE": { "target": "done" } }
    },
    "done": { "type": "final", "output": "/context/user" }
  }
}
```

### 3.2 Top-level keys

| Key | Type | Req | Meaning |
|---|---|---|---|
| `sdflow` | int | ✅ | Format major version. v0.1 engines accept only `1`. |
| `id` | string | ✅ | Flow id. `^[a-zA-Z][a-zA-Z0-9_.-]*$` |
| `version` | string | ✅ | Opaque definition version (used to validate snapshots on restore). |
| `initial` | string | ✅ | Key of the first state. |
| `context` | object | — | Initial context. Default `{}`. Merged with `start(input:)` (see §5.1). |
| `states` | object | ✅ | Map of state key → state node. At least one. |
| `$schema` | string | — | Ignored by the engine. |

Unknown top-level keys are **errors** (catches typos); unknown keys inside `meta` are **allowed** (renderers own them).

### 3.3 State node

| Key | Type | Meaning |
|---|---|---|
| `type` | `"atomic"` \| `"final"` | Default `"atomic"`. |
| `on` | map event → transition(s) | Event transitions. Value is one transition or an ordered list. |
| `always` | transition(s) | Eventless transitions, checked on entry (§5.4). |
| `entry` / `exit` | action(s) | Run on entering / leaving. |
| `invoke` | invoke | Async service started on entry (§5.5). Max one per state in v0.1. |
| `meta` | object | Free-form for renderers. Reserved keys: `view` (string), `history` (bool, default `true`: record this state for BACK), `back` (bool, default `true`: allow BACK while in this state). |
| `output` | JSON Pointer | **Final states only.** Value reported as the flow's output. |

Rules:
- A `final` state must not have `on`, `always` or `invoke`.
- State keys: `^[a-zA-Z][a-zA-Z0-9_]*$`.
- Event names: `^[A-Z][A-Z0-9_.]*$`. Names starting with `sdflow.` are reserved. `BACK` is allowed but has special meaning (§5.6).

### 3.4 Transition

```json
{ "target": "otp", "guard": "isValidPhone", "actions": ["track", { "type": "assign", "params": {} }] }
```

| Key | Type | Meaning |
|---|---|---|
| `target` | string? | Target state key. Omitted ⇒ **internal transition**: run actions only, no exit/entry, no history push. |
| `guard` | guard ref? | Transition is taken only if the guard returns `true`. |
| `actions` | action(s)? | Run between exit and entry. |
| `reenter` | bool | If `target` == current state: `true` ⇒ exit + entry run again (and invoke restarts). Default `false`. |

Shorthand: `"on": { "NEXT": "profile" }` ≡ `{ "target": "profile" }`.

### 3.5 References

```json
"guard": "isNewUser"
"guard": { "type": "minAttempts", "params": { "min": 3 } }
"actions": "track"
"actions": [ "track", { "type": "assign", "params": { "path": "/a", "value": 1 } } ]
```

A reference is a string (name) or `{ "type": name, "params": object }`. Params are JSON and passed to the implementation unchanged.

### 3.6 Built-in actions

Built-ins live under reserved names. They are the **only** way to change context.

| Name | Params | Effect |
|---|---|---|
| `assign` | `path` (pointer into context, required) + exactly one of `value` (JSON literal) or `from` (pointer into the **scope**, §3.8) | Sets the value. Creates intermediate objects. |
| `unset` | `path` | Removes the value at the path (no-op if missing). |
| `increment` | `path`, `by` (num, default 1) | Numeric add. Error if the existing value is not a number or null. |

### 3.7 Invoke

```json
"invoke": {
  "id": "otpRequest",
  "src": "requestOtp",
  "input": { "phone": "/context/phone", "channel": { "value": "sms" } },
  "onDone":  { "target": "otp" },
  "onError": { "target": "phone" }
}
```

| Key | Meaning |
|---|---|
| `src` | Registered service name. Required. |
| `id` | Optional. Default `"<stateKey>.<src>"`. Used in observer events. |
| `input` | Map of key → **pointer into scope** or `{ "value": literal }`. Resolved on entry. |
| `onDone` | Transition(s). `/event/output` holds the service result. |
| `onError` | Transition(s). `/event/error` holds `{ "code": string, "message": string, "data": any }`. |

### 3.8 Scope (what pointers can read)

All `from` / `input` / `output` pointers resolve against one read-only object:

```json
{ "context": { ... }, "event": { "type": "SUBMIT", "data": { ... }, "output": ..., "error": ... } }
```

- `/context/...` — current context (after earlier actions in the same step, see §5.2).
- `/event/...` — the event being processed. In `entry` actions and `invoke.input` this is the event that caused the entry.
- A pointer that resolves to nothing yields `null` (not an error). Malformed pointers are load-time errors.

---

## 4. Public Dart API

All types are exported from `package:sdflow/sdflow.dart`. Everything else is `src/` and private.

### 4.1 Parsing

```dart
/// Parses and validates the structure. Does not check registry names.
/// Throws [FlowDefinitionException] listing every issue found (not just the first).
final FlowDefinition definition = FlowDefinition.parse(Map<String, Object?> json);

final class FlowDefinitionException implements Exception {
  final List<FlowIssue> issues;
}

final class FlowIssue {
  final String path;      // JSON Pointer into the definition, e.g. /states/otp/on/VERIFY/target
  final String code;      // stable machine code, e.g. 'unknown_target'
  final String message;   // human-readable
}
```

### 4.2 Registry

```dart
// Flow* prefixes avoid clashing with Flutter's `Action` / `Guard`-like names on import.
typedef FlowGuard   = bool Function(GuardArgs args);
typedef FlowAction  = void Function(ActionArgs args);      // side effects only; cannot change context
typedef FlowService = Future<Object?> Function(ServiceArgs args);

final class FlowRegistry {
  const FlowRegistry({
    Map<String, FlowGuard> guards = const {},
    Map<String, FlowAction> actions = const {},
    Map<String, FlowService> services = const {},
  });
}

final class GuardArgs   { final JsonMap context; final FlowEvent event; final JsonMap params; }
final class ActionArgs  { final JsonMap context; final FlowEvent event; final JsonMap params; }
final class ServiceArgs { final JsonMap input; final CancellationSignal signal; }

/// Thrown by a service to produce a structured /event/error.
final class FlowServiceException implements Exception {
  final String code; final String message; final Object? data;
}
```

- `JsonMap` = `Map<String, Object?>`, always an **unmodifiable deep copy**.
- Registering a name that collides with a built-in (`assign`, `unset`, `increment`) is an `ArgumentError`.
- A guard that throws counts as `false` and is reported via `FlowObserver.onError`.
- A non-`FlowServiceException` thrown by a service becomes `{ "code": "unknown", "message": e.toString() }`.

### 4.3 Engine

```dart
final class FlowEngine {
  /// Validates every guard/action/service name against [registry].
  /// Throws [FlowDefinitionException] (codes: unknown_guard, unknown_action, unknown_service).
  FlowEngine(FlowDefinition definition, {required FlowRegistry registry, FlowObserver? observer});

  /// Rebuilds an engine from a snapshot. Throws [FlowRestoreException] if
  /// snapshot.flowId/flowVersion do not match [definition].
  factory FlowEngine.restore(FlowDefinition definition, FlowSnapshot snapshot,
      {required FlowRegistry registry, FlowObserver? observer});

  /// Enters the initial state. [input] is deep-merged over definition.context.
  /// StateError if already started.
  void start({JsonMap input = const {}});

  /// Queues an event; processed synchronously, run-to-completion.
  /// StateError if not started or disposed. Ignored (and reported) when status != active.
  void send(FlowEvent event);

  /// Sends the reserved BACK event (§5.6).
  void back();
  bool get canGoBack;

  FlowSnapshot get snapshot;            // current, immutable
  Stream<FlowSnapshot> get changes;     // broadcast; emits after each completed macrostep
  Future<void> get settled;             // completes when no invoke is in flight

  void dispose();                       // cancels in-flight invokes, closes [changes]
}

final class FlowEvent {
  const FlowEvent(this.type, {this.data = const {}});
  final String type;
  final JsonMap data;
  final Object? output;         // set only on internal sdflow.done.* events
  final FlowErrorInfo? error;   // set only on internal sdflow.error.* events
}
```

### 4.4 Snapshot

```dart
enum FlowStatus { idle, active, done, error }

final class FlowSnapshot {
  final String flowId;
  final String flowVersion;
  final FlowStatus status;
  final String? state;            // current state key (null when idle)
  final JsonMap context;
  final List<String> history;     // visited states for BACK, oldest first
  final Object? output;           // set when status == done
  final FlowErrorInfo? error;     // set when status == error
  final JsonMap? meta;            // current state's meta, for renderers

  JsonMap toJson();
  factory FlowSnapshot.fromJson(JsonMap json);
}
```

### 4.5 Observer

```dart
abstract class FlowObserver {
  void onTransition(String? from, String to, FlowEvent event) {}
  void onUnhandled(String state, FlowEvent event) {}
  void onInvokeStart(String invokeId, JsonMap input) {}
  void onInvokeEnd(String invokeId, {Object? output, FlowErrorInfo? error}) {}
  void onError(FlowErrorInfo error) {}      // guard/action threw, loop limit, etc.
  void onDone(Object? output) {}
}
```

The observer must never be able to change engine state. If it throws, the engine catches and ignores the exception, so analytics can never break a flow.

---

## 5. Execution semantics (normative)

### 5.1 Start
1. `context = deepMerge(definition.context, input)`: objects merge recursively, anything else from `input` wins.
2. Enter `initial` with event `{ "type": "sdflow.init" }` (§5.3). Status → `active`.

### 5.2 Processing an event (macrostep)
Events are processed **one at a time**. An event sent from inside an action (or observer) is queued and processed after the current macrostep completes.

For event `E` in state `S`:
1. Candidates = `S.on[E.type]` in declared order. If none: `onUnhandled`, stop (no snapshot emitted).
2. Take the **first** candidate whose guard passes (or that has no guard). If none pass: `onUnhandled`, stop.
3. If the transition is **internal** (no `target`): run its actions → step 6.
4. Otherwise: run `S.exit` → cancel `S`'s invoke → run transition actions → push `S` to history (§5.6) → enter target (§5.3).
5. Actions run **in declared order**. Each `assign` is visible to later actions in the same step.
6. Emit one snapshot on `changes`.

### 5.3 Entering a state `T` (with triggering event `E`)
1. Set current = `T`.
2. Run `T.entry`.
3. If `T` is `final`: status → `done`, output = resolve(`T.output`), `onDone`. Stop processing further queued events.
4. Evaluate `T.always` (§5.4). If one is taken, it is a normal transition from `T` (exit, actions, history push, enter). `T.invoke` does **not** start.
5. Else if `T.invoke`: resolve input, start the service (§5.5).

### 5.4 Eventless transitions
- Checked on entry, and again after every internal transition in the state (its actions may have changed context).
- First passing candidate wins. If none pass, the state stays (`always` is not an error).
- **Loop limit:** more than 100 consecutive `always` transitions in one macrostep ⇒ status `error`, code `always_loop`.
- A state left through an `always` transition is **not** pushed to history, so decision states are invisible to BACK.

### 5.5 Invoked services
- Started on entry, after `entry` actions.
- On completion, the engine queues an internal event `sdflow.done.<invokeId>` (with `output`) or `sdflow.error.<invokeId>` (with `error`). These map to `onDone` / `onError`.
- If the state was exited before completion, the result is **discarded** and `ServiceArgs.signal` was already cancelled.
- `onError` missing and the service fails ⇒ status `error`, `onError` observer call. The flow does not crash the app.
- On **restore** into a state that has an invoke, the invoke **restarts**. Services must be idempotent or check context; this is documented as a host-app responsibility.

### 5.6 History and BACK
- A **history push** happens when leaving state `S` for a different state through an external event transition, unless `S.meta.history == false` (use it for transient loading states) or the transition is an `always` transition.
- **Stack truncation:** when entering a state `T` that is already in history, history is cut to the entries before `T`'s last occurrence. This keeps history a clean stack: `phone → otp → RESEND → sendingOtp → otp` leaves history `[phone]`, so BACK goes to `phone`, not to `otp` again.
- `BACK` resolution order:
  1. If the current state defines `on.BACK`, use it like any other event (author override).
  2. Else, if the current state's `meta.back == false` or history is empty: unhandled.
  3. Else: pop the last history entry `H` and transition to `H`. Exit/entry actions run. **Context is not rolled back.** No history push for this transition.
- `canGoBack` is true exactly when step 1 (`on.BACK` defined; guards not evaluated) or step 3 would apply.

### 5.7 Errors summary

| Situation | When | Result |
|---|---|---|
| Malformed JSON shape, unknown target, bad pointer, bad names | `parse` | `FlowDefinitionException` |
| Unknown guard/action/service name | `FlowEngine(...)` | `FlowDefinitionException` |
| Guard throws | runtime | treated as `false`, `onError` with code `guard_failed` |
| Named action throws | runtime | remaining actions still run, `onError` with code `action_failed` |
| Service returns a non-JSON value | runtime | handled as a service error with code `invalid_output` |
| Service throws something other than `FlowServiceException` | runtime | service error with code `unknown` |
| `assign`/`increment` type conflict (e.g. path through a string, increment a string) | runtime | status `error`, code `assign_conflict` |
| Service fails without `onError` | runtime | status `error` |
| `always` loop > 100 | runtime | status `error`, code `always_loop` |
| Snapshot id/version mismatch | `restore` | `FlowRestoreException` |

Once status is `done` or `error`, `send` is ignored and reported via `onUnhandled`.

---

## 6. Validation rules (load time)

Each rule has a stable `code`. That makes them part of the public contract and the conformance suite.

| Code | Rule |
|---|---|
| `unsupported_version` | `sdflow` ≠ 1 |
| `invalid_value` | Wrong JSON type, or a value outside the allowed set (e.g. `type: "middle"`) |
| `missing_field` | A required key is absent |
| `unknown_field` | Unknown key outside `meta` / `params` |
| `invalid_name` | State, event or ref name fails its regex |
| `reserved_event` | Author uses `sdflow.*` as an event name |
| `unknown_initial` | `initial` is not a state key |
| `unknown_target` | A transition target is not a state key |
| `invalid_pointer` | Not a valid RFC 6901 pointer, or wrong root (`/context` or `/event`) |
| `final_has_transitions` | A final state has `on`, `always` or `invoke` |
| `output_on_non_final` | `output` set on an atomic state |
| `builtin_params` | A built-in action has missing or invalid params |
| `unreachable_state` | **Warning** (reported in `definition.warnings`, not thrown) |
| `no_final_state` | **Warning** |
| `unknown_guard` / `unknown_action` / `unknown_service` | Engine construction only |

---

## 7. Conformance suite

Location: `conformance/` at repo root, **language-neutral JSON**, so ports (TypeScript, Kotlin, Swift) and server-side validators can share it.

```json
{
  "name": "guard falls through to second candidate",
  "definition": { "...": "a full flow definition" },
  "registry": { "guards": { "isNewUser": false } },
  "start": { "input": {} },
  "steps": [
    { "send": { "type": "NEXT" }, "expect": { "state": "done", "status": "done" } }
  ]
}
```

- `registry` uses **stub semantics**: a guard maps to a fixed bool, a service maps to `{ "resolve": json }` or `{ "reject": { "code": "..." } }`, and actions are recorded calls.
- An expect can assert `state`, `status`, `context` (deep equal), `history`, `output`, `actionsCalled` (ordered names) or `issues` (for definitions that should fail validation, by `code` + `path`).
- Target for v0.1: **at least one fixture for every normative rule in §5 and every code in §6.**

---

## 8. Package layout

```
sdflow/                      (repo root, pub workspace)
├─ pubspec.yaml              (workspace: [packages/sdflow])
├─ SPEC.md                   (this file)
├─ schema/flow.schema.json   (JSON Schema draft 2020-12 for §3)
├─ conformance/*.json
└─ packages/sdflow/
   ├─ lib/sdflow.dart        (exports only)
   ├─ lib/src/definition/    (parse, validate, model)
   ├─ lib/src/engine/        (engine, scope, history, invoke)
   ├─ lib/src/json_pointer.dart
   ├─ test/                  (unit + conformance runner)
   ├─ example/main.dart      (signup flow from §3.1, console)
   ├─ CHANGELOG.md · LICENSE · README.md
   └─ analysis_options.yaml  (package:lints/recommended + strict-casts/inference/raw-types)
```

Runtime dependencies: **none**. Dev: `test`, `lints`.

---

## 9. v0.1 release checklist

- [ ] Every normative rule in §5 and every code in §6 has a passing conformance fixture
- [ ] `schema/flow.schema.json` accepts every valid fixture and rejects every invalid one (checked in CI)
- [ ] 100% of the public API has dartdoc; `dart doc` produces no warnings
- [ ] `dart analyze --fatal-infos` is clean; `dart format` is clean
- [ ] `pana` score 160/160 locally
- [ ] `example/` runs the §3.1 flow end-to-end with stubbed services
- [ ] Line coverage ≥ 90% on `lib/src/engine`
- [ ] README: 60-second quick start, the XState-compatibility statement, and what sdflow is *not*
- [ ] CHANGELOG and LICENSE in place; version `0.1.0`; publish with `dart pub publish --dry-run` passing first

---

## 10. Open decisions (before writing code)

| # | Decision | Default if undecided |
|---|---|---|
| D1 | Final package name | Check pub.dev; avoid `flow`/`workflow` collisions |
| D2 | License | BSD-3-Clause (Dart ecosystem norm) |
| D3 | XState fidelity: strict subset vs superset | **Superset with a documented "strict XState" export** that strips sdflow keys |
| D4 | Where event payload lives: `event.data.x` vs `event.x` (XState style) | `event.data` (avoids collisions with `type`) |
| D5 | Should context roll back on BACK? | **No** in v0.1; revisit with forms in 0.3 |
| D6 | Verified publisher domain | Publish under personal account first; move to a verified publisher later |
| D7 | Expression language for 0.3 (CEL subset vs JSONLogic vs custom) | Decide after 0.2, with a spike |

---

## 11. Before any code: ownership

Build this on a personal GitHub account, personal hardware and personal time. Do not use any employer code, payloads or naming. Confirm your employment agreement's IP clause, and get written clearance if it is ambiguous.

---

## 12. Flutter binding — `sdflow_flutter` (milestone 0.2)

A separate package. It holds no flow logic: it renders whatever the engine's snapshot
says, and turns user navigation into engine events.

### 12.1 API

```dart
typedef FlowViewBuilder = Widget Function(BuildContext context, FlowStep step);

FlowNavigator(
  engine: engine,                 // started by the caller; not disposed by the widget
  views: {'phone_entry': (context, step) => PhoneScreen(step), ...},
  fallback: (context, step) => ..., // optional: state with no view, or an unknown view
  pageBuilder: (config) => MaterialPage(key: config.key, name: config.name,
      canPop: config.canPop, child: config.child), // optional; see rule 8
  onDone: (output) => ...,        // called once when status becomes done
  onError: (error) => ...,        // called once when status becomes error
)

final class FlowStep {            // what a view sees; also FlowStep.of(context)
  FlowEngine get engine;
  String get state;               // the state this page renders
  FlowSnapshot get snapshot;      // the latest snapshot
  bool get isCurrent;
  JsonMap get context;
  JsonMap get meta;               // this state's meta (not the current state's)
  bool get canGoBack;
  void send(String type, [JsonMap data = const {}]);
  void back();
}
```

Core addition: `FlowDefinition.metaOf(String state)` returns a state's `meta`.

### 12.2 Rendering rules (normative)

1. **Pages = `[...snapshot.history, snapshot.state]`.** One `Page` per state, keyed by
   the state key, so Flutter keeps widget state for steps still on the stack and animates
   pushes and pops.
2. **View lookup:** `meta.view` → `views[view]`. If the state has no `view`, or the name
   is not registered: `fallback`, else an `ErrorWidget` naming the state and view.
3. **Back is owned by the engine.** The top page's `canPop` equals `engine.canGoBack`.
   When the user pops it (iOS swipe, AppBar back, `Navigator.maybePop`, Android system
   back), the widget calls `engine.back()` and rebuilds from the new snapshot. Pages are
   never removed by the widget itself.
4. **System back** reaches the flow's nested `Navigator` through `NavigatorPopHandler`.
   With a single page, system back goes to the parent route (leaves the flow).
   *Known limit:* an author-defined `on.BACK` on the first step is not reachable through
   system back in 0.2.
5. **Rebuilds:** the widget listens to `engine.changes`. Views read
   `FlowStep.of(context)`, which updates on every snapshot.
6. The widget never starts or disposes the engine. Building with an idle engine is a
   programming error (assert).
7. **Ending without a view:** when the flow is no longer active and its current state has
   no `meta.view` (typical for `final` states), the last pages stay on screen, with back
   disabled, until the host reacts to `onDone` / `onError`. No error page is shown.
8. **No design system.** The binding imports only `flutter/widgets.dart`. Material and
   Cupertino now ship as separate packages (`material_ui`, `cupertino_ui`) whose classes
   differ from the deprecated `flutter/material.dart` ones, so a hard-coded page type would
   ignore the app's theme. The app passes its page type through `pageBuilder`; the default
   is a plain slide page with no back swipe.
