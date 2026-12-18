# sdflow_cli

[![pub package](https://img.shields.io/pub/v/sdflow_cli.svg)](https://pub.dev/packages/sdflow_cli)
[![CI](https://github.com/ItsHarun/sdflow/actions/workflows/ci.yaml/badge.svg)](https://github.com/ItsHarun/sdflow/actions/workflows/ci.yaml)
[![License: BSD-3-Clause](https://img.shields.io/badge/license-BSD--3--Clause-blue.svg)](https://github.com/ItsHarun/sdflow/blob/main/LICENSE)

The `sdflow` command, for flows written on a server for
[sdflow](https://pub.dev/packages/sdflow). It finds the broken flow in CI instead of in
users' hands.

- **`sdflow validate`** checks a flow, and with `--app` checks it against what one app
  version provides: its guards, actions, services and views. A flow that names a
  service the app version in users' hands doesn't have fails here, with the same code
  the app would report.
- **`sdflow simulate`** runs scenarios: events, stubbed services and a virtual clock,
  with expectations. A five-minute timeout takes no time.
- **`sdflow graph`** draws a flow as a Mermaid diagram, which GitHub shows in pull
  requests, or as Graphviz.

## Install

```bash
dart pub global activate sdflow_cli
```

No Dart on your backend? Each [GitHub release](https://github.com/ItsHarun/sdflow/releases?q=sdflow_cli)
has `sdflow` executables for Linux, macOS and Windows.

## Use

```
$ sdflow validate flows --app app.json
flows/sign_in.json: error unknown_view at /states/code/meta/view: the app has no view "code_input"
1 error, 0 warnings in 1 file

$ sdflow simulate scenarios
✓ a code expires after five minutes  (scenarios/code_expires.json)
    start               → phone
    SUBMIT {phone}      → sending → code  context: phone = "5550100"
    advance 299999ms    · code
    advance 1ms         → expired
1 scenario, 0 failures

$ sdflow graph flows/sign_in.json > sign_in.mmd
```

- **App manifest** (`--app`): `{"guards": [...], "actions": [...], "services": [...], "views": [...],
  "stores": {"cart": "write", "session": "read"}}`. Every key is optional. An app writes its own from its registry in a test; see the
  [example](https://github.com/ItsHarun/sdflow/tree/main/packages/sdflow_cli/example).
- **Scenarios** use the
  [conformance fixture format](https://github.com/ItsHarun/sdflow/blob/main/conformance/README.md),
  and `definition` can be the path of the flow file, so one flow can have many scenarios.
- **Subflows**: give every flow a run uses, e.g. `sdflow validate checkout.json
  add_address.json`, so `invoke.flow` resolves among them. A scenario lists them in
  `flows`.
- `--json` prints a machine-readable report. Exit codes: `0` passed, `1` a check failed,
  `64` a bad command line.

The [example](https://github.com/ItsHarun/sdflow/tree/main/packages/sdflow_cli/example)
has a flow, a manifest and scenarios to try. [SPEC §13](https://github.com/ItsHarun/sdflow/blob/main/SPEC.md#13-command-line--sdflow_cli)
is the reference.

From Dart, `runCli(['validate', 'flows'])` runs the same commands in-process.

## Compatibility

Dart 3.6+.
