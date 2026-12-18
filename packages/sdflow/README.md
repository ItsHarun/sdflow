# sdflow

[![pub package](https://img.shields.io/pub/v/sdflow.svg)](https://pub.dev/packages/sdflow)
[![CI](https://github.com/ItsHarun/sdflow/actions/workflows/ci.yaml/badge.svg)](https://github.com/ItsHarun/sdflow/actions/workflows/ci.yaml)
[![License: BSD-3-Clause](https://img.shields.io/badge/license-BSD--3--Clause-blue.svg)](https://github.com/ItsHarun/sdflow/blob/main/LICENSE)

Run **server-driven, multi-step user workflows** (onboarding, KYC, checkout, surveys)
defined as JSON, with a pure Dart engine that has no dependencies.

- The server decides *which steps exist and how they connect*.
- The app decides *how each step looks and what each named action does*.
- The format follows XState's JSON shape. Guards, actions and services are referenced
  **by name**, so a server can never send code to the app.

**[Try it in your browser](https://itsharun.github.io/sdflow/)**: edit a flow as JSON and watch it run live, with its state and event log.

> **Status:** 0.5. Breaking changes may still come in 0.x minor versions.
> Specification: [SPEC.md](https://github.com/ItsHarun/sdflow/blob/main/SPEC.md).

## Quick start

```dart
import 'package:sdflow/sdflow.dart';

final definition = FlowDefinition.parse({
  'sdflow': 1,
  'id': 'survey',
  'version': '1',
  'initial': 'rating',
  'states': {
    'rating': {
      'on': {
        'RATE': [
          {
            'target': 'why',
            'guard': {
              '<': [
                {'var': 'event.data.stars'},
                3,
              ],
            },
          },
          {'target': 'thanks'},
        ],
      },
    },
    'why': {'on': {'SEND': 'thanks'}},
    'thanks': {'type': 'final'},
  },
});

final engine = FlowEngine(definition, registry: const FlowRegistry())..start();

engine.send(const FlowEvent('RATE', data: {'stars': 2}));
print(engine.snapshot.state); // why
```

The guard is an inline expression, so the server can change the threshold without an
app release. Logic that needs app code stays a named guard: `'guard': 'isLow'` plus
`FlowRegistry(guards: {'isLow': ...})`.

In Flutter, [`sdflow_flutter`](https://github.com/ItsHarun/sdflow/tree/main/packages/sdflow_flutter)
renders each step from a view registry and keeps back navigation in sync. Elsewhere,
render from `definition.metaOf(engine.snapshot.state!)` and rebuild on `engine.changes`.

## What you get

- Guarded transitions, decision states (`always`), entry/exit/transition actions
- Async services (`invoke`) with `onDone` / `onError`, cancelled when the user leaves
- BACK navigation with a history stack (`meta.history`, `meta.back`)
- Context updates through built-ins only (`assign`, `unset`, `increment`) using JSON Pointer
- Snapshots you can persist and resume with `FlowEngine.restore`
- Validation that reports **every** problem with a JSON Pointer path and a stable code
- Inline guard expressions: a strict, load-time checked subset of [JSONLogic](https://jsonlogic.com)
- Forms: typed fields with `required`, length, `pattern`, range, `enum` and `const`
  checks, cross-field rules, per-field errors in the snapshot, and values saved to
  context (`definition.formOf(state)`, `FlowForm.validate`)
- Nested states: sections with their own steps, shared transitions that bubble up, and
  an `onDone` when the section finishes (`definition.pathOf(state)`)
- Delayed transitions (`after`): expiring codes, cooldowns and timeouts that survive a
  restore (`snapshot.timers`)
- Subflows (`invoke.flow`): a state runs another flow with its own context, input and
  output; events and BACK reach it first, and its snapshot nests in the parent's
  (`FlowEngine(..., flows: [...])`, `snapshot.child`)
- Stores: JSON objects the app owns and flows share, such as a cart. Flows read them
  through `/store/cart` and `var store.cart...`, write them with the built-ins if the
  app allows, and move on when one changes (`FlowRegistry(stores: {...})`, `FlowStore`)
- A [JSON Schema](https://github.com/ItsHarun/sdflow/blob/main/flow.schema.json) for editors and server-side checks
- A [language-neutral conformance suite](https://github.com/ItsHarun/sdflow/tree/main/conformance)

See [the example](https://github.com/ItsHarun/sdflow/blob/main/packages/sdflow/example/main.dart) for a full signup flow.

## What sdflow is not

- Not a widget renderer. Pair it with your own widgets, Stac, or genui/A2UI.
- Not a scripting runtime. Expressions only compare values the flow already holds: no
  loops, functions or I/O, and their size is capped.

## License

BSD-3-Clause © [Harun Rashid](https://harunrashid.dev)
