# Contributing to sdflow

Thanks for helping. Bug reports, conformance fixtures and fixes are all welcome.

## Setup

The repo is a [pub workspace](https://dart.dev/tools/pub/workspaces) and needs Flutter
3.27 or newer.

```bash
flutter pub get
flutter analyze --fatal-infos
dart format --output=none --set-exit-if-changed .
(cd packages/sdflow && dart test)
(cd packages/sdflow_flutter && flutter test)
(cd packages/sdflow_cli && dart test)
```

`packages/sdflow_a2ui` and `demo` are outside the workspace because they need Flutter 3.47
(`a2ui_flutter` does). In each: `flutter pub get`, then analyze, format and test as above.

## Changing behaviour

[SPEC.md](SPEC.md) is the source of truth. A behaviour change needs, in one pull request:

1. the SPEC.md update,
2. a fixture in [`conformance/`](conformance) showing the rule (see its README for the format),
3. the engine change that makes the fixture pass,
4. if the definition format changed, [`flow.schema.json`](flow.schema.json). CI checks it
   against every fixture: `pip install 'jsonschema>=4.18' && python3 tool/check_schema.py`.

Larger design changes start as an RFC in [`docs/rfcs/`](docs/rfcs).

Bug reports are most useful as a failing fixture: a definition, the events sent, and
what you expected.

## Releasing (maintainers)

Bump `version` in the package's `pubspec.yaml` and add a `## <version>` CHANGELOG entry
in the same change. When CI passes on `main`, the release workflow tags it
(`sdflow-v<version>`, `sdflow_flutter-v<version>`), creates a GitHub release from the
CHANGELOG entry, and the publish workflow uploads it to pub.dev. Versions already on
pub.dev are skipped, so ordinary pushes release nothing.

`sdflow_flutter` pins `sdflow: ^0.<minor>.0`, so a new 0.x minor bumps both packages
together; `sdflow` is published first.
