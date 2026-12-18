# sdflow — Core Specification

> `sdflow` = "server-driven flow".
> Status: **v0.9** (stores, §5.9; subflows, §3.7; command line, §13; A2UI screens, §12; delayed transitions, §3.12; nested states, §3.11; forms, §3.10; guard expressions, §3.9) · Packages: `sdflow` (pure Dart, zero dependencies), `sdflow_flutter` (§11), `sdflow_a2ui` (§12) and `sdflow_cli` (§13) · Dart SDK `^3.6.0` (`sdflow_a2ui`: 3.13)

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
| Forms and field validation | ✅ 0.3 (§3.10) |
| Multi-select fields (`type: array`) | 0.3.x |
| Nested (compound) states | ✅ 0.4 (§3.11) |
| Parallel states | Not scheduled |
| Delayed transitions (`after`) | ✅ 0.5 (§3.12) |
| History pseudo-states | Later |
| A2UI screens (`sdflow_a2ui`) | ✅ 0.6 (§12) |
| Stac adapter | After Stac 2.0 is stable |
| CLI (`validate`, `simulate`, graph export) | ✅ 0.7 (§13) |
| Subflows: a flow running another flow | ✅ 0.8 (§3.7) |
| State shared by flows (a cart, a session) | ✅ 0.9 (§5.9) |

---

## 2. Design principles

1. **XState-compatible shape.** Definitions follow the XState v5 JSON config shape (`id`, `initial`, `context`, `states`, `on`, `entry`, `exit`, `invoke`, `always`, `type: "final"`, `meta`). Guards, actions and services are **referenced by name**, never sent as code. sdflow-specific data lives in `meta` or in documented extension keys so a definition stays readable by XState tooling.
2. **Data, not code.** The server can only *reference* behaviour the host app registered. No URLs or scripts execute. Guard expressions (§3.9) only compare values the flow already holds: no loops, functions, side effects or I/O, and their size is capped.
3. **Deterministic.** Given the same definition, registry, store values (§5.9), snapshot and event, the engine always produces the same result (run-to-completion, one event at a time).
4. **JSON-only state.** Context is a JSON value tree (`null`, `bool`, `num`, `String`, `List`, `Map<String, Object?>`). Paths use **JSON Pointer (RFC 6901)**.
5. **Instance-scoped.** No singletons or global registries. Every engine gets its own registry.
6. **Fail loudly at load, never at runtime.** Every reference (target, guard, action, service, subflow, store) is checked when the engine is constructed.

---

## 3. Definition format

### 3.1 Example

```json
{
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
| `initial` | string | ✅ | Key of the first state. Must be a top-level state. |
| `context` | object | — | Initial context. Default `{}`. Merged with `start(input:)` (see §5.1). |
| `states` | object | ✅ | Map of state key → state node. At least one. States may nest (§3.11). |
| `$schema` | string | — | Ignored by the engine. |

Unknown top-level keys are **errors** (catches typos); unknown keys inside `meta` are **allowed** (renderers own them).

### 3.3 State node

| Key | Type | Meaning |
|---|---|---|
| `type` | `"atomic"` \| `"compound"` \| `"final"` | Default `"compound"` if `states` is present, else `"atomic"`. |
| `states` | map key → state node | Child states; makes the state compound (§3.11). Non-empty. |
| `initial` | string | **Compound states only, required.** Key of the child entered first. |
| `onDone` | transition(s) | **Compound states only.** Taken when a `final` child is entered (§3.11). |
| `on` | map event → transition(s) | Event transitions. Value is one transition or an ordered list. |
| `always` | transition(s) | Eventless transitions, checked on entry (§5.4). |
| `after` | map delay → transition(s) | Delayed transitions (§3.12). Not on final states. |
| `entry` / `exit` | action(s) | Run on entering / leaving. |
| `invoke` | invoke | Async service, or another flow, started on entry (§3.7, §5.5). Max one per state. Atomic states only. |
| `form` | form | Fields checked when the form's event arrives (§3.10). Atomic states only, and not with `invoke.flow`. |
| `meta` | object | Free-form for renderers. Reserved keys: `view` (string), `history` (bool, default `true`: record this state for BACK), `back` (bool, default `true`: allow BACK while in this state). On a compound state, a `false` `history` or `back` applies to every state inside it. |
| `output` | JSON Pointer | **Final states only.** The flow's output (top-level final), or the `/event/output` of the parent's `onDone` (nested final). |

Rules:
- A `final` state must not have `on`, `always`, `after`, `invoke` or `states`.
- State keys: `^[a-zA-Z][a-zA-Z0-9_]*$`, **unique across the whole definition** at every depth.
- Event names: `^[A-Z][A-Z0-9_.]*$`. Names starting with `sdflow.` are reserved. `BACK` is allowed but has special meaning (§5.6).

### 3.4 Transition

```json
{ "target": "otp", "guard": "isValidPhone", "actions": ["track", { "type": "assign", "params": {} }] }
```

| Key | Type | Meaning |
|---|---|---|
| `target` | string? | Target state key, at any depth (§3.11). Omitted ⇒ **internal transition**: run actions only, no exit/entry, no history push. |
| `guard` | guard ref or expression? | Transition is taken only if the guard returns `true`. A string or an object with `type`/`params` is a registered guard (§3.5); anything else is an expression (§3.9). `null` means no guard. |
| `actions` | action(s)? | Run between exit and entry. |
| `reenter` | bool | If `target` is the state that declares the transition (or inside it): `true` ⇒ that state is exited and entered again (its invoke restarts; a compound state starts again at its `initial` child). `false` with `target` == that state ⇒ internal transition. Default `false`. |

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

Built-ins live under reserved names. They are the **only** way to change context, or a store (§5.9).

| Name | Params | Effect |
|---|---|---|
| `assign` | `path` (pointer into context, required) + exactly one of `value` (JSON literal) or `from` (pointer into the **scope**, §3.8) | Sets the value. Creates intermediate objects. |
| `unset` | `path` | Removes the value at the path (no-op if missing). |
| `increment` | `path`, `by` (num, default 1) | Numeric add. Error if the existing value is not a number or null. |

Each also takes an optional `store` (a store name, `^[a-zA-Z][a-zA-Z0-9_]*$`): `path` is
then a pointer into that store instead of context (§5.9):

```json
{ "type": "assign", "params": { "store": "cart", "path": "/items", "from": "/event/output/items" } }
```

Any other param is `builtin_params` (0.9; older engines ignored unknown params, so an 0.8
engine writes a store-writing action into context instead).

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
| `src` | Registered service name. Exactly one of `src` and `flow`. |
| `flow` | The `id` of another flow given to the engine, run as a **subflow** (below). |
| `id` | Optional. Default `"<stateKey>.<src>"` or `"<stateKey>.<flow>"`. Used in observer events. |
| `input` | Map of key → **pointer into scope** or `{ "value": literal }`. Resolved on entry. |
| `onDone` | Transition(s). `/event/output` holds the service result, or the subflow's `output`. |
| `onError` | Transition(s). `/event/error` holds `{ "code": string, "message": string, "data": any }`. |

**Subflows.** With `flow`, entering the state runs another flow, given to the engine at
construction (§4.3), the way it would call a service:

```json
"address": {
  "invoke": {
    "flow": "add_address",
    "input": { "postcode": "/context/postcode" },
    "onDone": { "target": "payment", "actions": { "type": "assign", "params": { "path": "/address", "from": "/event/output" } } },
    "onError": { "target": "cart" }
  },
  "on": { "CANCEL_CHECKOUT": "cart" }
}
```

- The subflow starts with the resolved `input` as its start input (§5.1). It sees only its
  own context; the parent sees only its `output`.
- While it runs, its steps take the invoking state's place: events and BACK reach it first
  (§5.2, §5.6), and renderers draw its states instead (§11.2). The invoking state can't
  have a `form`, and its `meta.view` is drawn only if the subflow ends and no `onDone` or
  `onError` candidate passes: the flow then stays in it with no subflow running, as after
  a service (warning `unused_view`).
- A subflow can run subflows. A flow that would run itself, through any chain, is rejected
  at load (`flow_cycle`), so nesting is bounded by the number of flows.
- The server can only compose flows out of what the app registered: a subflow's guards,
  actions and services are checked against the same registry.

### 3.8 Scope (what pointers can read)

All `from` / `input` / `output` pointers resolve against one read-only object:

```json
{ "context": { ... }, "event": { "type": "SUBMIT", "data": { ... }, "output": ..., "error": ... }, "store": { "cart": { ... } } }
```

- `/context/...` — current context (after earlier actions in the same step, see §5.2).
- `/event/...` — the event being processed. In `entry` actions and `invoke.input` this is the event that caused the entry.
- `/store/<name>/...` — the store `<name>` (§5.9), with earlier writes in the same step. A name that is not a store name is `invalid_pointer` at parse; a store the registry lacks is `unknown_store` at construction.
- A pointer that resolves to nothing yields `null` (not an error). Malformed pointers are load-time errors.

### 3.9 Guard expressions

A guard may be an expression in a **strict subset of [JSONLogic](https://jsonlogic.com)**:

```json
{ "target": "guardian", "guard": { "<": [{ "var": "context.age" }, 18] } }
```

Any expression sdflow accepts gives the same result in a standard JSONLogic library
whenever sdflow reports no error. sdflow is stricter: where JSONLogic would coerce types,
sdflow reports an error.

**Shape.** An expression is a JSON literal (`null`, boolean, number, string), an array
of expressions (evaluated element by element), or an object with **exactly one** key,
the operator, whose value is the argument array. A single non-array value is one
argument: `{"!": x}` ≡ `{"!": [x]}`. Expressions are evaluated against the scope (§3.8).

| Operator | Arguments | Result |
|---|---|---|
| `var` | 1 dot path | The value at the path, or `null`. Paths start with `context`, `event` or `store.<name>` (§5.9), e.g. `event.data.items.0`. A numeric segment indexes an array (no leading zeros). Reading through a string or number gives `null`. No default-value form. |
| `missing` | 1+ dot paths | The list of paths whose value is `null`, absent or `""`. |
| `==`, `!=` | 2 | Equality. If either side is `null`: true only when both are. Otherwise both must be booleans, both numbers or both strings. `1 == 1.0`. |
| `<`, `<=` | 2 or 3 | `a < b`, or `a < b && b < c` (between). |
| `>`, `>=` | 2 | `a > b`. |
| (ordering) | | All numbers, or all strings (compared by UTF-16 code units). |
| `and`, `or` | 1+ | Booleans only. Evaluated left to right, stopping at the first `false` (`and`) or `true` (`or`). |
| `!` | 1 | A boolean, negated; or a list: `true` when it is empty, so `{"!": {"missing": [...]}}` reads "nothing is missing". |
| `in` | 2 | A scalar in a list (an element equal to it, never a type error), or a string inside a string. |

**At load** (`FlowDefinition.parse`), with the guard's path:

- An unknown operator: `unknown_operator`. A wrong argument count: `invalid_arity`.
- A `var` / `missing` argument that is not a dot path rooted at `context`, `event` or `store.<name>`: `invalid_pointer`. In a form rule (§3.10), a path into a store is `invalid_pointer` too, so a form checks the same way with or without an engine.
- An object with zero or several keys: `invalid_value`.
- Literal types that can never work, e.g. `{"<": [{"var": "context.age"}, true]}`, or a
  guard whose result is not a boolean (such as a bare `missing`): `type_mismatch`.
- More than 256 nodes or nesting deeper than 32: `expression_too_large`, reported at the guard itself.

**At runtime**, a value of the wrong type (`"18" < 18`, `and` on a string, a guard whose
`var` holds a string) makes the guard **false** and reports `onError` with code
`expression_failed`. The flow keeps running and the next candidate is tried.

### 3.10 Forms

A state may have a `form`: fields the engine checks when the form's event arrives, and
saves into context when they pass. See [RFC 0002](docs/rfcs/0002-forms.md) for the
reasoning.

```json
"profile": {
  "meta": { "view": "form", "title": "About you" },
  "form": {
    "fields": {
      "name":     { "type": "string", "title": "Full name", "required": true, "maxLength": 80, "bind": "/name" },
      "postcode": { "type": "string", "required": true, "pattern": "^[0-9]{5}$", "maxLength": 5,
                    "bind": "/address/postcode", "messages": { "pattern": "Use 5 digits" } },
      "age":      { "type": "integer", "minimum": 13, "maximum": 120, "bind": "/age" },
      "terms":    { "type": "boolean", "required": true, "const": true }
    },
    "rules": [
      { "check": { "!=": [{ "var": "event.data.name" }, "admin"] }, "field": "name", "message": "Pick another name" }
    ]
  },
  "on": { "SUBMIT": "done" }
}
```

| `form` key | Type | Meaning |
|---|---|---|
| `event` | event name | The event that submits the form. Default `SUBMIT`. Not `BACK`. |
| `fields` | object, ≥ 1 | Field name (`^[a-zA-Z][a-zA-Z0-9_]*$`) → field. Key order is display order. |
| `rules` | list | `{check, field?, message}`: `check` is a guard expression (§3.9), `field` names a field of this form (omit for a form-wide rule). |

| Field keyword | Applies to | Meaning |
|---|---|---|
| `type` | all, required | `string`, `number`, `integer` or `boolean`. `integer` is a number with no fraction (`2.0` passes). |
| `required` | all | Empty is an error. Empty means missing, `null` or `""`. |
| `minLength`, `maxLength` | string | Length in Unicode code points, inclusive. |
| `pattern` | string | ECMAScript regular expression, **not anchored**: write `^…$`. Requires `maxLength`. |
| `minimum`, `maximum` | number, integer | Inclusive bounds. |
| `enum` | string, number, integer | A non-empty list of values of the field's type; the value must be one of them. |
| `const` | all | The value must equal this one (e.g. a terms checkbox must be `true`). |
| `title`, `description` | all | Annotations for renderers. The engine ignores them. |
| `bind` | all | A JSON Pointer into context, as in `assign`'s `path` (`/address/postcode`). Valid values are saved there. |
| `messages` | all | Error code → text, for the field codes below. Optional; apps can localise by code instead. |

**Submitting.** When the form's event arrives while the state is current:

1. **Fields** are checked against `event.data`, in field order. An empty optional field
   passes. Otherwise checks run in this order and the **first failure per field** is
   reported: `required`, `type`, `minLength`, `maxLength`, `pattern`, `minimum`,
   `maximum`, `enum`, `const`. Values are **never coerced**: `"17"` is not an integer.
   Keys in `event.data` that are not fields are ignored.
2. **Rules** run in order, only if every field passed. A rule whose `check` is false adds
   error `rule` with its `message` to its `field` (or to `""` for a form-wide rule); a
   field keeps its first error. A rule that meets a value of the wrong type counts as
   false and reports `expression_failed`, as a guard does.
3. **Invalid:** no transition, no actions, no binding. The snapshot's `formErrors` is set
   (field name → `{code, message?}`; `message` is the field's `messages[code]` or the
   rule's message), `onFormInvalid` is called, and a snapshot is emitted.
4. **Valid:** `formErrors` is cleared, then each bound field is written to context. An
   empty optional field **removes** its bound value. Then transitions are selected as for
   any event (§5.2), so guards and actions already see the saved values. If no transition
   matches, the values stay saved.

Field error codes: `required`, `type`, `minLength`, `maxLength`, `pattern`, `minimum`,
`maximum`, `enum`, `const`, `rule`.

`formErrors` is cleared whenever a state is entered (including through BACK). Other
events in the state leave it as it is.

**Prefill.** `FlowForm.initialValues(context)` reads each bound field's current context
value, so a form reached again through BACK shows what was entered (D5).

### 3.11 Nested states

A state with `states` is a **compound state**: a section of the flow. See
[RFC 0003](docs/rfcs/0003-nested-states.md) for the reasoning.

```json
"kyc": {
  "meta": { "title": "Verify identity" },
  "initial": "kycPhone",
  "on": { "CANCEL": "cancelled" },
  "onDone": { "target": "checkout", "actions": [{ "type": "assign", "params": { "path": "/kyc", "from": "/event/output" } }] },
  "states": {
    "kycPhone":  { "meta": { "view": "phone" },  "on": { "SUBMIT": "kycOtp" } },
    "kycOtp":    { "meta": { "view": "otp" },    "on": { "VERIFY": "kycDone" } },
    "kycDone":   { "type": "final", "output": "/context/kycResult" }
  }
}
```

- The flow is always in exactly one **leaf** (an atomic or final state) and in every
  compound state that contains it. `snapshot.state`, `history`, observer callbacks and
  Flutter pages use leaf keys only.
- State keys are unique across the definition, so a `target` names any state, at any
  depth. A target inside another section is entered directly, without passing through
  that section's `initial` child.
- Events a leaf does not handle **bubble** to the compound states above it (§5.2). A
  section declares a shared transition, such as `CANCEL`, once.
- Entering a `final` child of compound state `P` means `P` is **done**: `P.onDone` is
  selected like an eventless transition from `P` (§5.3), with `/event/output` set to the
  child's `output`. A top-level `final` state ends the flow.
- Only atomic states have `invoke` and `form`; only compound states have `initial` and
  `onDone`. Parallel states and history pseudo-states are not supported.
- `definition.pathOf(state)` and `parentOf(state)` (§4.1) let renderers find the sections
  a step is in, e.g. to draw a stepper from a section's `meta`.

---

### 3.12 Delayed transitions

A non-final state may have `after`: transitions taken when the state has been active
for a delay. See [RFC 0004](docs/rfcs/0004-delayed-transitions.md) for the reasoning.

```json
"otp": {
  "after": {
    "30000":  { "actions": [{ "type": "assign", "params": { "path": "/canResend", "value": true } }] },
    "300000": "expired"
  },
  "on": { "VERIFY": "verifying" }
}
```

- A delay is a positive whole number of milliseconds written as a string, `"1"` to
  `"2147483647"` (about 24.8 days), with no leading zeros.
- The value is ordinary transition(s) (§3.4): guarded lists, internal (targetless)
  transitions and `reenter` all work. Atomic and compound states may have `after`.
- Timers start when the state is entered and are cancelled when it is exited, so a
  timer never outlives its state (§5.8). They do not repeat.
- `snapshot.timers` lists the running timers with their due times, so a restored flow
  keeps its deadlines and views can draw countdowns.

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

definition.stateKeys;       // every state key, parents before children
definition.metaOf(state);   // a state's meta
definition.formOf(state);   // a state's FlowForm, or null (§3.10)
definition.pathOf(state);   // [outermost section, ..., state] (§3.11)
definition.parentOf(state); // the containing compound state, or null
definition.stores;          // stores this flow names, not its subflows (§5.9)
definition.writtenStores;   // the ones among them it writes

final class FlowForm {
  String get event;
  List<FlowField> get fields;            // in order
  JsonMap initialValues(JsonMap context); // bound fields' current values
  // Runs the field checks and rules without an engine, e.g. while the user types.
  Map<String, FieldError> validate(JsonMap values, {JsonMap context = const {}});
}

final class FlowField {
  String get name; String get type; bool get isRequired;
  String? get title; String? get description; String? get bind;
  JsonMap get schema;                     // the field's raw keywords
}

final class FieldError { final String code; final String? message; }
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
    Map<String, FlowStore> stores = const {},   // §5.9
  });
}

/// A JSON object the app owns and flows share (§5.9). Several engines and
/// registries may hold the same store.
final class FlowStore {
  FlowStore(JsonMap initial, {bool writable = true}); // ArgumentError if not JSON
  final bool writable;            // false: a flow that writes it fails to load
  JsonMap get value;              // unmodifiable deep copy
  Stream<JsonMap> get changes;    // once per change: each set, each macrostep that wrote it
  void set(JsonMap value);        // replaces the value with a copy; flows that read it react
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
  /// Validates every guard/action/service name against [registry], and every
  /// subflow (§3.7) reachable from [definition] against [flows], recursively.
  /// Throws [FlowDefinitionException] (codes: unknown_guard, unknown_action,
  /// unknown_service, unknown_flow, flow_cycle, unknown_store, read_only_store);
  /// a subflow's issues have its own
  /// paths and name it in the message. [ArgumentError] if two flows share an id.
  /// [now] is the clock for delayed transitions (§3.12); default: system clock, UTC.
  FlowEngine(FlowDefinition definition, {required FlowRegistry registry, FlowObserver? observer,
      DateTime Function() now, Iterable<FlowDefinition> flows = const []});

  /// Rebuilds an engine, and any running subflow, from a snapshot. Throws
  /// [FlowRestoreException] if a level's flowId/flowVersion do not match its definition.
  factory FlowEngine.restore(FlowDefinition definition, FlowSnapshot snapshot,
      {required FlowRegistry registry, FlowObserver? observer, DateTime Function() now,
      Iterable<FlowDefinition> flows = const []});

  final Map<String, FlowDefinition> flows;  // the subflows it may run, by id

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
  Future<void> get settled;             // completes when no invoke is in flight, in any subflow either (does not wait for timers)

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
  final String? state;            // current leaf state key (null when idle)
  final JsonMap context;
  final List<String> history;     // visited leaf states for BACK, oldest first
  final Object? output;           // set when status == done
  final FlowErrorInfo? error;     // set when status == error
  final JsonMap? meta;            // current state's meta, for renderers
  final Map<String, FieldError> formErrors; // last rejected submit (§3.10), else empty
  final List<FlowTimer> timers;   // running delayed transitions (§3.12), in firing order
  final FlowSnapshot? child;      // the running subflow's snapshot (§3.7), recursively; JSON key "child", omitted when null

  JsonMap toJson();
  factory FlowSnapshot.fromJson(JsonMap json);
}

final class FlowTimer {
  final String state;   // the state whose `after` entry this is
  final int delay;      // milliseconds, as in the definition
  final DateTime due;   // UTC; JSON: ISO 8601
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
  void onFormInvalid(String state, Map<String, FieldError> errors) {}
  void onDone(Object? output) {}
  FlowObserver child(String invokeId, String flowId) => this;   // receives a subflow's notifications
  void onSubflowStart(String invokeId, String flowId, JsonMap input) {}
  void onSubflowEnd(String invokeId, {Object? output, FlowErrorInfo? error}) {} // not for a cancelled subflow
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

For event `E` with active leaf `L`:
0. If `L` has a `form` and `E.type` is its event, submit it (§3.10). If it is invalid, stop.
1. For `S` = `L`, then each compound state containing it, innermost first: candidates = `S.on[E.type]` in declared order; take the **first** whose guard passes (or that has no guard). The first `S` with such a candidate is the transition's **source**. If no level has one: `onUnhandled`, stop (no snapshot emitted).
2. If the transition is **internal** (no `target`, or `target` is the source and `reenter` is not `true`): run its actions → step 6.
3. Otherwise find the **domain**: the source itself if the target is the source or inside it and `reenter` is not `true`; else the deepest compound state containing both the source and the target (none if only the top level does).
4. Run `exit` of every active state below the domain, innermost first (a leaf's invoke is cancelled when it exits) → run transition actions → push `L` to history (§5.6) → enter the target (§5.3).
5. Actions run **in declared order**. Each `assign` is visible to later actions in the same step.
6. Emit one snapshot on `changes`.

**With a running subflow** (§3.7), `E` goes to the deepest running flow first and is
processed there by steps 0–5. If no level of that flow takes it, it **bubbles** to the
flow above, starting at its invoking state, and so on to the root. Only if no flow takes it
is `onUnhandled` called, once, by the flow where it started. A rejected form submit stops in
the flow that has the form. Timers and service results go to the flow that started them.
Each macrostep emits one snapshot of the root, whichever flow changed.

### 5.3 Entering a state `T` (with triggering event `E`)
The states entered are those from below the domain (§5.2) down to `T`, then, while the
last one is compound, its `initial` child. The last one, `L`, is a leaf.
1. Set current = `L`. Clear `formErrors`.
2. Run `entry` of each entered state, outermost first.
3. If `L` is a top-level `final` state: status → `done`, output = resolve(`L.output`), `onDone`. Stop processing further queued events.
4. If `L` is a `final` child of compound state `P`: select from `P.onDone` (guards apply) with event `sdflow.done.state.P`, whose `/event/output` is resolve(`L.output`). If one passes, take it as an eventless transition from `P` (§5.4) and stop. Otherwise go to step 5; the flow stays in `L`, and events still bubble to `P` and above.
5. Evaluate eventless transitions (§5.4). If one is taken, `L.invoke` does **not** start.
6. Else if `L.invoke`: resolve input, start the service or subflow (§5.5).

Timers (§5.8) start for each entered state in step 2's order, after its entry actions;
a state exited again in the same macrostep cancels them, so it ends with none.

### 5.4 Eventless transitions
- Checked on entry, and again after every internal transition (its actions may have changed context): the leaf's `always` first, then each containing compound state's, innermost first. The `always` of a state is its source.
- First passing candidate wins. If none pass, the state stays (`always` is not an error).
- Checked again after a store a flow reads changes (§5.9).
- **Loop limit:** more than 100 `always` and `onDone` transitions in one macrostep ⇒ status `error`, code `always_loop`.
- A state left through an `always` or `onDone` transition is **not** pushed to history, so decision states and finished sections are invisible to BACK.

### 5.5 Invoked services
- Started on entry, after `entry` actions.
- On completion, the engine queues an internal event `sdflow.done.<invokeId>` (with `output`) or `sdflow.error.<invokeId>` (with `error`). These map to `onDone` / `onError`.
- If the state was exited before completion, the result is **discarded** and `ServiceArgs.signal` was already cancelled.
- `onError` missing and the service fails ⇒ status `error`, `onError` observer call. The flow does not crash the app.
- On **restore** into a state that has an invoke, the invoke **restarts**. Services must be idempotent or check context; this is documented as a host-app responsibility.

**Subflows** (§3.7) follow the same rules, with these differences:
- The subflow is entered at once, inside the parent's macrostep (§5.1 with the resolved
  input). When it reaches a top-level `final` state or fails, the parent selects from
  `onDone` with `sdflow.done.<invokeId>` (`/event/output` is the subflow's output) or from
  `onError` with `sdflow.error.<invokeId>`, **in the same macrostep**, so no snapshot shows a
  finished subflow. This counts toward the loop limit (§5.4). A subflow that ends while
  starting moves the parent on before `start` or the triggering `send` returns.
- Leaving the invoking state for any reason (a parent timer, an event the parent takes,
  BACK out of the subflow) stops the subflow: its services are cancelled and its timers
  discarded. The invoking state's own timers keep running while the subflow does.
- On restore, the subflow is rebuilt from `snapshot.child` with its timers, and its own
  invoke restarts. An invoking state saved without a `child` starts the subflow again; a
  subflow that ends while it is restored moves its parent on (§5.3). A `child` that is not
  active, or under a state that does not run a flow, is a `FlowRestoreException`, and a
  rejected restore leaves nothing running.

### 5.6 History and BACK
- A **history push** happens when leaving leaf `S` for a different leaf through an external event transition, unless `meta.history == false` on `S` or any compound state containing it (use it for transient loading states), or the transition is an `always` or `onDone` transition.
- **Stack truncation:** when entering a state `T` that is already in history, history is cut to the entries before `T`'s last occurrence. This keeps history a clean stack: `phone → otp → RESEND → sendingOtp → otp` leaves history `[phone]`, so BACK goes to `phone`, not to `otp` again.
- `BACK` resolution order:
  1. If the leaf or any compound state containing it defines `on.BACK`, use it like any other event, bubbling as in §5.2 (author override).
  2. Else, if `meta.back == false` on the leaf or any compound state containing it, or history is empty: unhandled.
  3. Else: pop the last history entry `H` and transition from the leaf to `H` (§5.2 steps 3–4 with the leaf as source, then §5.3). Exit/entry actions run for the sections in between. **Context is not rolled back.** No history push for this transition.
- `canGoBack` is true exactly when step 1 (`on.BACK` defined; guards not evaluated) or step 3 would apply.
- **With a running subflow** (§3.7), BACK goes to the deepest running flow first, which
  applies the steps above with two changes: if it defines `on.BACK`, BACK stops there even
  when no guard passes; and if history is empty while BACK is allowed, BACK bubbles to the
  flow above, as if sent from its invoking state, which may leave the subflow. `meta.back:
  false` in the subflow keeps the user in it. `canGoBack` follows the same order.
- The invoking state is an ordinary leaf of the parent's history. BACK into it after the
  subflow finished enters it again, starting the subflow afresh at its `initial` state
  with the input resolved again.

### 5.7 Errors summary

| Situation | When | Result |
|---|---|---|
| Malformed JSON shape, unknown target, bad pointer, bad names | `parse` | `FlowDefinitionException` |
| Unknown guard/action/service name, unknown subflow, a flow that runs itself, an unknown or read-only store | `FlowEngine(...)` | `FlowDefinitionException` |
| A subflow fails without `onError` | runtime | the parent's status `error`, with the subflow's error |
| Guard throws | runtime | treated as `false`, `onError` with code `guard_failed` |
| Guard expression meets a value of the wrong type | runtime | treated as `false`, `onError` with code `expression_failed` |
| Form fails its checks (§3.10) | runtime | no transition, `formErrors` set, `onFormInvalid` |
| Form rule meets a value of the wrong type | runtime | rule fails, `onError` with code `expression_failed` |
| Named action throws | runtime | remaining actions still run, `onError` with code `action_failed` |
| Service returns a non-JSON value | runtime | handled as a service error with code `invalid_output` |
| Service throws something other than `FlowServiceException` | runtime | service error with code `unknown` |
| `assign`/`increment`/form `bind` type conflict (e.g. path through a string, increment a string), in context or a store | runtime | status `error`, code `assign_conflict` |
| Service fails without `onError` | runtime | status `error` |
| `always` loop > 100, or engines changing a store back and forth (§5.9) | runtime | status `error`, code `always_loop` |
| Snapshot id/version mismatch, or a state or history entry that is not a leaf of the definition, at any subflow level | `restore` | `FlowRestoreException` |

Once status is `done` or `error`, `send` is ignored and reported via `onUnhandled`.

### 5.8 Delayed transitions
1. **Start.** Entering a state starts one timer per `after` delay, due at now + delay.
   States entered together start theirs outermost first, shorter delays first.
2. **Cancel.** Exiting a state cancels its timers. A transition that keeps the state
   active (internal, or an ancestor's transition to a descendant) leaves them running;
   `reenter` restarts them. A timer of an earlier entry is discarded, never processed.
   Failing (status `error`) or `dispose` cancels every timer.
3. **Fire.** When a timer is due, the engine queues `sdflow.after.<delay>.<state>`.
   Candidates come only from that state's `after[delay]`, with that state as the source;
   the transition is then taken as in §5.2 steps 2–6. If no guard passes: `onUnhandled`,
   and the timer is done.
4. **Order.** Timers due at the same moment fire in start order (rule 1), each as its own
   macrostep, so an earlier one can exit a state and cancel a later one.
5. **History.** A delayed transition is an event transition: leaving a leaf through one
   pushes it (§5.6), unless `meta.history` is `false`.
6. **Snapshots and restore.** `timers` holds each running timer's `state`, `delay` and
   `due` (UTC), in firing order. On restore each is scheduled for the time it has left;
   those already due fire at once, in order. A snapshot without `timers` (0.4 or older)
   starts the active states' timers afresh. A timer for a state that is not active, or
   a delay the state does not have, is a `FlowRestoreException`.
7. **`settled`** does not wait for timers.

### 5.9 Stores
A **store** is a JSON object the app owns, registered by name in `FlowRegistry.stores`.
It outlives any flow, and several engines and the app's own widgets can share it. A flow
reads a store anywhere it reads context (§3.8, §3.9) and writes it only with the built-ins
and their `store` param (§3.6), and only if it is writable.

1. **Load.** A flow **names** a store when a pointer, `var` / `missing` path or `store`
   param in it names that store. Every store a flow names, or any subflow it may run, must
   be in the registry (`unknown_store`), and every store it writes must be writable
   (`read_only_store`), checked when the engine is constructed, at the naming path.
2. **Writes** apply at once: later actions in the same macrostep see them (§5.2 step 5).
   A write through a non-container is `assign_conflict`, as for context.
3. **Same macrostep.** At the end of a macrostep in which the engine wrote a store, it
   checks eventless transitions (§5.4) again at every running flow, deepest first, then
   each invoking state's flow up to the root. At each flow the leaf's `always` is checked
   first, then each containing compound state's. The first passing candidate is taken as
   an `always` transition from the state that declares it, and checking stops; it starts
   again only if that transition writes a store. This counts toward the loop limit. The
   macrostep emits one snapshot.
4. **Other changes.** When a store changes through `FlowStore.set` or another engine's
   macrostep, every other active engine that names it queues an internal step,
   `sdflow.store.<name>`, which runs the check of rule 3. It is never `onUnhandled` and it
   **always emits a snapshot**, even when no transition is taken, so views showing the
   store redraw. An engine never reacts to its own writes a second time. An engine whose
   check takes a transition that writes a store again more than 100 times for changes
   that one call into sdflow set off (engines changing a store back and forth) fails
   with `always_loop`.
5. **Notifications** (`FlowStore.changes`, rule 4) go out once per macrostep that wrote a
   store, after that macrostep's snapshot, never during it, and for every store it wrote
   before any engine reacts. A `set` called from inside sdflow (an action, a guard or an
   observer) takes effect once the current macrostep, and the changes it set off, are
   done, so it comes after any built-in write in that step. Changes and the steps they
   cause run one after another, in order, never nested. (An action that calls another
   engine's `send` runs that engine's macrostep at once, as before stores, and sees its
   writes.)
6. **Snapshots** do not hold stores: the app saves them. After a restore, an engine that
   names a store queues one `sdflow.restore` step that runs the check of rule 3, since
   the store may have changed while the flow was saved.

---

## 6. Validation rules (load time)

Each rule has a stable `code`. That makes them part of the public contract and the conformance suite.

| Code | Rule |
|---|---|
| `unsupported_version` | `sdflow` ≠ 1 |
| `invalid_value` | Wrong JSON type, or a value outside the allowed set (e.g. `type: "middle"`, an `after` delay of `"0"` or `"1s"`). Forms: a keyword for another field type, `minimum` > `maximum`, a rule naming an unknown field, `form` on a final state. Nesting: `type: "atomic"` with `states`, `invoke` or `form` on a compound state, `initial` or `onDone` on a non-compound state. Subflows: an invoke with both `src` and `flow`, a `form` on a state that runs a flow |
| `missing_field` | A required key is absent (including `initial` on a compound state) |
| `duplicate_state` | A state key is used more than once, at any depth |
| `unknown_field` | Unknown key outside `meta` / `params` (including unknown field keywords and `messages` codes) |
| `invalid_name` | State, event or ref name fails its regex |
| `reserved_event` | Author uses `sdflow.*` as an event name |
| `unknown_initial` | The top-level `initial` is not a top-level state, or a compound state's `initial` is not one of its children |
| `unknown_target` | A transition target is not a state key |
| `invalid_pointer` | Not a valid RFC 6901 pointer, or wrong root (`/context`, `/event` or `/store/<name>`); a form rule reading a store |
| `final_has_transitions` | A final state has `on`, `always`, `after`, `invoke` or `states` |
| `output_on_non_final` | `output` set on an atomic state |
| `builtin_params` | A built-in action has missing, invalid or unknown params |
| `unknown_operator` | A guard expression uses an operator outside §3.9 |
| `invalid_arity` | A guard expression operator has the wrong number of arguments |
| `type_mismatch` | A guard expression can never type-check, or does not produce a boolean |
| `expression_too_large` | A guard expression has more than 256 nodes or depth over 32 |
| `invalid_pattern` | A form field's `pattern` is not a valid regular expression |
| `unhandled_form_event` | **Warning**: a state's `form.event` has no `on` entry in that state or any compound state containing it |
| `unhandled_done` | **Warning**: a compound state has a `final` child but no `onDone` |
| `unused_view` | **Warning**: a state that runs a subflow has a `meta.view`, which is drawn only if the subflow ends with no transition taken (§3.7) |
| `unreachable_state` | **Warning** (reported in `definition.warnings`, not thrown) |
| `no_final_state` | **Warning** |
| `unknown_guard` / `unknown_action` / `unknown_service` | Engine construction only |
| `unknown_flow` | Engine construction only: an `invoke.flow` names a flow not given to the engine |
| `flow_cycle` | Engine construction only: a flow runs itself through a chain of subflows, reported where the chain closes |
| `unknown_store` | Engine construction only: a flow names a store the registry lacks (§5.9) |
| `read_only_store` | Engine construction only: a flow writes a store registered with `writable: false` |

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
- An expect can assert `state`, `status`, `context` (deep equal), `history`, `output`, `formErrors`, `timers`, `actionsCalled` (ordered names) or `issues` (for definitions that should fail validation, by `code` + `path`).
- Fixtures run on a **virtual clock**: an `{"advance": ms}` step moves it forward, firing due timers in order.
- `flows` lists the definitions the flow may run as subflows (§3.7). An expect's `child` is
  itself an expect (snapshot keys only) checked against the running subflow's snapshot,
  recursively; `"child": null` asserts that none runs.
- `stores` gives the stores (§5.9) by name: `{"value": {...}}`, writable, or
  `{"value": {...}, "writable": false}`. Without it, every store the flows name is
  registered writable and empty. A `{"setStore": {"cart": {...}}}` step does what the
  app's `FlowStore.set` does, and an expect's `stores` asserts the value of each store it
  names.
- Target for v0.1: **at least one fixture for every normative rule in §5 and every code in §6.**

---

## 8. Repository layout

```
sdflow/                       (repo root, pub workspace)
├─ SPEC.md                    (this file)
├─ flow.schema.json           (JSON Schema 2020-12 for §3)
├─ docs/rfcs/                 (design records, e.g. 0001 guard expressions)
├─ tool/check_schema.py       (CI: the schema accepts every fixture)
├─ conformance/*.json         (language-neutral fixtures, §7)
├─ packages/sdflow/           (engine: pure Dart, no runtime dependencies)
│  ├─ lib/sdflow.dart         (exports only)
│  ├─ lib/src/                (definition, engine, registry, snapshot, json)
│  ├─ test/                   (unit tests + conformance runner)
│  └─ example/main.dart       (signup flow from §3.1, console)
├─ packages/sdflow_flutter/   (Flutter binding, §11; depends on flutter/widgets.dart only)
├─ packages/sdflow_cli/       (the `sdflow` command, §13)
├─ packages/sdflow_a2ui/      (A2UI screens, §12; outside the workspace: Flutter ≥ 3.47)
└─ demo/                     (web playground, not published, outside the workspace; GitHub Pages)
```

Runtime dependencies of `sdflow`: **none**. Dev: `test`, `lints`.

---

## 9. Release checklist

- [x] Every runtime error code in §5.7 and validation code in §6 is exercised by a conformance fixture or a unit test
- [x] 100% of the public API has dartdoc (enforced by `public_member_api_docs`)
- [x] `analyze --fatal-infos` and `dart format` clean on Flutter 3.27 (Dart 3.6) through current stable and beta
- [x] `pana` 160/160 locally for `sdflow`
- [x] `example/` runs the §3.1 flow end-to-end with stubbed services
- [x] Line coverage ≥ 90% on the engine (`lib/src/engine.dart`: 94%)
- [x] README: quick start, XState relationship, and what sdflow is *not*
- [x] CHANGELOG and LICENSE in place; version `0.1.0`; `pub publish --dry-run` passes
- [x] `flow.schema.json` (JSON Schema 2020-12 for §3), validated against every fixture in CI (0.2)
- [x] Forms (§3.10): every field and rule error code and every form load code covered by a fixture or unit test (0.3)
- [x] Nested states (§3.11): every rule in §5.2–§5.6 that changed and every new load code covered by a fixture or unit test (0.4)
- [x] Delayed transitions (§3.12): every rule in §5.8 and every new load code covered by a fixture or unit test (0.5)
- [x] A2UI screens (§12): every rule covered by a widget test against the basic catalog; the example runs end to end (0.6)
- [x] Command line (§13): every conformance fixture passes through `sdflow simulate`; both diagram formats render in Mermaid 11 and Graphviz (0.7)
- [x] Subflows (§3.7): every rule added to §5.2, §5.5 and §5.6 and every new load code covered by a fixture or unit test; restore and observers by unit tests; pages and A2UI surfaces by widget tests (0.8)
- [x] Stores (§5.9): every rule and every new load code covered by a fixture or unit test; several engines, restore and dispose by unit tests; views and A2UI surfaces by widget tests (0.9)

---

## 10. Design decisions

| # | Decision | Outcome |
|---|---|---|
| D1 | Package names | `sdflow` and `sdflow_flutter` |
| D2 | License | BSD-3-Clause (Dart ecosystem norm) |
| D3 | XState fidelity | Superset of XState's JSON shape; sdflow keys are additive |
| D4 | Where event payload lives | `event.data` (avoids collisions with `type`) |
| D5 | Does context roll back on BACK? | No. Forms prefill from context instead (§3.10), which is what users expected rollback to give them |
| D6 | Publisher | Verified publisher `harunrashid.dev` |
| D7 | Expression language | Strict JSONLogic subset (§3.9), shipped in 0.2. See [RFC 0001](docs/rfcs/0001-guard-expressions.md) |
| D8 | Forms | A `form` state key with a JSON Schema-style field subset, checked by the engine (§3.10), shipped in 0.3. See [RFC 0002](docs/rfcs/0002-forms.md) |
| D9 | Nested states | Compound states with globally unique keys, bubbling events and `onDone` (§3.11), shipped in 0.4; parallel states not scheduled. See [RFC 0003](docs/rfcs/0003-nested-states.md) |
| D10 | Delayed transitions | `after` with literal millisecond delays; snapshots keep due times so deadlines survive a restart (§3.12), shipped in 0.5. See [RFC 0004](docs/rfcs/0004-delayed-transitions.md) |
| D11 | A2UI screens | A step's screen can be A2UI 1.0 JSON in `meta.a2ui`; actions become events, the flow's state is in the screen's data model under `/sdflow` (§12), shipped in 0.6. Stac waits for Stac 2.0. See [RFC 0005](docs/rfcs/0005-a2ui-adapter.md) |
| D12 | Command line | A separate `sdflow_cli` package installs `sdflow validate`, `simulate` and `graph`, so `sdflow` keeps no runtime dependencies. Scenarios are conformance fixtures; an app manifest lets a backend check flows against each app version (§13), shipped in 0.7. See [RFC 0006](docs/rfcs/0006-cli.md) |
| D13 | Subflows | `invoke.flow` runs another flow as a child with its own context, input and output; events and BACK reach the deepest flow first and bubble up; one back stack and one nested snapshot (§3.7), shipped in 0.8. Cycles are rejected at load. See [RFC 0007](docs/rfcs/0007-subflows.md) |
| D14 | Stores | App-owned JSON objects named in the registry, read through `/store/<name>`, written only by built-ins and only if writable; a change re-checks `always` in every engine that names the store; not in snapshots (§5.9), shipped in 0.9. See [RFC 0008](docs/rfcs/0008-stores.md) |

---

## 11. Flutter binding — `sdflow_flutter`

A separate package. It holds no flow logic: it renders whatever the engine's snapshot
says, and turns user navigation into engine events.

### 11.1 API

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
  List<String> get flowPath;      // invoking states above it, outermost first (§3.7); empty in the root flow
  String get id;                  // flowPath and state joined by "/", e.g. "address/pick"
  FlowDefinition get definition;  // the flow this state belongs to
  FlowSnapshot get snapshot;      // the latest snapshot of that flow
  bool get isCurrent;
  JsonMap get context;
  JsonMap get meta;               // this state's meta (not the current state's)
  List<String> get path;          // sections this state is in, outermost first, then the state
  List<FlowTimer> get timers;     // running timers of this state and its sections, while current
  bool get canGoBack;
  JsonMap? store(String name);    // a store's current value (§5.9), or null if the registry lacks it
  FlowForm? get form;             // this state's form (§3.10), or null
  JsonMap get initialValues;      // prefill: bound fields' current context values
  Map<String, FieldError> get formErrors; // empty unless this state is current
  void send(String type, [JsonMap data = const {}]);
  void back();
}
```

Core additions: `FlowDefinition.metaOf(String state)` returns a state's `meta`;
`flowOf(String state)` the flow it runs, if any; `leafOf(String state)` the leaf entered
with it.

### 11.2 Rendering rules (normative)

1. **Pages = `[...snapshot.history, snapshot.state]`.** One `Page` per leaf state, keyed
   by the state key (compound states have no page), so Flutter keeps widget state for steps still on the stack and animates
   pushes and pops. While the current state runs a subflow (§3.7), the subflow's pages
   take its place, recursively. Page keys and names are `FlowStep.id`, the path of state
   keys from the root, so states named alike in two flows can't clash. A history entry
   that runs a subflow is drawn as that subflow's first step, where BACK will land
   (§5.6).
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

---

## 12. A2UI screens — `sdflow_a2ui`

A step's screen can be [A2UI](https://a2ui.org) 1.0 JSON inside the definition, so one
document holds the flow and its screens. This section is the contract; `sdflow_a2ui` is
the Flutter implementation, and a renderer on another platform can implement the same.
See [RFC 0005](docs/rfcs/0005-a2ui-adapter.md) for the reasoning.

### 12.1 Definition

A state with `meta.view: "a2ui"` is drawn from `meta.a2ui`, an object with the content
fields of an A2UI 1.0 `createSurface` message:

| Key | Type | Meaning |
|---|---|---|
| `components` | array, required | A2UI components, one with `id: "root"` |
| `dataModel` | object | The screen's initial data model. Default `{}` |
| `catalogId` | string | The catalog the components come from. Default: the renderer's first catalog |

The renderer supplies the surface id (the step's id: the state key, or its path from the
root inside a subflow, §11.2). The engine does not read `meta.a2ui`
(§3.3: `meta` belongs to renderers), so it is checked when the screen is drawn: a screen
the renderer can't create shows an error naming the state, like an unregistered view.
Component ids follow A2UI's rules (UAX #31 identifiers: `send_label`, not `send-label`).

### 12.2 Actions are events

When a component fires an event action, its `name` becomes the event type and its resolved
`context` becomes `event.data`. A2UI resolves `@path` bindings in `context` first, so an
input bound to `/form/phone` arrives as its value:

```json
{ "id": "send", "component": "Button", "child": "send_label",
  "action": { "event": { "name": "SUBMIT", "context": { "phone": { "@path": "/form/phone" } } } } }
```

- `BACK` is the reserved event (§5.6), so an action named `BACK` goes back.
- A form (§3.10) checks `event.data` as usual; an unhandled event reaches `onUnhandled`.
- Actions from a screen whose state is not current are ignored.

### 12.3 The flow's state in the data model

While its state is current, the renderer keeps `/sdflow` in the screen's data model up to date:

| Path | Value |
|---|---|
| `/sdflow/state` | `snapshot.state` |
| `/sdflow/context` | `snapshot.context` |
| `/sdflow/errors/<field>` | `{code, message?}` for each entry of `snapshot.formErrors` |
| `/sdflow/canGoBack` | `canGoBack` |
| `/sdflow/stores/<name>` | each store the step's flow names (§5.9), e.g. a cart count |

Components bind to these to show the flow's state, e.g. a `Text` bound to
`/sdflow/errors/phone/message`. The rest of the data model belongs to the screen; a value a
component writes into `/sdflow` is replaced on the next update.

### 12.4 Lifetime

Each step's screen is one A2UI surface, created when its page is built and deleted when its
page leaves the stack. Pages under the top stay alive, so BACK shows what the user typed. A
state entered again after its page left the stack starts from `meta.a2ui.dataModel`.

### 12.5 Flutter

```dart
FlowNavigator(engine: engine, views: {'a2ui': a2uiView(catalogs: [basicCatalog()])});
```

Catalog widgets bring their own requirements: the basic catalog's come from `material_ui`,
so they need its `Material` (a `Scaffold`, through `pageBuilder`) and, in an app built on
`flutter/material.dart`, its `MaterialLocalizations` too.

---

## 13. Command line — `sdflow_cli`

`dart pub global activate sdflow_cli` installs an `sdflow` command. Each GitHub release
of `sdflow_cli` also has native executables for Linux, macOS and Windows, for backends
without Dart. See [RFC 0006](docs/rfcs/0006-cli.md) for the reasoning.

### 13.1 Commands and exit codes

| Command | Does |
|---|---|
| `sdflow validate <flow>... [--app manifest.json] [--strict] [--json]` | Load-time checks (§6); with `--app`, the names the app provides (§13.2) |
| `sdflow simulate <scenario>... [--json]` | Runs scenarios (§13.3) and prints a trace of each step |
| `sdflow graph <flow> [--format mermaid\|dot] [-o file]` | Draws the flow (§13.4) |

A directory argument stands for the `.json` files directly in it. The exit code is `0`
when everything passed, `1` when an issue was found or an expectation failed (warnings
count only with `--strict`), and `64` for a bad command line.

### 13.2 App manifest

What one app version provides:

```json
{ "guards": ["isNewUser"], "actions": ["track"], "services": ["sendCode"], "views": ["text_input", "loading"],
  "stores": { "cart": "write", "session": "read" } }
```

- Every key is optional; a missing key is not checked. Other keys are an error.
- A guard, action or service the flow references but the manifest lacks is reported with
  the code and path the engine uses when it is constructed (`unknown_guard`,
  `unknown_action`, `unknown_service`). Built-in actions (§3.6) are never required.
- A store the flow names but `stores` lacks is `unknown_store`; a `"read"` store the flow
  writes is `read_only_store` (§5.9).
- A `meta.view` the manifest lacks is `unknown_view` at `<state>/meta/view`. The engine
  never reports it, because views belong to the renderer (§3.3).

`validate` resolves each `invoke.flow` among the flow files given in the same run: a flow
not among them is `unknown_flow`, and every `invoke.flow` on a cycle is `flow_cycle`, each
at its own file's path. With `--app`, each file's names are checked in that file.

### 13.3 Scenarios

A scenario is a conformance fixture (§7) with one addition: `definition`, and each entry
of `flows`, may be a string, the path of a flow file relative to the scenario. Unknown keys in a scenario, a step or
an `expect` fail the scenario, so a typo can't make it pass. A scenario with no `expect`
still fails if the flow is invalid or the stubs miss a name it uses.

### 13.4 Diagrams

Not normative. Mermaid (`stateDiagram-v2`, the default) renders on GitHub; `dot` is for
Graphviz. Edges are labelled with the event, `always`, `after <delay>`, `done` or `error`,
followed by a registered guard's name in brackets, or `[expression]` for an inline guard.
Compound states are composite states (Mermaid) or clusters (Graphviz). An internal
transition is a loop on its state. A state that runs a subflow is labelled with it, as in
`address → add_address`; the subflow's own states are not drawn.
