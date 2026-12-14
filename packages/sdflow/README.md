# sdflow

Run **server-driven, multi-step user workflows** (onboarding, KYC, checkout, surveys)
defined as JSON, with a pure Dart engine.

- The server decides *which steps exist and how they connect*.
- The app decides *how each step looks and what each named action does*.
- The definition format follows XState's JSON shape. Guards, actions and services are
  referenced by name, never sent as code.

> **Status:** pre-release. The engine is not implemented yet. See
> [SPEC.md](../../SPEC.md) for the v0.1 specification.

## What sdflow is not

- Not a widget renderer. Pair it with your own widgets, Stac or genui/A2UI.
- Not a scripting runtime. Servers cannot ship code to the app.
