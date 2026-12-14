# RFC 0002: Forms and field validation (sdflow 0.3.0)

- **Status:** Accepted, shipped in 0.3.0. SPEC §3.10 is normative; [Changes while building](#changes-while-building) lists where it differs from this proposal.
- **Resolves:** SPEC §1.2 "Forms, field validation, data binding"; revisits D5
- **Target:** `sdflow` 0.3.0 and `sdflow_flutter` 0.3.0

## Problem

Most steps in a real flow are forms: phone number, name and birthday, address. Today
sdflow knows nothing about them:

- **Fields live in `meta`** as an app convention (the playground's `meta.fields`). Every
  app invents its own shape, and nothing checks it.
- **Validation is in the app.** "Postcode must be 5 digits" needs an app release, which
  is what server-driven flows are meant to avoid. A server can guard a transition with
  `{"!": {"missing": [...]}}`, but a failed guard just ignores the event: the user is
  not told which field is wrong or why.
- **Saving answers takes boilerplate.** Each field needs its own `assign` action.
- **BACK loses what the user typed** unless the app re-reads context by hand (D5).

## Goals

1. A state can declare its fields, with their types and rules, in the definition.
2. The engine validates a submit before any transition runs and reports **per-field
   errors** the view can show. An invalid submit never moves the flow.
3. Valid values are saved to context without `assign` boilerplate, and views can
   prefill from context, so BACK shows earlier answers.
4. The same checks run in the view while typing, from the same definition, with no
   second implementation.
5. Still data, not code: checked at load, deterministic, pinned by conformance fixtures,
   and `sdflow` keeps zero runtime dependencies.

Not goals: layout, widgets or styling (they stay in `meta` and the app); async checks
such as "is this email taken" (use a service, §3.7); file uploads; repeating groups.

## Options considered

| | Full JSON Schema | Strict JSON Schema keyword subset | New sdflow rule syntax |
|---|---|---|---|
| Known to backend devs | Yes | Yes, same keywords | No |
| Server can re-check with an off-the-shelf validator | Yes | Yes: anything sdflow accepts gives the same answer there | No |
| Zero-dependency Dart | No: `$ref`, `allOf`, formats, dynamic scope | Yes, about 10 keywords | Yes |
| Per-field messages | Not in the standard | Small sdflow extension | Yes |
| Field order and labels for renderers | Awkward | Order of keys, plus `title` / `description` annotations | Yes |

This mirrors RFC 0001: take a standard most servers already speak, keep the part that
covers real forms, and be strict where the standard is loose.

## Proposal

A state may have a `form` (a documented sdflow extension key, like `invoke`):

```json
"profile": {
  "meta": { "view": "form", "title": "About you" },
  "form": {
    "event": "SUBMIT",
    "fields": {
      "name":     { "type": "string", "title": "Full name", "required": true, "maxLength": 80, "bind": "/name" },
      "postcode": { "type": "string", "title": "Postcode", "required": true, "pattern": "^[0-9]{5}$", "maxLength": 5,
                    "bind": "/address/postcode",
                    "messages": { "pattern": "Use 5 digits" } },
      "age":      { "type": "integer", "title": "Age", "minimum": 13, "maximum": 120, "bind": "/age" },
      "plan":     { "type": "string", "enum": ["free", "pro"], "required": true, "bind": "/plan" },
      "terms":    { "type": "boolean", "required": true, "const": true, "messages": { "const": "Accept the terms to continue" } }
    },
    "rules": [
      { "check": { "!=": [{ "var": "event.data.plan" }, "pro"] }, "field": "plan", "message": "Pro is not available yet" }
    ]
  },
  "on": { "SUBMIT": "done" }
}
```

### Field keywords

| Keyword | Applies to | Meaning |
|---|---|---|
| `type` | all, required | `string`, `number`, `integer` or `boolean` |
| `required` | all | Empty is an error. Empty means missing, `null` or `""` (as `missing` in §3.9) |
| `minLength`, `maxLength` | string | Length in Unicode code points, as JSON Schema |
| `pattern` | string | ECMAScript regular expression, **not anchored** (as JSON Schema); write `^…$` |
| `minimum`, `maximum` | number, integer | Inclusive bounds |
| `enum` | string, number, integer | Value must be one of the list |
| `const` | all | Value must equal this (e.g. a terms checkbox must be `true`) |
| `title`, `description` | all | Annotations for renderers; the engine ignores them |
| `bind` | all | Context pointer (like `assign.path`). Valid values are saved here |
| `messages` | all | Map of error code → text. Optional; apps can localise by code instead |

Field order is the key order of `fields`, so renderers can draw them in order.

### Semantics

1. **When:** the state's `form.event` (default `SUBMIT`) arrives while the state is
   current. Other events are processed as today.
2. **Check fields** against `event.data`, in field order. An empty optional field is
   skipped. Otherwise the checks are type first, then the rest; the first failure per
   field is reported. **No coercion:** `"17"` is not an integer. Views convert input
   before sending, and a value they cannot convert is sent as-is and reported as `type`.
   Keys in `event.data` that are not fields are ignored.
3. **Check rules** only if every field passed. A rule is a guard expression (§3.9) over
   the usual scope. A rule that is false adds its `message` to its `field` (or to the
   form as a whole when `field` is omitted). Type mismatches in a rule count as false
   and also report `expression_failed`, as guards do.
4. **Invalid submit:** no transition, no actions, no binding. The snapshot gets
   `formErrors` (field name → `{code, message?}`, `""` for form-wide errors) and
   observers get `onFormInvalid(state, errors)`. Errors stay until the next submit in
   this state or until a state is entered.
5. **Valid submit:** `formErrors` is cleared, each bound field is written to context
   (empty optional fields are unset), then transitions are selected as usual. Guards and
   actions see the saved values, so the age gate needs no `assign`.
6. **Prefill:** `FlowDefinition.formOf(state)` and `FlowStep.form` give a view the
   fields, and `initialValues` gives the current context value at each `bind` pointer.
   BACK therefore shows earlier answers. Context still does not roll back on BACK (D5
   stays "no"; prefill is what users expected rollback to give them).
7. **Live checks:** `formOf(state).validate(values, context: ...)` runs steps 2 and 3
   without touching the engine, so a view can show errors while the user types.

Error codes: `required`, `type`, `minLength`, `maxLength`, `pattern`, `minimum`,
`maximum`, `enum`, `const`, `rule`.

### Load-time validation

| Code | When |
|---|---|
| `invalid_value` | Unknown keyword, wrong keyword for the type, `minimum` > `maximum`, `form` on a final state, `bind` outside context |
| `invalid_pattern` | `pattern` is not a valid ECMAScript regular expression |
| `unhandled_form_event` | `form.event` has no `on` entry in that state (warning) |

Rule expressions get the usual expression checks (`unknown_operator`, …).

**Regular-expression safety.** A pattern runs on user input on the UI thread. sdflow
requires `maxLength` on every field with a `pattern` (load error otherwise), checks
length first, and conformance fixtures use only the syntax common to ECMAScript, RE2 and
Python, so a server can re-check with its own engine.

### Flutter binding

No widgets (the binding has no design system). `FlowStep` gains:

```dart
FlowForm? get form;                     // null when the state has no form
JsonMap get initialValues;              // from each field's bind
Map<String, FieldError> get formErrors; // from the snapshot, when this state is current
// FlowForm: event, fields (ordered), initialValues(context),
// Map<String, FieldError> validate(JsonMap values, {JsonMap context})
```

The playground's `form` view moves from its own `meta.fields` to `form`, which also
documents the feature by example.

### Also in 0.3.0

- `flow.schema.json` covers `form`.
- Conformance fixtures for every keyword and error code, rule ordering, binding and
  prefill, plus the load-time codes. Fixtures gain an `expect.formErrors` key.
- The playground presets drop the `assign` actions and `missing` guards that only
  existed to save and check form input.

## Open questions

1. **`form` as a state key, or inside `meta`?** Recommendation: a state key. The engine
   enforces it, which is behaviour, not presentation, and principle 1 allows documented
   extension keys. XState tools keep unknown keys, so definitions stay readable there.
2. **Bind before choosing the transition?** Recommendation: yes (step 5), so guards can
   read the saved values. The cost: a valid submit with no matching transition still
   saves the values. That matches what a user expects from pressing Submit.
3. **Multi-select (`type: array`, `items.enum`, `minItems`)?** Recommendation: 0.3.x,
   after the scalar types ship.
4. **Should `messages` support `{min}`-style placeholders?** Recommendation: no. Errors
   carry the code, and apps that need formatting can localise by code.

## Changes while building

- **Load codes are more specific** than the single `invalid_value` proposed above:
  an unknown keyword or `messages` code is `unknown_field`; a `pattern` without
  `maxLength` is `missing_field` at `…/maxLength`; a bad `bind` is `invalid_pointer`; a
  bad field name is `invalid_name`. They match how §6 already reports the same mistakes
  elsewhere.
- **Live checks live on `FlowForm`** (`formOf(state).validate(...)`) instead of
  `FlowDefinition.validateForm`, so a view that has the form needs no state key.
- **Errors clear on entering any state**, including re-entering the same state through
  a transition that targets it. Events handled in the state without a target leave
  them as they are.
- **A rule adds at most one error per field**: once a rule fails for a field, later
  rules for that field are skipped.
- **`FlowNavigator` rebuilds pages in place.** A submit that only sets `formErrors`
  keeps the same page; the default page now reads its child from the current page, so
  the view shows the errors (it previously kept the first child it was built with).

## Effort

About the size of 0.2.0: a field validator (~300 lines), engine wiring, `FlowForm` in
the binding, ~20 fixtures, schema and docs, and the playground change.
