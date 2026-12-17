# RFC 0005: A2UI screens (sdflow 0.6.0)

- **Status:** Accepted, shipped in `sdflow_a2ui` 0.6.0. SPEC §12 is normative; [Changes while building](#changes-while-building) lists where it differs from this proposal.
- **Resolves:** SPEC §1.2 "Renderer adapters (Stac, genui/A2UI)"
- **Target:** new package `sdflow_a2ui` 0.6.0. `sdflow` and `sdflow_flutter` are unchanged.

## Problem

sdflow decides *which* screen comes next, but each screen is still a Flutter widget
compiled into the app. `meta.view` names the widget and `meta` feeds it text, so a
server can reorder steps, change copy and add validation, but it can't add a field or
change a layout without an app release.

Server-driven UI renderers solve the other half: they draw a screen from JSON. Two
matter for Flutter in December 2026:

- **A2UI** ([a2ui.org](https://a2ui.org)), Google's protocol for UI described as JSON.
  Version 1.0 of the spec shipped in November 2026. Its Flutter renderer
  [`a2ui_flutter`](https://pub.dev/packages/a2ui_flutter) is the package that used to
  be called `genui`. It's built for agents, but nothing in it needs one: a host can feed
  it a static screen.
- **Stac** ([stac.dev](https://stac.dev)), an established Flutter-only SDUI framework.
  1.6.0 is stable; 2.0.0 is in dev.

Neither has flows. A2UI leaves "what happens after this button" to an agent, and Stac
to navigation actions scattered across screens. sdflow is that missing part: a
deterministic, testable flow that can own back navigation and survive a restart.

## Goals

1. A step's screen can be A2UI JSON inside the flow definition, so one document holds
   both the flow and its screens.
2. Buttons in the screen send flow events. Their data comes from the screen's inputs,
   so sdflow forms (§3.10) validate what the user typed.
3. Screens can show the flow's state: context values and form errors.
4. Back navigation, history and restore work exactly as with hand-written views.
5. The contract is in SPEC, so a renderer on another platform can implement the same
   behaviour.

### Non-goals

- Agents or LLMs. The screens are static JSON; nothing here talks to a model.
- Stac in 0.6 (see [Options](#options-considered)).
- Checking A2UI components when the flow loads. `meta` stays free-form for the engine;
  see open question 2.

## Options considered

| Option | For | Against |
|---|---|---|
| **A. Adapters for A2UI and Stac now** | Delivers the roadmap as written | Stac 2.0 changes how placeholders in actions are filled, which is exactly what an adapter relies on. An adapter on 1.6 would need a breaking release within weeks |
| **B. A2UI now, Stac once 2.0 is stable** ✅ | A2UI's wire format is a 1.0 spec, and the parts we'd use (create a surface, receive actions, write the data model) are small | The Stac half of the roadmap item slips |
| C. Documentation only | Nothing new to maintain | Every user rewrites the same glue code, untested |
| D. Inside `sdflow_flutter` | No new package | Not possible: `a2ui_flutter` needs Flutter ≥ 3.47, while `sdflow_flutter` supports 3.27. It would also force the dependency on everyone |

The roadmap moves Stac to its own row, "Stac adapter (after Stac 2.0 is stable)".

## Proposal

### The definition

A step with `meta.view: "a2ui"` is drawn from `meta.a2ui`:

```json
"phone": {
  "meta": {
    "view": "a2ui",
    "a2ui": {
      "dataModel": { "form": { "phone": "" } },
      "components": [
        { "id": "root", "component": "Column", "children": ["title", "phone", "error", "send"] },
        { "id": "title", "component": "Text", "text": "Sign in" },
        { "id": "phone", "component": "TextField", "label": "Phone number",
          "value": { "@path": "/form/phone" } },
        { "id": "error", "component": "Text", "variant": "caption",
          "text": { "@path": "/sdflow/errors/phone/message" } },
        { "id": "send_label", "component": "Text", "text": "Send code" },
        { "id": "send", "component": "Button", "variant": "primary", "child": "send_label",
          "action": { "event": { "name": "SUBMIT",
                                 "context": { "phone": { "@path": "/form/phone" } } } } }
      ]
    }
  },
  "form": { "fields": { "phone": { "type": "string", "required": true, "pattern": "^[0-9]{7,15}$" } } },
  "on": { "SUBMIT": "sendingCode" }
}
```

`meta.a2ui` has the fields of an A2UI 1.0 `createSurface` message that describe content:
`components` (required, with one `root`), `dataModel` (optional, default `{}`) and
`catalogId` (optional, default: the basic catalog). The adapter supplies `surfaceId`.

### Actions become events

When a component fires an action, its event `name` and resolved `context` become a flow
event:

- Every name: `engine.send(FlowEvent(name, data: context))`. `BACK` is the flow's reserved
  event, so an action named `BACK` goes back like the system gesture. A2UI resolves `@path`
  bindings in `context` before the adapter sees them, so `data` holds what the user typed.
- An action whose event the current state doesn't handle reaches `onUnhandled`, as
  usual. Actions from a page that isn't on top are ignored.

### The flow is in the data model

The adapter owns `/sdflow` in each screen's data model and keeps it current while the
step is on top:

| Path | Value |
|---|---|
| `/sdflow/state` | The current state key |
| `/sdflow/context` | `snapshot.context` |
| `/sdflow/errors/<field>` | `{code, message?}` from `snapshot.formErrors`, removed when cleared |
| `/sdflow/canGoBack` | `engine.canGoBack` |

Components bind to these for display, for example to show an error under a field. Paths
outside `/sdflow` belong to the screen. A value written into `/sdflow` by a component is
overwritten on the next update.

### Lifetime

Each step owns one A2UI surface, created when its page is first built and deleted when
its page leaves the stack. `FlowNavigator` keeps the pages under the top one alive, so
going BACK shows what the user had typed. A step entered again after leaving the stack
starts from `meta.a2ui.dataModel`.

### Dart API

```dart
import 'package:a2ui_flutter/basic_catalog.dart';
import 'package:sdflow_a2ui/sdflow_a2ui.dart';

FlowNavigator(
  engine: engine,
  views: {
    'a2ui': a2uiView(catalogs: [basicCatalog()]),
    'loading': (context, step) => const LoadingView(),
  },
);
```

`a2uiView({required List<CatalogImplementation> catalogs})` returns a `FlowViewBuilder`.
Apps pass their own catalogs to use their design system. A step whose `meta.a2ui` is
missing or invalid, or whose surface reports an error, shows an error naming the state,
as an unregistered view does today.

### SPEC

A new §12 "A2UI screens" holds the contract above (definition, action mapping, `/sdflow`
paths, lifetime) as normative text, independent of Flutter. §1.2 and the roadmap change
as described in [Options](#options-considered).

### Packaging, CI and release

- `packages/sdflow_a2ui`, outside the pub workspace, because a workspace resolves all its
  members together and the root supports Dart 3.6. It depends on
  `sdflow_flutter: ^0.5.0` and `a2ui_flutter: ^0.7.0`.
- A new CI job tests it on Flutter stable only (its floor is 3.47), plus a weekly job
  against the newest `a2ui_flutter`. That package has released several minor versions since
  November, so each upstream minor needs an `sdflow_a2ui` release to widen the constraint.
  The weekly job is how we find out.
- `release.yaml` and `publish.yaml` learn the third package.
- **The first publish is manual.** pub.dev turns on automated publishing per package,
  from the package's admin page, after the package exists. You run
  `flutter pub publish` once from `packages/sdflow_a2ui`, move the package to the
  `harunrashid.dev` publisher, and enable GitHub Actions publishing with tag pattern
  `sdflow_a2ui-v{{version}}` and environment `pub.dev`. Later versions release like the
  other two.

### Tests

- Widget tests with the basic catalog: a screen renders; a button sends its event with
  the typed data; BACK calls `engine.back()`; form errors appear at `/sdflow/errors`
  and clear; context updates reach the data model; a page under the top keeps its
  input; a re-entered step starts fresh; invalid `meta.a2ui` shows the error widget.
- An example app in `packages/sdflow_a2ui/example`: the sign-in flow, every screen in
  A2UI.

### Playground

A preset "Sign in, drawn with A2UI" where the whole flow and its screens are one
editable document. This needs the demo to leave the workspace too (it would depend on
`sdflow_a2ui`), so its CI runs on stable only. It isn't published, so its floor
doesn't matter to users.

## Open questions

1. **Playground now or later?** It's the best showcase, but it moves the demo out of the
   workspace. Proposal: now.
2. **Load-time check of screens.** A helper such as
   `checkA2uiScreens(definition, catalogs)` could build every surface off-screen and
   report bad components before a user reaches them, for use in CI. Proposal: later,
   once there's a user asking for it.
3. **Default data for actions.** Should a button with no `context` send the whole
   screen data model as the event's data? It's shorter, but implicit and leaks
   `/sdflow`. Proposal: no; `context` is explicit and is how A2UI already works.

## Changes while building

- **No special case for `BACK`.** `engine.back()` only sends the reserved `BACK` event
  (SPEC §5.6), so every action is `step.send(name, context)`. A mutation test showed the
  special case changed nothing.
- **Errors while a screen runs are reported, not shown.** Only a screen A2UI rejects when
  it is created is replaced by an error naming the state. An invalid action later is
  reported through `FlutterError` (with its A2UI code), so one bad button doesn't blank the
  page.
- **The adapter doesn't add a `Material`.** The basic catalog draws with `material_ui`,
  whose `Material` and `MaterialLocalizations` differ from `flutter/material.dart`'s, so
  any wrapper the adapter chose would be the wrong one for some apps. The app provides what
  its catalogs need through `pageBuilder`; README and SPEC §12.5 say so.
- **A2UI's own rules surfaced in testing, and the examples follow them:** component ids
  are UAX #31 identifiers (`send_label`, not `send-label`); `Text` has only the `body` and
  `caption` variants, with headings in Markdown; `${...}` interpolation only works inside
  a `formatString` call.
- **Form errors can't be red with the basic catalog.** Its `Text` takes size and weight
  from the theme but no colour. A custom catalog can add an error component.
- **The playground maps its theme onto `material_ui`** (colours, outlined fields, control
  shape) so A2UI screens look like the hand-written ones, and adds `material_ui`'s
  localizations around them.
- **`sdflow_flutter` and `sdflow` are unchanged**: `sdflow_a2ui` depends on
  `sdflow_flutter` 0.5.0 from pub.dev.

## Effort

About a day: adapter and tests half a day; SPEC, example, CI and release changes, and
the playground preset the other half. Plus the manual first publish on your side.
