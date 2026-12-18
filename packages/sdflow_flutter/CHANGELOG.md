## 0.9.0

- Requires `sdflow` 0.9.0, so flows can share stores (SPEC §5.9).
  `FlowStep.store('cart')` returns a store's current value, and a view reading it
  redraws whenever the store changes.

## 0.8.0

- Requires `sdflow` 0.8.0, so flows can run subflows. While a state runs one, the
  subflow's steps take its page's place in the stack, so BACK and the iOS swipe go back
  inside the subflow, then out of it. A finished subflow behind the current page is
  drawn as its first step, where BACK lands.
- Page keys and names are `FlowStep.id`: the path of state keys from the root, such as
  `address/pick`, so states named alike in two flows can't clash. `FlowStep.flowPath`
  and `FlowStep.definition` say which flow a step belongs to; `meta`, `form`, `path`,
  `context` and `snapshot` are that flow's.

## 0.5.0

- Requires `sdflow` 0.5.0, so flows can use delayed transitions; a timer moves the page
  like any other transition. `FlowStep.timers` lists the running timers of the step and
  its sections while it is current, so a view can draw a countdown from `due`.

## 0.4.0

- Requires `sdflow` 0.4.0, so flows can use nested states. Pages stay one per step
  (leaf state). `FlowStep.path` lists the sections a step is in, outermost first, so a
  view can draw a stepper or section title from a section's `meta`.

## 0.3.0

- Requires `sdflow` 0.3.0. `FlowStep` gains `form`, `initialValues` (prefill from
  context) and `formErrors` (what the last submit got wrong, while the step is current).
- Fix: with the default page, a snapshot that kept the same state (an invalid submit, or
  an internal transition that changed context) did not rebuild the view. It now does.
- Fix: on some Flutter versions (seen on 3.32 and 3.35), moving the flow back from code
  (`step.back()` in a view, or `engine.back()`) threw "setState() called during build".

## 0.2.0

- Requires `sdflow` 0.2.0, so flows rendered by `FlowNavigator` can use guard
  expressions. No API changes.

## 0.1.0

Initial release.

- `FlowNavigator` renders a running flow as a page stack, one page per history entry,
  picking each step's widget from a view registry by `meta.view`.
- iOS swipe, AppBar back, `Navigator.maybePop` and Android system back all go through
  `engine.back()`; `meta.back: false` locks a step.
- `FlowStep` / `FlowStep.of(context)`: what a step's view sees and can do.
- Depends on `flutter/widgets.dart` only, so it works with `flutter/material`,
  `material_ui`, `cupertino_ui` or none. Pass `pageBuilder` for `MaterialPage` /
  `CupertinoPage`; the default is a plain slide page.
