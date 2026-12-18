# sdflow_a2ui

[![pub package](https://img.shields.io/pub/v/sdflow_a2ui.svg)](https://pub.dev/packages/sdflow_a2ui)
[![CI](https://github.com/ItsHarun/sdflow/actions/workflows/ci.yaml/badge.svg)](https://github.com/ItsHarun/sdflow/actions/workflows/ci.yaml)
[![License: BSD-3-Clause](https://img.shields.io/badge/license-BSD--3--Clause-blue.svg)](https://github.com/ItsHarun/sdflow/blob/main/LICENSE)

Draw the steps of an [sdflow](https://pub.dev/packages/sdflow) flow from
[A2UI](https://a2ui.org) JSON. Each step's screen lives in the flow definition, so one
document from your server holds the steps, the rules between them and every screen.

- **Screens from JSON.** A step with `meta.view: "a2ui"` is drawn from `meta.a2ui`: A2UI 1.0
  components and an initial data model, rendered by
  [`a2ui_flutter`](https://pub.dev/packages/a2ui_flutter) with your catalogs.
- **Buttons move the flow.** An action's event name becomes a flow event and its resolved
  `context` becomes the event's data, so sdflow forms check what the user typed. `BACK`
  goes back.
- **The flow is in the screen.** Context, form errors and `canGoBack` are in the screen's
  data model under `/sdflow`, so a screen can show an error under a field.
- No agent or model is involved: the screens are static JSON.

**[Try it in your browser](https://itsharun.github.io/sdflow/)**: pick "Sign in with A2UI"
and edit the screens live.

> **Status:** 0.6. Follows `a2ui_flutter`, which is still 0.x: expect a release for each
> of its minor versions.

## Usage

```dart
import 'package:a2ui_flutter/basic_catalog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sdflow_a2ui/sdflow_a2ui.dart';
import 'package:sdflow_flutter/sdflow_flutter.dart';

FlowNavigator(
  engine: engine,
  views: {'a2ui': a2uiView(catalogs: [basicCatalog()])},
  // The basic catalog draws with material_ui, which needs a Material above it.
  pageBuilder: (c) => MaterialPage<void>(
    key: c.key,
    name: c.name,
    canPop: c.canPop,
    child: Scaffold(appBar: AppBar(), body: c.child),
  ),
);
```

A step's screen:

```json
"phone": {
  "meta": {
    "view": "a2ui",
    "a2ui": {
      "dataModel": { "form": { "phone": "" } },
      "components": [
        { "id": "root", "component": "Column", "children": ["field", "error", "send"] },
        { "id": "field", "component": "TextField", "label": "Phone number",
          "value": { "@path": "/form/phone" } },
        { "id": "error", "component": "Text", "variant": "caption",
          "text": { "@path": "/sdflow/errors/phone/message" } },
        { "id": "send", "component": "Button", "variant": "primary", "child": "send_label",
          "action": { "event": { "name": "SUBMIT",
                                 "context": { "phone": { "@path": "/form/phone" } } } } },
        { "id": "send_label", "component": "Text", "text": "Send code" }
      ]
    }
  },
  "form": { "fields": { "phone": { "type": "string", "required": true } } },
  "on": { "SUBMIT": "sending" }
}
```

Steps drawn with A2UI and steps drawn with your own widgets can be mixed in one flow.
See [the example](https://github.com/ItsHarun/sdflow/blob/main/packages/sdflow_a2ui/example/main.dart)
for a complete sign-in flow, and [SPEC §12](https://github.com/ItsHarun/sdflow/blob/main/SPEC.md#12-a2ui-screens--sdflow_a2ui)
for the contract.

## Good to know

- **Catalogs bring their own requirements.** The basic catalog's widgets come from
  `material_ui`, so they need its `Material` (a `Scaffold`) and its `MaterialLocalizations`.
  A `material_ui` `MaterialApp` gives both; an app built on `flutter/material.dart` adds
  `material_ui`'s localizations itself.
- **A2UI's rules apply.** Component ids are identifiers (`send_label`, not `send-label`).
  `Text` has the `body` and `caption` variants, with headings written as Markdown
  (`"## Sign in"`), and `${...}` interpolation works inside a `formatString` call.
- **Stores** the flow names are under `/sdflow/stores/<name>`, so a `Text` bound to
  `/sdflow/stores/cart/count` shows the cart's count and updates when it changes.
- **A screen A2UI rejects** shows an error naming the state. Errors while it runs are
  reported through `FlutterError`.

## Compatibility

Flutter 3.47+ (Dart 3.13+), as `a2ui_flutter` requires.
