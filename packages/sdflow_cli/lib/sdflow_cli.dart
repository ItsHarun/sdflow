/// The `sdflow` command line, callable from Dart (SPEC §13).
///
/// `dart pub global activate sdflow_cli` installs it as `sdflow`; [runCli]
/// runs the same commands in-process, for example from a backend's tests.
library;

export 'src/cli.dart' show runCli;
