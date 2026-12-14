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
