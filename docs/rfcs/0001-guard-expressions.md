# RFC 0001: Guard expressions (sdflow 0.2.0)

- **Status:** Accepted, shipped in 0.2.0
- **Resolves:** SPEC §10, decision D7
- **Target:** `sdflow` 0.2.0 (`sdflow_flutter` needs no change)

## Problem

Today every condition is a named guard the app registers. A server that wants "adults
skip the guardian step" must wait for an app release that adds `isAdult`. That defeats
the point of a server-driven flow for the most common kind of branching: comparing
values the flow already holds.

## Goals

1. A server can write simple conditions inline, wherever a guard name is accepted today.
2. Still **data, not code**: no loops, no functions, no I/O, bounded cost.
3. Still **fail at load**: unknown operators, wrong arity and bad paths are reported by
   `FlowDefinition.parse`, with the usual JSON Pointer path and stable code.
4. Deterministic and portable: pinned down by conformance fixtures so a TypeScript or
   Kotlin engine produces the same answer.
5. `sdflow` keeps zero runtime dependencies.

Not goals: string formatting, arithmetic, regular expressions, date maths, form field
validation (0.3).

## Options considered

The same three real guards in each candidate:

| Guard | CEL (string) | JSONLogic (JSON) |
|---|---|---|
| Adult | `context.age >= 18` | `{">=": [{"var": "context.age"}, 18]}` |
| Retry allowed | `context.attempts < 3 && !context.locked` | `{"and": [{"<": [{"var": "context.attempts"}, 3]}, {"!": {"var": "context.locked"}}]}` |
| Paid plan with company | `context.plan in ['pro', 'team'] && has(context.company)` | `{"and": [{"in": [{"var": "context.plan"}, ["pro", "team"]]}, {"!": {"missing": ["context.company"]}}]}` |

| | CEL subset | JSONLogic subset (strict) | New sdflow syntax |
|---|---|---|---|
| Readable by a backend dev | Best | Verbose but regular | Same as JSONLogic |
| Checked at load in Dart | Needs our own parser and type checker; the Dart `cel` package only fails at evaluation time | Easy: structure is JSON | Easy |
| Runtime dependencies | `cel` brings `antlr4`, `equatable`, `collection` | None | None |
| Other languages | Many engines, but each must be cut down to our subset | Engines in JS, Python, Go, Java, PHP, Kotlin, Swift; servers can preview a guard with any of them | We write every engine |
| Effort for 0.2.0 | Large | Small | Small |
| Risk | Users assume full CEL works | JSONLogic's loose `==` and truthiness | No ecosystem, nothing to learn from |

## Recommendation: a strict subset of JSONLogic

A guard may be a name (unchanged) **or** a JSONLogic expression:

```json
{ "target": "guardian", "guard": { "<": [{ "var": "context.age" }, 18] } }
```

Any expression sdflow accepts **gives the same result in a standard JSONLogic library**
whenever sdflow does not report an error. sdflow is stricter: where JSONLogic would
coerce types, sdflow stops and reports.

### Operators

| Operator | Meaning | Notes |
|---|---|---|
| `var` | Read the scope: `context.*`, `event.*` (same roots as SPEC §3.8) | Missing path reads as `null`. No default-value form. |
| `missing` | List of paths that are missing or `null` | Typically wrapped in `!` |
| `==`, `!=` | Equal / not equal | Scalars only, same JSON type, no coercion |
| `<`, `<=`, `>`, `>=` | Ordering | Two numbers or two strings; 3-argument "between" form allowed |
| `and`, `or` | Logic, short-circuit | Arguments must be booleans |
| `!` | Not | Argument must be a boolean, or a list (empty means false, as in JSONLogic), so `{"!": {"missing": [...]}}` reads "nothing is missing" |
| `in` | Value is in a list, or string contains a substring | |

### Rules

- **At load** (`FlowDefinition.parse`): unknown operator → `unknown_operator`; wrong
  argument count → `invalid_arity`; `var` outside `context`/`event` → `invalid_pointer`;
  deeper than 32 levels or more than 256 nodes → `expression_too_large`.
- **At runtime**: a type mismatch (`"18" < 18`, `and` on a string) makes the guard
  **false** and reports `onError` with `expression_failed`. Named guards that throw
  already behave this way, so flows never crash mid-step.
- Expressions are also allowed in `always` transitions, so decision states can branch
  without app code.

### Also in 0.2.0

- `flow.schema.json` (JSON Schema 2020-12) for the whole definition format, including
  expressions, carried over from the 0.1 checklist and checked against every fixture
  in CI.
- Conformance fixtures for every operator, every load-time code and each runtime
  mismatch.

### Roadmap after this

| Version | Adds |
|---|---|
| 0.2.0 | Guard expressions, JSON Schema |
| 0.3.0 | Forms and field validation (adds `len` and pattern checks, where they belong) |
| 0.4.0 | Nested states |
| 0.5.0 | Delayed transitions; Stac and genui/A2UI adapters |
| 0.6.0 | CLI: `validate`, `simulate`, graph export |

## Open questions

1. **Dot paths or JSON Pointers in `var`?** JSONLogic uses `context.age`; the rest of
   sdflow uses `/context/age`. Recommendation: dot paths inside expressions, for JSONLogic
   compatibility. Keys containing `.` cannot be read from expressions (rare in practice).
2. **String length** ("OTP is 6 digits") is not in JSONLogic. Recommendation: leave it to
   0.3 forms rather than add a non-standard operator now.
