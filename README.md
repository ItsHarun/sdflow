# sdflow

**Server-driven user flows for Dart and Flutter.** Describe onboarding, KYC, checkout or
survey flows as JSON on your server, and run them in your app, with your own widgets,
without shipping an app update for every change.

[![CI](https://github.com/ItsHarun/sdflow/actions/workflows/ci.yaml/badge.svg)](https://github.com/ItsHarun/sdflow/actions/workflows/ci.yaml)
[![sdflow on pub.dev](https://img.shields.io/pub/v/sdflow.svg?label=sdflow)](https://pub.dev/packages/sdflow)
[![sdflow_flutter on pub.dev](https://img.shields.io/pub/v/sdflow_flutter.svg?label=sdflow_flutter)](https://pub.dev/packages/sdflow_flutter)
[![License: BSD-3-Clause](https://img.shields.io/badge/license-BSD--3--Clause-blue.svg)](LICENSE)

**[Try it in your browser](https://itsharun.github.io/sdflow/)**: edit a flow as JSON and watch it run live, with its state and event log.

Most server-driven UI work stops at "which widget goes here". sdflow handles the part
in between: **which step comes next**. Your server decides the steps, how they connect
and when the user may go back. Your app decides how each step looks and what each named
action or service does.

## Packages

| Package | What it is | Platforms |
|---|---|---|
| [`sdflow`](packages/sdflow) | The engine. Pure Dart, no runtime dependencies. | Flutter, server, CLI, web (JS and Wasm) |
| [`sdflow_flutter`](packages/sdflow_flutter) | Renders a running flow as a page stack, with swipe and system back kept in sync. | Android, iOS, web, macOS, Windows, Linux |
| [`sdflow_cli`](packages/sdflow_cli) | The `sdflow` command: validate flows against an app version, run scenarios, draw diagrams. | macOS, Linux, Windows, CI |
| [`sdflow_a2ui`](packages/sdflow_a2ui) | Draws steps from [A2UI](https://a2ui.org) JSON inside the flow, so the server also controls each screen. | Same as [`a2ui_flutter`](https://pub.dev/packages/a2ui_flutter) |

## A flow in 30 seconds

The server sends a definition. It follows the JSON shape of
[XState](https://stately.ai/docs/xstate), so existing tooling can read it:

```json
{
  "sdflow": 1,
  "id": "signup",
  "version": "3",
  "initial": "phone",
  "states": {
    "phone": {
      "meta": { "view": "phone_entry" },
      "form": { "fields": { "phone": { "type": "string", "required": true,
        "pattern": "^\\+?[0-9]{7,15}$", "maxLength": 16, "bind": "/phone" } } },
      "on": { "SUBMIT": "verifying" }
    },
    "verifying": {
      "meta": { "view": "loading", "history": false },
      "invoke": { "src": "sendCode", "input": { "phone": "/context/phone" },
                  "onDone": "otp", "onError": "phone" }
    },
    "otp": { "meta": { "view": "otp_entry" }, "on": { "VERIFIED": "done" } },
    "done": { "type": "final", "output": "/context" }
  }
}
```

The app registers what the server may reference, **by name**. A definition can never
carry code:

```dart
final engine = FlowEngine(
  FlowDefinition.parse(json),
  registry: FlowRegistry(services: {'sendCode': (args) => api.sendCode(args.input)}),
)..start();

FlowNavigator(
  engine: engine,
  views: {
    'phone_entry': (context, step) => PhoneScreen(step),
    'loading': (context, step) => const Spinner(),
    'otp_entry': (context, step) => OtpScreen(step),
  },
  onDone: (output) => Navigator.of(context).pop(output),
);
```

Change the order of steps, add a step that reuses a registered view, or lock back
navigation after payment, all from the server.

## Why sdflow

- **Data, not code.** Guards, actions and services are referenced by name. Unknown
  names fail when the flow is loaded, not halfway through it.
- **Every problem at once.** Invalid definitions report every issue with a JSON Pointer
  path and a stable code, so your server or CMS can validate before publishing.
- **Forms the server controls.** A step's fields, their rules and the error messages
  live in the definition. The engine checks a submit before the flow moves on and saves
  valid values into context, so a step reached again through back is prefilled.
- **Sections.** Group steps into nested states. A section declares shared transitions
  such as cancel once, and says where the flow goes when it finishes, so sections can be
  swapped without rewiring the rest of the flow.
- **Flows made of flows.** A state can run another flow (`invoke.flow`) the way it calls
  a service: input in, output out. Sign-in, address or payment is written once and reused
  by every journey that needs it, with one back stack and one snapshot.
- **Time in the flow.** Codes that expire, cooldowns and timeouts are part of the
  definition (`after`), and their deadlines survive an app restart.
- **Screens in the flow, too.** With `sdflow_a2ui`, a step's screen can be A2UI JSON in
  the definition; its buttons send flow events and it can show the flow's errors.
- **Checked where flows are written.** `sdflow validate --app` catches a flow that names
  a service or view an app version lacks, `sdflow simulate` runs scenarios on a virtual
  clock, and `sdflow graph` puts a diagram in the pull request.
- **Real back navigation.** History, steps excluded from history (`meta.history: false`)
  and steps that lock back (`meta.back: false`) behave the same for the iOS swipe, the
  AppBar button and Android system back.
- **Deterministic and resumable.** One event at a time, run to completion. Snapshots
  are plain JSON you can persist and restore.
- **Portable.** The behaviour is specified in [SPEC.md](SPEC.md) and pinned down by a
  [language-neutral conformance suite](conformance), so a TypeScript, Kotlin or Swift
  engine, or a server-side validator, can match it exactly.
- **No design-system lock-in.** `sdflow_flutter` depends only on `flutter/widgets.dart`
  and works with `flutter/material`, `material_ui`, `cupertino_ui` or your own widgets.

## Compatibility

Dart 3.6+ and Flutter 3.27+. CI runs on Flutter 3.27, the current stable and beta
channels; releases are also checked on 3.32, 3.35, 3.47 and 3.50. `sdflow_a2ui` needs
Flutter 3.47+, as `a2ui_flutter` does, and is tested on stable.

## Roadmap

| Version | Adds |
|---|---|
| 0.1 ✅ | Engine, conformance suite, Flutter binding |
| 0.2 ✅ | Inline guard expressions (strict JSONLogic subset), JSON Schema |
| 0.3 ✅ | Forms and field validation |
| 0.4 ✅ | Nested states |
| 0.5 ✅ | Delayed transitions |
| 0.6 ✅ | A2UI screens (`sdflow_a2ui`) |
| 0.7 ✅ | Command line (`sdflow_cli`): `validate`, `simulate`, `graph` |
| 0.8 ✅ | Subflows: a flow runs another flow (`invoke.flow`) |
| 0.9 ✅ | Stores: state shared by flows and the app (a cart, a session) |
| Later | An app shell with tabs (parallel states); Stac adapter, once Stac 2.0 is stable |

## Contributing

Issues and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

BSD-3-Clause © [Harun Rashid](https://harunrashid.dev)
