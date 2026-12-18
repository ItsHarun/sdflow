import 'dart:convert';
import 'dart:io';

import 'package:sdflow/sdflow.dart';
import 'package:sdflow_cli/src/graph.dart';
import 'package:test/test.dart';

JsonMap _read(String path) =>
    jsonDecode(File(path).readAsStringSync()) as JsonMap;

void main() {
  // Every kind of edge: events, a registered guard by name and as
  // {type, params}, an expression guard, an internal transition, `after`,
  // `always`, an invoke's done and error, a compound state's own transition
  // and onDone, and finals at both levels. Both outputs were checked by
  // rendering them with Mermaid 11 and Graphviz.
  final flow = _read('test/goldens/every_edge.json');

  test('Mermaid matches the golden', () {
    expect(toMermaid(flow),
        File('test/goldens/every_edge.mmd').readAsStringSync());
  });

  test('DOT matches the golden', () {
    expect(toDot(flow), File('test/goldens/every_edge.dot').readAsStringSync());
  });

  test('states named like Mermaid keywords are drawn under an alias', () {
    final mermaid = toMermaid({
      'sdflow': 1,
      'id': 'k',
      'version': '1',
      'initial': 'note',
      'states': {
        'note': {
          'initial': 'end',
          'states': {
            'end': {
              'on': {'NEXT': 'Direction'}
            },
            'Direction': {'type': 'final'},
          },
        },
      },
    });
    expect(mermaid, contains('state "note" as note_ {'));
    expect(mermaid, contains('state "end" as end_'));
    expect(mermaid, contains('state "Direction" as Direction_'));
    expect(mermaid, contains('end_ --> Direction_: NEXT'));
    expect(mermaid, isNot(contains(' note\n')));
  });

  test('the example flow draws as its README shows', () {
    final readme = File('example/README.md').readAsStringSync();
    final mermaid = toMermaid(_read('example/flows/sign_in.json'));
    expect(readme, contains('```mermaid\n$mermaid```'));
  });
}
