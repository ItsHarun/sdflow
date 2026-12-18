import 'package:test/test.dart';

import 'support/fixtures.dart';

/// Checks that every conformance fixture follows the format documented in
/// `conformance/README.md`, so a malformed fixture fails loudly instead of
/// silently testing nothing.
void main() {
  final files = fixtureFiles();

  test('suite is not empty', () => expect(files, isNotEmpty));

  test('fixture names are unique', () {
    final names = files.map((f) => readFixture(f)['name']).toList();
    expect(names.toSet().length, names.length);
  });

  for (final file in files) {
    test(file.uri.pathSegments.last, () {
      final fixture = readFixture(file);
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
        expect(
            ['send', 'back', 'advance', 'setStore'].where(s.containsKey).length,
            lessThan(2));
        final expectations = s['expect'] as Map<String, Object?>? ?? const {};
        expect(expectations.keys, everyElement(isIn(expectKeys)));
        for (var c = expectations['child']; c != null;) {
          final child = c as Map<String, Object?>;
          expect(child.keys, everyElement(isIn(snapshotExpectKeys)));
          c = child['child'];
        }
      }

      for (final flow in (fixture['flows'] as List<Object?>? ?? const [])) {
        expect(flow, isA<Map<String, Object?>>());
      }

      final stores = fixture['stores'] as Map<String, Object?>? ?? const {};
      for (final store in stores.values) {
        final s = store as Map<String, Object?>;
        expect(s.keys, everyElement(isIn(const {'value', 'writable'})));
        expect(s['value'], isA<Map<String, Object?>>());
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
  'flows',
  'stores',
  'registry',
  'start',
  'steps',
  'expectIssues',
};
const _stepKeys = {'send', 'back', 'advance', 'setStore', 'expect'};
