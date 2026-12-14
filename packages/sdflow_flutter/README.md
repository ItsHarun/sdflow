# sdflow_flutter

Flutter binding for [sdflow](https://pub.dev/packages/sdflow): render each step of a
**server-driven, multi-step flow** with your own widgets, while back navigation (iOS
swipe, AppBar back, Android system back) stays in sync with the flow.

- The server sends the flow as JSON: steps, how they connect, and each step's `meta.view`.
- The app registers one widget builder per view name. That is all the UI code it needs.
- Back is decided by the flow, not the widget tree. A step with `meta.back: false` cannot
  be swiped away.

> **Status:** `0.1.0-dev`, pre-release. The API may change.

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
  onDone: (output) => Navigator.of(context).pop(output),
);
```

Inside a view, `step` (or `FlowStep.of(context)`) gives you what the step needs:

```dart
Text(step.meta['label'] as String);           // per-step config from the server
step.send('SUBMIT', {'value': controller.text}); // move the flow
AppBar(automaticallyImplyLeading: step.canGoBack);
```

See [the example](https://github.com/ItsHarun/sdflow/blob/main/packages/sdflow_flutter/example/main.dart)
for a complete onboarding flow.

## How it renders

| Flow | Screen |
|---|---|
| History `[a, b]`, current `c` | Page stack `a → b → c`, one page per state |
| `meta.view: "x"` | `views['x']`, otherwise `fallback`, otherwise an error page naming the view |
| `meta.history: false` (e.g. loading) | The step is replaced, not stacked |
| User pops the top page | `engine.back()`, then the stack is rebuilt from the flow |
| Flow ends in a state with no view | The last page stays until your `onDone` / `onError` |

Use `pageBuilder` to swap `MaterialPage` for `CupertinoPage` or a custom transition.

The widget never starts or disposes the engine: you own its lifecycle.
