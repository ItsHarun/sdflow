import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:sdflow/sdflow.dart';

import 'graph.dart';
import 'simulate.dart';
import 'validate.dart';

/// The version printed by `sdflow --version`. A test keeps it equal to the
/// pubspec's.
const packageVersion = '0.8.1';

/// Exit code for a bad command line (BSD `EX_USAGE`).
const usageExit = 64;

/// Runs the `sdflow` command with [args], writing to [out] and [err], and
/// returns the exit code: 0 when everything passed, 1 when a check failed,
/// 64 for a bad command line.
Future<int> runCli(List<String> args,
    {StringSink? out, StringSink? err}) async {
  final o = out ?? stdout, e = err ?? stderr;
  final runner = CommandRunner<int>('sdflow',
      'Validate, simulate and draw sdflow flows (https://github.com/ItsHarun/sdflow).')
    ..argParser.addFlag('version', negatable: false, help: 'Print the version.')
    ..addCommand(_Validate(o, e))
    ..addCommand(_Simulate(o, e))
    ..addCommand(_Graph(o, e));
  try {
    final parsed = runner.parse(args);
    if (parsed['version'] == true) {
      o.writeln('sdflow $packageVersion');
      return 0;
    }
    if (parsed.command == null) {
      if (parsed.rest.isNotEmpty) {
        throw UsageException(
            'Unknown command "${parsed.rest.first}".', runner.usage);
      }
      // `sdflow --help` asked for this; bare `sdflow` is a usage error.
      o.writeln(runner.usage);
      return args.isEmpty ? usageExit : 0;
    }
    return await runner.runCommand(parsed) ?? 0;
  } on UsageException catch (x) {
    e
      ..writeln(x.message)
      ..writeln()
      ..writeln(x.usage);
    return usageExit;
  }
}

abstract class _Command extends Command<int> {
  _Command(this.out, this.err);

  final StringSink out, err;

  bool get asJson => argResults!['json'] == true;

  /// The JSON files named on the command line; a directory stands for the
  /// `.json` files directly in it.
  List<File> files({int? exactly}) {
    final paths = argResults!.rest;
    if (paths.isEmpty || (exactly != null && paths.length != exactly)) {
      usageException(
          exactly == 1 ? 'Give one flow file.' : 'Give at least one file.');
    }
    return [
      for (final p in paths)
        if (FileSystemEntity.isDirectorySync(p))
          ...(Directory(p)
              .listSync()
              .whereType<File>()
              .where((f) => f.path.endsWith('.json'))
              .toList()
            ..sort((a, b) => a.path.compareTo(b.path)))
        else if (File(p).existsSync())
          File(p)
        else
          throw UsageException('No such file: $p', usage),
    ];
  }

  /// Reads [file] as JSON, or returns why it can't be read.
  (Object?, String?) readJson(File file) {
    try {
      return (jsonDecode(file.readAsStringSync()), null);
    } on FormatException catch (x) {
      return (null, 'not valid JSON: ${x.message}');
    } on FileSystemException catch (x) {
      return (null, x.message);
    }
  }

  String plural(int n, String word) => '$n $word${n == 1 ? '' : 's'}';
}

final class _Validate extends _Command {
  _Validate(super.out, super.err) {
    argParser
      ..addOption('app',
          valueHelp: 'manifest.json',
          help: 'Also check names against what an app version provides.')
      ..addFlag('strict', negatable: false, help: 'Fail on warnings too.')
      ..addFlag('json', negatable: false, help: 'Print a JSON report.');
  }

  @override
  String get name => 'validate';

  @override
  String get description =>
      'Check flows: SPEC §6, and with --app the names the app provides.';

  @override
  String get invocation =>
      'sdflow validate <flow.json|dir>... [--app manifest.json]';

  @override
  int run() {
    final files = this.files();
    AppManifest? app;
    if (argResults!['app'] case final String path) {
      if (!File(path).existsSync()) usageException('No such file: $path');
      final (manifest, problem) = readJson(File(path));
      try {
        if (problem != null) throw FormatException(problem);
        app = AppManifest.fromJson(manifest);
      } on FormatException catch (x) {
        usageException('$path: ${x.message}');
      }
    }
    final strict = argResults!['strict'] == true;
    var errors = 0, warnings = 0, failed = 0;
    final report = <JsonMap>[];
    final read = [for (final file in files) (file, readJson(file))];
    // Subflows resolve among the files of this run (SPEC §13.2).
    final flows = subflowsOf([for (final (_, (json, _)) in read) json]);
    for (final (file, (flow, problem)) in read) {
      final problems = problem != null
          ? [Problem('error', 'invalid_json', '', problem)]
          : validateFlow(flow, app: app, flows: flows);
      final e = problems.where((p) => p.isError).length;
      errors += e;
      warnings += problems.length - e;
      if (e > 0 || (strict && problems.isNotEmpty)) failed++;
      report.add({
        'file': file.path,
        'problems': [for (final p in problems) p.toJson()],
      });
      if (!asJson) {
        for (final p in problems) {
          out.writeln('${file.path}: ${p.severity} ${p.code}'
              '${p.path.isEmpty ? '' : ' at ${p.path}'}: ${p.message}');
        }
      }
    }
    if (asJson) {
      out.writeln(
          const JsonEncoder.withIndent('  ').convert({'files': report}));
    } else {
      out.writeln('${plural(errors, 'error')}, ${plural(warnings, 'warning')} '
          'in ${files.length == 1 ? '1 file' : '$failed of ${files.length} files'}');
    }
    return failed == 0 ? 0 : 1;
  }
}

final class _Simulate extends _Command {
  _Simulate(super.out, super.err) {
    argParser.addFlag('json', negatable: false, help: 'Print a JSON report.');
  }

  @override
  String get name => 'simulate';

  @override
  String get description =>
      'Run scenarios: events, stubs and a virtual clock, with expectations.';

  @override
  String get invocation => 'sdflow simulate <scenario.json|dir>...';

  @override
  int run() {
    final results = <(File, ScenarioResult)>[];
    for (final file in files()) {
      results.add((file, _run(file)));
    }

    final failed = results.where((r) => !r.$2.passed).length;

    if (asJson) {
      out.writeln(const JsonEncoder.withIndent('  ').convert({
        'scenarios': [
          for (final (file, r) in results) {'file': file.path, ...r.toJson()},
        ],
      }));
    } else {
      for (final (file, r) in results) {
        out.writeln('${r.passed ? '✓' : '✗'} ${r.name}  (${file.path})');
        for (final line in r.trace) {
          out.writeln('    $line');
        }
        for (final f in r.failures) {
          out.writeln('    ✗ ${f.replaceAll('\n', '\n      ')}');
        }
      }
      out.writeln('${plural(results.length, 'scenario')}, '
          '${plural(failed, 'failure')}');
    }
    return failed == 0 ? 0 : 1;
  }

  ScenarioResult _run(File file) {
    final fallback = file.uri.pathSegments.last;
    final (scenario, problem) = readJson(file);
    if (scenario is! JsonMap) {
      return ScenarioResult.failed(
          fallback, problem ?? 'a scenario must be a JSON object');
    }
    final name = scenario['name'] as String? ?? fallback;
    // A string is a flow file, relative to the scenario (SPEC §13.3).
    String? failure;
    Object? load(Object? flow) {
      if (flow is! String || failure != null) return flow;
      final path = File.fromUri(file.absolute.uri.resolve(flow));
      if (!path.existsSync()) {
        failure = 'no flow file at ${path.path}';
        return null;
      }
      final (json, problem) = readJson(path);
      if (problem != null) failure = '${path.path}: $problem';
      return json;
    }

    final definition = load(scenario['definition']);
    final flows = switch (scenario['flows']) {
      final List<Object?> list => [for (final f in list) load(f)],
      _ => null,
    };
    if (failure case final String reason) {
      return ScenarioResult.failed(name, reason);
    }
    return runScenario(scenario, definition,
        fallbackName: fallback, flows: flows);
  }
}

final class _Graph extends _Command {
  _Graph(super.out, super.err) {
    argParser
      ..addOption('format',
          allowed: ['mermaid', 'dot'],
          defaultsTo: 'mermaid',
          help: 'Mermaid renders on GitHub; dot is for Graphviz.')
      ..addOption('output',
          abbr: 'o',
          valueHelp: 'file',
          help: 'Write to a file instead of standard output.');
  }

  @override
  String get name => 'graph';

  @override
  String get description => 'Draw a flow as a Mermaid or Graphviz diagram.';

  @override
  String get invocation =>
      'sdflow graph <flow.json> [--format mermaid|dot] [-o file]';

  @override
  int run() {
    final file = files(exactly: 1).single;
    final (flow, problem) = readJson(file);
    final problems = problem != null
        ? [Problem('error', 'invalid_json', '', problem)]
        : validateFlow(flow).where((p) => p.isError).toList();
    if (problems.isNotEmpty) {
      for (final p in problems) {
        err.writeln('${file.path}: ${p.code} at ${p.path}: ${p.message}');
      }
      return 1;
    }
    final flowJson = flow! as JsonMap;
    final text =
        argResults!['format'] == 'dot' ? toDot(flowJson) : toMermaid(flowJson);
    if (argResults!['output'] case final String path) {
      File(path).writeAsStringSync(text);
    } else {
      out.write(text);
    }
    return 0;
  }
}
