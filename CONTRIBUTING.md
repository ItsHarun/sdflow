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
```

## Changing behaviour

[SPEC.md](SPEC.md) is the source of truth. A behaviour change needs, in one pull request:

1. the SPEC.md update,
2. a fixture in [`conformance/`](conformance) showing the rule (see its README for the format),
3. the engine change that makes the fixture pass.

Bug reports are most useful as a failing fixture: a definition, the events sent, and
what you expected.

## Releasing (maintainers)

Bump `version` in the package's `pubspec.yaml`, add a CHANGELOG entry, merge, then push
a tag named `sdflow-v<version>` or `sdflow_flutter-v<version>`. The publish workflow
uploads it to pub.dev.
