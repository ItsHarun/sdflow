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

> **Status:** 0.1, the first release. Breaking changes may still come in 0.x minor versions.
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
          {'target': 'why', 'guard': 'isLow'},
          {'target': 'thanks'},
        ],
      },
    },
    'why': {'on': {'SEND': 'thanks'}},
    'thanks': {'type': 'final'},
  },
});

final engine = FlowEngine(
  definition,
  registry: FlowRegistry(guards: {
    'isLow': (args) => (args.event.data['stars'] as int) < 3,
  }),
)..start();

engine.send(const FlowEvent('RATE', data: {'stars': 2}));
print(engine.snapshot.state); // why
```

In Flutter, [`sdflow_flutter`](https://github.com/ItsHarun/sdflow/tree/main/packages/sdflow_flutter)
renders each step from a view registry and keeps back navigation in sync. Elsewhere,
render from `definition.metaOf(engine.snapshot.state!)` and rebuild on `engine.changes`.

## What you get in 0.1

- Guarded transitions, decision states (`always`), entry/exit/transition actions
- Async services (`invoke`) with `onDone` / `onError`, cancelled when the user leaves
- BACK navigation with a history stack (`meta.history`, `meta.back`)
- Context updates through built-ins only (`assign`, `unset`, `increment`) using JSON Pointer
- Snapshots you can persist and resume with `FlowEngine.restore`
- Validation that reports **every** problem with a JSON Pointer path and a stable code
- A [language-neutral conformance suite](https://github.com/ItsHarun/sdflow/tree/main/conformance)

See [the example](https://github.com/ItsHarun/sdflow/blob/main/packages/sdflow/example/main.dart) for a full signup flow.

## What sdflow is not

- Not a widget renderer. Pair it with your own widgets, Stac, or genui/A2UI.
- Not a scripting runtime. Servers cannot ship code to the app.

## License

BSD-3-Clause © [Harun Rashid](https://harunrashid.dev)
