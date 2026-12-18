import 'dart:convert';
import 'dart:io';

/// The conformance fixtures at the repository root, sorted by file name.
List<File> fixtureFiles() => Directory('../../conformance')
    .listSync()
    .whereType<File>()
    .where((f) => f.path.endsWith('.json'))
    .toList()
  ..sort((a, b) => a.path.compareTo(b.path));

/// Reads one fixture.
Map<String, Object?> readFixture(File file) =>
    jsonDecode(file.readAsStringSync()) as Map<String, Object?>;

/// Every key a step's `expect` may use (conformance/README.md).
const expectKeys = {
  'state',
  'status',
  'errorCode',
  'context',
  'output',
  'history',
  'canGoBack',
  'formErrors',
  'timers',
  'actionsCalled',
  'servicesCalled',
  'stores',
  'child',
};

/// The `expect` keys that describe a snapshot, so they also apply to
/// `expect.child` (conformance/README.md).
const snapshotExpectKeys = {
  'state',
  'status',
  'errorCode',
  'context',
  'output',
  'history',
  'formErrors',
  'timers',
  'child',
};
