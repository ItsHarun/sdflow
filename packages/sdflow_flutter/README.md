# sdflow_flutter

[![pub package](https://img.shields.io/pub/v/sdflow_flutter.svg)](https://pub.dev/packages/sdflow_flutter)
[![CI](https://github.com/ItsHarun/sdflow/actions/workflows/ci.yaml/badge.svg)](https://github.com/ItsHarun/sdflow/actions/workflows/ci.yaml)
[![License: BSD-3-Clause](https://img.shields.io/badge/license-BSD--3--Clause-blue.svg)](https://github.com/ItsHarun/sdflow/blob/main/LICENSE)

Flutter binding for [sdflow](https://pub.dev/packages/sdflow): render each step of a
**server-driven, multi-step flow** with your own widgets, while back navigation (iOS
swipe, AppBar back, Android system back) stays in sync with the flow.

- The server sends the flow as JSON: steps, how they connect, and each step's `meta.view`.
- The app registers one widget builder per view name. That is all the UI code it needs.
- Back is decided by the flow, not the widget tree. A step with `meta.back: false` cannot
  be swiped away.

**[Try it in your browser](https://itsharun.github.io/sdflow/)**: edit a flow as JSON and watch it run live, with its state and event log.

> **Status:** 0.5. Breaking changes may still come in 0.x minor versions.

## Usage

```dart
import 'package:flutter/material.dart';
import 'package:sdflow_flutter/sdflow_flutter.dart';

final engine = FlowEngine(
  FlowDefinition.parse(jsonFromServer),
  registry: FlowRegistry(services: {'saveProfile': saveProfile}),
)..start();

FlowNavigator(
  engine: engine,
  views: {
    'text_input': (context, step) => TextInputView(step: step),
    'loading': (context, step) => const Center(child: CircularProgressIndicator()),
  },
  pageBuilder: (c) => MaterialPage<void>(
      key: c.key, name: c.name, canPop: c.canPop, child: c.child),
  onDone: (output) => Navigator.of(context).pop(output),
);
```

`sdflow_flutter` depends only on `flutter/widgets.dart`, so it works the same with
`package:flutter/material.dart`, `package:material_ui`, `package:cupertino_ui` or a custom
design system. `pageBuilder` is where your app's page type comes in: `MaterialPage` or
`CupertinoPage` give native transitions and the iOS back swipe. Without it, steps use a
plain slide page with no back swipe.

Inside a view, `step` (or `FlowStep.of(context)`) gives you what the step needs:

```dart
Text(step.meta['label'] as String);           // per-step config from the server
step.send('SUBMIT', {'value': controller.text}); // move the flow
AppBar(automaticallyImplyLeading: step.canGoBack);
Text('${step.store('cart')?['count']} items');  // a store the flow names (SPEC §5.9)
```

If the state has a `form`, the engine checks each submit. A view draws the fields,
prefills them and shows what the engine rejected:

```dart
for (final field in step.form!.fields)
  TextFormField(
    initialValue: step.initialValues[field.name]?.toString(), // after BACK, too
    decoration: InputDecoration(
      labelText: field.title,
      errorText: step.formErrors[field.name]?.message,
    ),
  ),
```

Inside a section (a nested state), `step.path` names the sections around the step:

```dart
final section = step.engine.definition.metaOf(step.path.first); // e.g. {"title": "Delivery"}
```

A state with `after` (delayed transitions) moves on by itself. `step.timers` says when,
for a countdown:

```dart
final left = step.timers.first.due.difference(DateTime.now().toUtc());
```

See [the example](https://github.com/ItsHarun/sdflow/blob/main/packages/sdflow_flutter/example/main.dart)
for a complete onboarding flow.

## How it renders

| Flow | Screen |
|---|---|
| History `[a, b]`, current `c` | Page stack `a → b → c`, one page per state |
| `meta.view: "x"` | `views['x']`, otherwise `fallback`, otherwise an error page naming the view |
| `meta.history: false` (e.g. loading) | The step is replaced, not stacked |
| A state runs a subflow (`invoke.flow`) | The subflow's pages take its place, keyed `state/childState` |
| User pops the top page | `engine.back()`, then the stack is rebuilt from the flow |
| Flow ends in a state with no view | The last page stays until your `onDone` / `onError` |

The widget never starts or disposes the engine: you own its lifecycle.

## License

BSD-3-Clause © [Harun Rashid](https://harunrashid.dev)
