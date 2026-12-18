import 'dart:convert';
import 'dart:io';

import 'package:sdflow/sdflow.dart';
import 'package:sdflow_cli/sdflow_cli.dart';
import 'package:sdflow_cli/src/cli.dart' show packageVersion;
import 'package:test/test.dart';

/// Runs the CLI in-process and returns its exit code and output.
Future<(int, String, String)> _sdflow(List<String> args) async {
  final out = StringBuffer(), err = StringBuffer();
  final code = await runCli(args, out: out, err: err);
  return (code, '$out', '$err');
}

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('sdflow_cli_test'));
  tearDown(() => tmp.deleteSync(recursive: true));

  File write(String name, Object json) =>
      File('${tmp.path}/$name')..writeAsStringSync(jsonEncode(json));

  test('--version matches the pubspec', () async {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, contains('\nversion: $packageVersion\n'));
    expect(await _sdflow(['--version']), (0, 'sdflow $packageVersion\n', ''));
  });

  group('a bad command line exits 64', () {
    for (final args in [
      <String>[],
      ['frobnicate'],
      ['validate'],
      ['validate', 'missing.json'],
      ['validate', 'example/flows', '--app', 'missing.json'],
      ['graph', 'example/flows/sign_in.json', '--format', 'svg'],
      ['graph', 'example/flows/sign_in.json', 'example/flows/sign_in.json'],
    ]) {
      test(args.join(' '), () async => expect((await _sdflow(args)).$1, 64));
    }
  });

  test('a malformed manifest is a usage error naming the file', () async {
    final app = write('app.json', {'service': <String>[]});
    final (code, _, err) =
        await _sdflow(['validate', 'example/flows', '--app', app.path]);
    expect(code, 64);
    expect(err, contains('unknown key "service"'));
  });

  group('validate', () {
    test('passes the example against its app', () async {
      expect(
          await _sdflow(
              ['validate', 'example/flows', '--app', 'example/app.json']),
          (0, '0 errors, 0 warnings in 1 file\n', ''));
    });

    test('fails on an older app that lacks a view, one line per problem',
        () async {
      final app = write('old_app.json', {
        'views': ['text_input', 'loading', 'message'],
      });
      final (code, out, _) = await _sdflow(
          ['validate', 'example/flows/sign_in.json', '--app', app.path]);
      expect(code, 1);
      expect(out.split('\n'), [
        'example/flows/sign_in.json: error unknown_view at '
            '/states/code/meta/view: the app has no view "code_input"',
        '1 error, 0 warnings in 1 file',
        '',
      ]);
    });

    test('counts files and reads invalid JSON as an error', () async {
      write('a.json', {'not': 'a flow'});
      File('${tmp.path}/b.json').writeAsStringSync('{');
      final (code, out, _) = await _sdflow(['validate', tmp.path]);
      expect(code, 1);
      expect(out, contains('b.json: error invalid_json: not valid JSON'));
      expect(out, endsWith('in 2 of 2 files\n'));
    });

    test('warnings fail only with --strict', () async {
      final flow =
          jsonDecode(File('example/flows/sign_in.json').readAsStringSync())
              as Map;
      (flow['states'] as Map)['orphan'] = {'type': 'final'};
      final file = write('orphan.json', flow);
      expect((await _sdflow(['validate', file.path])).$1, 0);
      expect((await _sdflow(['validate', file.path, '--strict'])).$1, 1);
    });

    test('--json reports every problem', () async {
      final (code, out, _) =
          await _sdflow(['validate', 'example/flows', '--json']);
      expect(code, 0);
      expect(jsonDecode(out), {
        'files': [
          {'file': 'example/flows/sign_in.json', 'problems': <Object?>[]},
        ],
      });
    });
  });

  group('simulate', () {
    test('runs the example scenarios with a flow file beside them', () async {
      final (code, out, _) = await _sdflow(['simulate', 'example/scenarios']);
      expect(code, 0);
      expect(out, contains('✓ a code expires after five minutes'));
      expect(out, endsWith('2 scenarios, 0 failures\n'));
    });

    test('fails when the flow file is missing', () async {
      final scenario =
          write('s.json', {'name': 'lost', 'definition': 'nope.json'});
      final (code, out, _) = await _sdflow(['simulate', scenario.path]);
      expect(code, 1);
      expect(out, contains('✗ lost'));
      expect(out, contains('no flow file at ${tmp.path}/nope.json'));
    });

    test('--json reports the trace and failures', () async {
      final (_, out, _) = await _sdflow(
          ['simulate', 'example/scenarios/signs_in.json', '--json']);
      final report = jsonDecode(out) as Map;
      final scenario = (report['scenarios'] as List).single as Map;
      expect(scenario['passed'], isTrue);
      expect(scenario['trace'], hasLength(4));
    });
  });

  group('graph', () {
    test('writes Mermaid to standard output', () async {
      final (code, out, _) =
          await _sdflow(['graph', 'example/flows/sign_in.json']);
      expect(code, 0);
      expect(out, startsWith('stateDiagram-v2\n  [*] --> phone\n'));
    });

    test('writes DOT to a file', () async {
      final file = '${tmp.path}/flow.dot';
      final (code, out, _) = await _sdflow([
        'graph',
        'example/flows/sign_in.json',
        '--format',
        'dot',
        '-o',
        file
      ]);
      expect((code, out), (0, ''));
      expect(File(file).readAsStringSync(), startsWith('digraph "sign_in" {'));
    });

    test('refuses an invalid flow', () async {
      final flow = write('bad.json', {'sdflow': 1});
      final (code, out, err) = await _sdflow(['graph', flow.path]);
      expect((code, out), (1, ''));
      expect(err, contains('missing_field'));
    });
  });

  group('subflows', () {
    JsonMap flow(String id, JsonMap states, {String initial = 'a'}) => {
          'sdflow': 1,
          'id': id,
          'version': '1',
          'initial': initial,
          'states': states,
        };
    final checkout = flow('checkout', {
      'a': {
        'on': {'NEXT': 'address'},
      },
      'address': {
        'invoke': {'flow': 'addr', 'onDone': 'paid'},
      },
      'paid': {'type': 'final'},
    });
    final addr = flow('addr', {
      'a': {
        'invoke': {'src': 'geocode', 'onDone': 'done'},
      },
      'done': {'type': 'final'},
    });

    test('validate resolves subflows among the files given', () async {
      final parent = write('checkout.json', checkout).path;
      final child = write('addr.json', addr).path;

      expect((await _sdflow(['validate', parent, child])).$1, 0);
      final (code, out, _) = await _sdflow(['validate', parent]);
      expect(code, 1);
      expect(
          out, contains('error unknown_flow at /states/address/invoke/flow'));
    });

    test('validate reports a cycle in each file on it', () async {
      final loop = flow('addr', {
        'a': {
          'invoke': {'flow': 'checkout', 'onDone': 'done'},
        },
        'done': {'type': 'final'},
      });
      final (code, out, _) = await _sdflow([
        'validate',
        write('checkout.json', checkout).path,
        write('addr.json', loop).path,
      ]);
      expect(code, 1);
      expect(
          out, contains('checkout.json: error flow_cycle at /states/address'));
      expect(out, contains('addr.json: error flow_cycle at /states/a'));
    });

    test('--app reports a flow that runs itself once', () async {
      final self = flow('self', {
        'a': {
          'invoke': {'flow': 'self', 'onDone': 'done'},
        },
        'done': {'type': 'final'},
      });
      final (code, out, _) = await _sdflow([
        'validate',
        write('self.json', self).path,
        '--app',
        write('app.json', <String, Object?>{}).path,
      ]);
      expect(code, 1);
      expect('flow_cycle'.allMatches(out), hasLength(1));
    });

    test('--app reports a subflow\'s names in its own file', () async {
      final app = write('app.json', {'services': <String>[]}).path;
      final (code, out, _) = await _sdflow([
        'validate',
        write('checkout.json', checkout).path,
        write('addr.json', addr).path,
        '--app',
        app,
      ]);
      expect(code, 1);
      expect(out, contains('addr.json: error unknown_service'));
      expect(out, isNot(contains('checkout.json: error')));
    });

    test('simulate reads subflow files and checks expect.child', () async {
      write('checkout.json', checkout);
      write('addr.json', addr);
      final scenario = write('s.json', {
        'name': 'checkout',
        'definition': 'checkout.json',
        'flows': ['addr.json'],
        'registry': {
          'services': {
            'geocode': {'resolve': null},
          },
        },
        'steps': [
          {
            'send': {'type': 'NEXT'},
            'expect': {'state': 'paid', 'child': null},
          },
          {
            'expect': {
              'child': {'state': 'a'},
            },
          },
        ],
      }).path;
      final (code, out, _) = await _sdflow(['simulate', scenario]);
      expect(code, 1);
      expect(out, contains('→ address → addr:a → addr:done → paid  addr done'));
      expect(out,
          contains('step 1 (check): expected child {"state":"a"}, got null'));
    });

    test('simulate reports a malformed subflow in an expectIssues scenario',
        () async {
      final scenario = write('s.json', {
        'name': 'bad subflow',
        'definition': checkout,
        'flows': [
          flow('addr', {
            'a': {
              'invoke': {'src': 3},
            },
          }),
        ],
        'expectIssues': [
          {'code': 'unknown_flow', 'path': '/states/address/invoke/flow'},
        ],
      }).path;
      final (code, out, err) = await _sdflow(['simulate', scenario]);
      expect(code, 1);
      expect(out, contains('subflow "addr" is invalid'));
      expect(err, isNot(contains('TypeError')));
    });

    test('graph names the flow a state runs', () async {
      final path = write('checkout.json', checkout).path;
      final (code, mermaid, _) = await _sdflow(['graph', path]);
      expect(code, 0);
      expect(mermaid, contains('state "address → addr" as address'));
      expect(mermaid, contains('address --> paid: done'));
      final (_, dot, _) = await _sdflow(['graph', path, '--format', 'dot']);
      expect(dot, contains('"address" [label="address → addr"];'));
    });
  });

  test('the installed command runs end to end', () async {
    final result = await Process.run(Platform.resolvedExecutable, [
      'run',
      'bin/sdflow.dart',
      'validate',
      'example/flows',
      '--app',
      'example/app.json'
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect(result.stdout, '0 errors, 0 warnings in 1 file\n');
  });
}
