import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

/// Checks that every conformance fixture follows the format documented in
/// `conformance/README.md`. The behavioural runner arrives with the engine.
void main() {
  final dir = Directory('../../conformance');
  final files = dir
      .listSync()
      .whereType<File>()
      .where((f) => f.path.endsWith('.json'))
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));

  test('suite is not empty', () => expect(files, isNotEmpty));

  test('fixture names are unique', () {
    final names = files.map((f) => _read(f)['name']).toList();
    expect(names.toSet().length, names.length);
  });

  for (final file in files) {
    test(file.uri.pathSegments.last, () {
      final fixture = _read(file);
      expect(fixture.keys, everyElement(isIn(_fixtureKeys)));
      expect(fixture['name'], isA<String>());
      expect(fixture['spec'], isA<List<Object?>>());
      expect(fixture['definition'], isA<Map<String, Object?>>());
      expect(
        fixture.containsKey('steps') != fixture.containsKey('expectIssues'),
        isTrue,
        reason: 'needs exactly one of steps / expectIssues',
      );

      for (final step in (fixture['steps'] as List<Object?>? ?? const [])) {
        final s = step as Map<String, Object?>;
        expect(s.keys, everyElement(isIn(_stepKeys)));
        expect(s.containsKey('send') && s.containsKey('back'), isFalse);
        final expectations = s['expect'] as Map<String, Object?>? ?? const {};
        expect(expectations.keys, everyElement(isIn(_expectKeys)));
      }

      for (final issue
          in (fixture['expectIssues'] as List<Object?>? ?? const [])) {
        final i = issue as Map<String, Object?>;
        expect(i['code'], isA<String>());
        expect(i['path'], startsWith('/'));
      }
    });
  }
}

const _fixtureKeys = {
  'name',
  'spec',
  'definition',
  'registry',
  'start',
  'steps',
  'expectIssues',
};
const _stepKeys = {'send', 'back', 'expect'};
const _expectKeys = {
  'state',
  'status',
  'context',
  'output',
  'history',
  'canGoBack',
  'actionsCalled',
  'servicesCalled',
};

Map<String, Object?> _read(File file) =>
    jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
