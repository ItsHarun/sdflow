import 'dart:io';

import 'package:sdflow_cli/sdflow_cli.dart';

Future<void> main(List<String> args) async {
  exitCode = await runCli(args);
}
