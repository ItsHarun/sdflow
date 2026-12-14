## 0.1.0-dev.1

- Depends on `flutter/widgets.dart` only, so it works under `flutter/material`,
  `material_ui` (the Flutter 3.48+ default), `cupertino_ui` or none. Pass `pageBuilder`
  for `MaterialPage` / `CupertinoPage`; the default is a plain slide page.
- `FlowNavigator`: renders each step from a view registry using one page per history
  entry. Swipe, AppBar and system back all go through `engine.back()`.
- `FlowStep` / `FlowStep.of(context)`: what a step's view sees and can do.
