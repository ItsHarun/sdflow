import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:sdflow/sdflow.dart';
import 'package:sdflow/src/json.dart';
import 'package:test/test.dart';

JsonMap _flow(JsonMap states, {String initial = 'a'}) => {
      'sdflow': 1,
      'id': 'test',
      'version': '1',
      'initial': initial,
      'states': states,
    };

final _loadingFlow = FlowDefinition.parse(_flow({
  'loading': {
    'invoke': {'src': 'load', 'onDone': 'ready'},
    'on': {'CANCEL': 'idle'},
  },
  'idle': {
    'on': {'RETRY': 'loading'},
  },
  'ready': {'type': 'final'},
}, initial: 'loading'));

void main() {
  group('services', () {
    test('a result arriving after the state was left is discarded', () async {
      final pending = Completer<Object?>();
      late CancellationSignal signal;
      final engine = FlowEngine(_loadingFlow,
          registry: FlowRegistry(services: {
            'load': (args) {
              signal = args.signal;
              return pending.future;
            },
          }))
        ..start();

      engine.send(const FlowEvent('CANCEL'));
      expect(signal.isCancelled, isTrue);
      pending.complete({'late': true});
      await engine.settled;

      expect(engine.snapshot.state, 'idle');
    });

    test('dispose cancels the running service and settles', () async {
      late CancellationSignal signal;
      final engine = FlowEngine(_loadingFlow,
          registry: FlowRegistry(services: {
            'load': (args) {
              signal = args.signal;
              return Completer<Object?>().future;
            },
          }))
        ..start();

      engine.dispose();

      expect(signal.isCancelled, isTrue);
      await expectLater(engine.settled, completes);
      expect(() => engine.send(const FlowEvent('CANCEL')), throwsStateError);
    });

    test('a non-JSON result becomes an invalid_output error', () async {
      final engine = FlowEngine(_loadingFlow,
          registry:
              FlowRegistry(services: {'load': (_) async => DateTime(2026)}))
        ..start();
      await engine.settled;

      expect(engine.snapshot.status, FlowStatus.error);
      expect(engine.snapshot.error?.code, 'invalid_output');
    });

    test('a synchronous throw is handled like a failed future', () async {
      final engine = FlowEngine(_loadingFlow,
          registry:
              FlowRegistry(services: {'load': (_) => throw StateError('boom')}))
        ..start();
      await engine.settled;

      expect(engine.snapshot.error?.code, 'unknown');
    });
  });

  group('snapshots', () {
    test('round-trip through JSON and resume, restarting the invoke', () async {
      var calls = 0;
      final hanging = FlowEngine(_loadingFlow,
          registry: FlowRegistry(services: {
            'load': (_) {
              calls++;
              return Completer<Object?>().future;
            },
          }))
        ..start();
      final saved =
          jsonDecode(jsonEncode(hanging.snapshot.toJson())) as JsonMap;
      hanging.dispose();

      final resumed = FlowEngine.restore(
        _loadingFlow,
        FlowSnapshot.fromJson(saved),
        registry: FlowRegistry(services: {
          'load': (_) async {
            calls++;
            return null;
          },
        }),
      );
      await resumed.settled;

      expect(calls, 2);
      expect(resumed.snapshot.status, FlowStatus.done);
    });

    test('fromJson reports malformed input as FormatException', () {
      final valid = {
        'flowId': 'test',
        'flowVersion': '1',
        'status': 'active',
        'state': 'a',
        'context': <String, Object?>{},
        'history': <Object?>[],
      };
      expect(FlowSnapshot.fromJson(valid).state, 'a');
      for (final broken in [
        {...valid, 'state': 7},
        {
          ...valid,
          'history': [1],
        },
        {...valid, 'status': 'paused'},
        {...valid}..remove('context'),
      ]) {
        expect(() => FlowSnapshot.fromJson(broken), throwsFormatException,
            reason: '$broken');
      }
    });

    test('restore rejects a snapshot from another version', () {
      final other = FlowDefinition.parse({
        ..._flow({
          'a': {'type': 'final'},
        }),
        'version': '2',
      });
      final engine = FlowEngine(
          FlowDefinition.parse(_flow({
            'a': {'type': 'final'},
          })),
          registry: const FlowRegistry())
        ..start();

      expect(
        () => FlowEngine.restore(other, engine.snapshot,
            registry: const FlowRegistry()),
        throwsA(isA<FlowRestoreException>()),
      );
    });

    test('snapshots are immutable', () {
      final engine = FlowEngine(
          FlowDefinition.parse({
            ..._flow({
              'a': {'type': 'final'},
            }),
            'context': {
              'list': [1],
            },
          }),
          registry: const FlowRegistry())
        ..start();

      expect(() => (engine.snapshot.context['list']! as List).add(2),
          throwsUnsupportedError);
    });

    test('changes emits after each event that moved the flow', () async {
      final engine = FlowEngine(
          FlowDefinition.parse(_flow({
            'a': {
              'on': {'NEXT': 'b'},
            },
            'b': {'type': 'final'},
          })),
          registry: const FlowRegistry());
      final states = <String?>[];
      engine.changes.listen((s) => states.add(s.state));

      engine
        ..start()
        ..send(const FlowEvent('IGNORED'))
        ..send(const FlowEvent('NEXT'));
      await pumpEventQueue();

      expect(states, ['a', 'b']);
    });
  });

  group('robustness', () {
    test('a throwing guard counts as false and is reported', () {
      final observer = _Recorder();
      final engine = FlowEngine(
          FlowDefinition.parse(_flow({
            'a': {
              'on': {
                'NEXT': [
                  {'target': 'b', 'guard': 'explodes'},
                  {'target': 'c'},
                ],
              },
            },
            'b': {'type': 'final'},
            'c': {'type': 'final'},
          })),
          registry: FlowRegistry(
              guards: {'explodes': (_) => throw StateError('boom')}),
          observer: observer)
        ..start()
        ..send(const FlowEvent('NEXT'));

      expect(engine.snapshot.state, 'c');
      expect(observer.errors, ['guard_failed']);
    });

    test('a throwing observer cannot break the flow', () {
      final engine = FlowEngine(
          FlowDefinition.parse(_flow({
            'a': {
              'on': {'NEXT': 'b'},
            },
            'b': {'type': 'final'},
          })),
          registry: const FlowRegistry(),
          observer: _Explosive())
        ..start()
        ..send(const FlowEvent('NEXT'));

      expect(engine.snapshot.status, FlowStatus.done);
    });

    test('events sent from an action run after the current one', () {
      late FlowEngine engine;
      final order = <String>[];
      engine = FlowEngine(
          FlowDefinition.parse(_flow({
            'a': {
              'on': {
                'GO': {'target': 'b', 'actions': 'chain'},
              },
            },
            'b': {
              'entry': 'enteredB',
              'on': {'NEXT': 'c'},
            },
            'c': {'type': 'final'},
          })),
          registry: FlowRegistry(actions: {
            'chain': (_) {
              order.add('chain');
              engine.send(const FlowEvent('NEXT'));
            },
            'enteredB': (_) => order.add('enteredB'),
          }));
      engine
        ..start()
        ..send(const FlowEvent('GO'));

      expect(order, ['chain', 'enteredB']);
      expect(engine.snapshot.state, 'c');
    });
  });

  test('a throwing action is reported and the remaining actions still run', () {
    final observer = _Recorder();
    final engine = FlowEngine(
        FlowDefinition.parse(_flow({
          'a': {
            'on': {
              'GO': {
                'target': 'b',
                'actions': [
                  'explodes',
                  {
                    'type': 'assign',
                    'params': {'path': '/after', 'value': true},
                  },
                ],
              },
            },
          },
          'b': {'type': 'final'},
        })),
        registry: FlowRegistry(
            actions: {'explodes': (_) => throw StateError('boom')}),
        observer: observer);
    engine
      ..start()
      ..send(const FlowEvent('GO'));

    expect(observer.errors, ['action_failed']);
    expect(engine.snapshot.context, {'after': true});
    expect(engine.snapshot.status, FlowStatus.done);
  });

  group('API misuse', () {
    final definition = FlowDefinition.parse(_flow({
      'a': {'type': 'final'},
    }));

    test('send before start is a StateError', () {
      expect(
        () => FlowEngine(definition, registry: const FlowRegistry())
            .send(const FlowEvent('X')),
        throwsStateError,
      );
    });

    test('reserved event names are rejected', () {
      final engine = FlowEngine(definition, registry: const FlowRegistry())
        ..start();
      expect(() => engine.send(const FlowEvent('sdflow.init')),
          throwsArgumentError);
    });

    test('a registry cannot redefine a built-in action', () {
      expect(
        () => FlowEngine(definition,
            registry: FlowRegistry(actions: {'assign': (_) {}})),
        throwsArgumentError,
      );
    });
  });

  group('definition', () {
    test('each validation code is reported for its rule', () {
      Set<String> codesOf(JsonMap raw) {
        try {
          FlowDefinition.parse(raw);
          return const {};
        } on FlowDefinitionException catch (e) {
          return {for (final issue in e.issues) issue.code};
        }
      }

      JsonMap withAction(JsonMap action) => _flow({
            'a': {
              'on': {
                'GO': {
                  'target': 'b',
                  'actions': [action],
                },
              },
            },
            'b': {'type': 'final'},
          });

      final cases = <(String, JsonMap)>[
        (
          'missing_field',
          {
            ..._flow({
              'a': {'type': 'final'}
            })
          }..remove('sdflow')
        ),
        (
          'invalid_value',
          _flow({
            'a': {'type': 'parallel'}
          })
        ),
        (
          'output_on_non_final',
          _flow({
            'a': {
              'output': '/context',
              'on': {'GO': 'b'},
            },
            'b': {'type': 'final'},
          }),
        ),
        (
          'reserved_event',
          _flow({
            'a': {
              'on': {'sdflow.init': 'b'},
            },
            'b': {'type': 'final'},
          }),
        ),
        (
          'builtin_params',
          withAction({
            'type': 'increment',
            'params': {'path': '/count', 'by': 'two'},
          }),
        ),
        (
          'invalid_pointer',
          withAction({
            'type': 'assign',
            'params': {'path': '/name', 'from': 'name'},
          }),
        ),
        (
          'invalid_pointer',
          withAction({
            'type': 'unset',
            'params': {'path': 'name'},
          }),
        ),
      ];
      for (final (code, raw) in cases) {
        expect(codesOf(raw), contains(code), reason: code);
      }
    });

    test('reports every issue, not just the first', () {
      expect(
        () => FlowDefinition.parse({
          'sdflow': 1,
          'id': '9bad',
          'version': '1',
          'initial': 'missing',
          'typo': true,
          'states': {
            'a': {
              'on': {'lower': 'nowhere'},
            },
          },
        }),
        throwsA(isA<FlowDefinitionException>().having(
          (e) => e.issues.map((i) => i.code),
          'codes',
          containsAll([
            'unknown_field',
            'invalid_name',
            'unknown_initial',
            'unknown_target',
          ]),
        )),
      );
    });

    test("metaOf returns a state's meta and rejects unknown states", () {
      final definition = FlowDefinition.parse(_flow({
        'a': {
          'meta': {'view': 'intro'},
          'on': {'NEXT': 'b'},
        },
        'b': {'type': 'final'},
      }));
      expect(definition.metaOf('a'), {'view': 'intro'});
      expect(definition.metaOf('b'), isEmpty);
      expect(() => definition.metaOf('zzz'), throwsArgumentError);
    });

    test('warns about unreachable states and a missing final state', () {
      final definition = FlowDefinition.parse(_flow({
        'a': {
          'on': {'NEXT': 'a'},
        },
        'orphan': <String, Object?>{},
      }));
      expect(definition.warnings.map((w) => w.code),
          ['unreachable_state', 'no_final_state']);
    });
  });

  group('forms', () {
    JsonMap withForm(JsonMap form, {JsonMap? on}) => _flow({
          'a': {
            'form': form,
            'on': on ?? {'SUBMIT': 'done'},
          },
          'done': {'type': 'final'},
        });

    List<FlowIssue> issuesOf(JsonMap form) {
      try {
        FlowDefinition.parse(withForm(form));
        return const [];
      } on FlowDefinitionException catch (e) {
        return e.issues;
      }
    }

    final profile = FlowDefinition.parse(withForm({
      'fields': {
        'name': {
          'type': 'string',
          'title': 'Name',
          'required': true,
          'bind': '/user/name',
        },
        'age': {'type': 'integer', 'minimum': 13, 'bind': '/user/age'},
        'confirm': {'type': 'boolean'},
      },
      'rules': [
        {
          'check': {
            '!=': [
              {'var': 'context.banned'},
              true,
            ],
          },
          'message': 'Not allowed',
        },
      ],
    }));

    test('formOf exposes fields in order with their schema', () {
      final form = profile.formOf('a')!;
      expect(form.event, 'SUBMIT');
      expect(form.fields.map((f) => f.name), ['name', 'age', 'confirm']);
      expect(form.fields.first.title, 'Name');
      expect(form.fields.first.isRequired, isTrue);
      expect(form.fields.first.bind, '/user/name');
      expect(form.fields[1].schema['minimum'], 13);
      expect(profile.formOf('done'), isNull);
      expect(() => profile.formOf('nope'), throwsArgumentError);
    });

    test('initialValues prefills bound fields from context', () {
      final form = profile.formOf('a')!;
      expect(
          form.initialValues({
            'user': {'name': 'Ada'},
          }),
          {'name': 'Ada'});
    });

    test('validate runs field checks, then rules against context', () {
      final form = profile.formOf('a')!;
      expect(form.validate({'age': 12}), {
        'name': const FieldError('required'),
        'age': const FieldError('minimum')
      });
      expect(form.validate({'name': 'Ada'}), isEmpty);
      expect(form.validate({'name': 'Ada'}, context: {'banned': true}),
          {'': const FieldError('rule', 'Not allowed')});
    });

    test('BACK prefill: values bound before leaving are there on return', () {
      final engine = FlowEngine(
          FlowDefinition.parse(_flow({
            'a': {
              'form': {
                'fields': {
                  'name': {'type': 'string', 'bind': '/name'},
                },
              },
              'on': {'SUBMIT': 'b'},
            },
            'b': {
              'on': {'DONE': 'c'},
            },
            'c': {'type': 'final'},
          })),
          registry: const FlowRegistry())
        ..start()
        ..send(const FlowEvent('SUBMIT', data: {'name': 'Ada'}))
        ..back();
      expect(engine.snapshot.state, 'a');
      expect(
          engine.definition.formOf('a')!.initialValues(engine.snapshot.context),
          {'name': 'Ada'});
    });

    test('an invalid submit notifies onFormInvalid and emits a snapshot',
        () async {
      final observer = _FormRecorder();
      final engine = FlowEngine(profile,
          registry: const FlowRegistry(), observer: observer)
        ..start();
      final next = engine.changes.first;
      engine.send(const FlowEvent('SUBMIT', data: {'age': 'x'}));
      expect((await next).formErrors.keys, ['name', 'age']);
      expect(observer.invalid, ['a name:required age:type']);
    });

    test('a rule with a type mismatch fails and reports expression_failed', () {
      final observer = _Recorder();
      final engine = FlowEngine(
          FlowDefinition.parse(withForm({
            'fields': {
              'n': {'type': 'string'},
            },
            'rules': [
              {
                'check': {
                  '<': [
                    {'var': 'event.data.n'},
                    5,
                  ],
                },
                'field': 'n',
                'message': 'too big',
              },
            ],
          })),
          registry: const FlowRegistry(),
          observer: observer)
        ..start()
        ..send(const FlowEvent('SUBMIT', data: {'n': 'abc'}));
      expect(engine.snapshot.state, 'a');
      expect(
          engine.snapshot.formErrors['n'], const FieldError('rule', 'too big'));
      expect(observer.errors, ['expression_failed']);
    });

    test('form errors survive toJson, fromJson and restore', () {
      final engine = FlowEngine(profile, registry: const FlowRegistry())
        ..start()
        ..send(const FlowEvent('SUBMIT', data: {}));
      final json = jsonDecode(jsonEncode(engine.snapshot.toJson())) as JsonMap;
      final snapshot = FlowSnapshot.fromJson(json);
      expect(snapshot.formErrors, {'name': const FieldError('required')});
      final restored =
          FlowEngine.restore(profile, snapshot, registry: const FlowRegistry());
      expect(restored.snapshot.formErrors, snapshot.formErrors);
      final legacy = {...json}..remove('formErrors');
      expect(FlowSnapshot.fromJson(legacy).formErrors, isEmpty);
    });

    test('binding over a non-object stops the flow with assign_conflict', () {
      final engine = FlowEngine(
          FlowDefinition.parse({
            ...withForm({
              'fields': {
                'n': {'type': 'string', 'bind': '/user/name'},
              },
            }),
            'context': {'user': 'not an object'},
          }),
          registry: const FlowRegistry())
        ..start()
        ..send(const FlowEvent('SUBMIT', data: {'n': 'Ada'}));
      expect(engine.snapshot.status, FlowStatus.error);
      expect(engine.snapshot.error!.code, 'assign_conflict');
    });

    test('a form event with no transition is a warning', () {
      final definition = FlowDefinition.parse(withForm({
        'fields': {
          'n': {'type': 'string'},
        },
      }, on: {
        'OTHER': 'done'
      }));
      expect(definition.warnings.map((w) => (w.code, w.path)),
          contains(('unhandled_form_event', '/states/a/form')));
    });

    test('load codes for malformed forms', () {
      List<(String, String)> codes(JsonMap form) =>
          [for (final i in issuesOf(form)) (i.code, i.path)];
      const base = '/states/a/form';
      expect(codes({}), [('missing_field', '$base/fields')]);
      expect(
          codes({
            'event': 'BACK',
            'fields': {
              'n': {'type': 'string'},
            },
          }),
          [('invalid_value', '$base/event')]);
      expect(
          codes({
            'fields': {
              'bad-name': {'type': 'string'},
              'n': {'type': 'date'},
              'm': <String, Object?>{},
            },
          }),
          [
            ('invalid_name', '$base/fields/bad-name'),
            ('invalid_value', '$base/fields/n/type'),
            ('missing_field', '$base/fields/m/type'),
          ]);
      expect(
          codes({
            'fields': {
              'n': {
                'type': 'string',
                'minLength': -1,
                'enum': <Object?>[],
                'const': 3,
                'messages': {'nope': 'x', 'type': 1},
              },
            },
          }),
          [
            ('invalid_value', '$base/fields/n/minLength'),
            ('invalid_value', '$base/fields/n/enum'),
            ('invalid_value', '$base/fields/n/const'),
            ('unknown_field', '$base/fields/n/messages/nope'),
            ('invalid_value', '$base/fields/n/messages/type'),
          ]);
      expect(
          codes({
            'fields': {
              'n': {'type': 'string'},
            },
            'rules': [
              {
                'check': {'nope': 1},
              },
            ],
          }),
          [
            ('missing_field', '$base/rules/0/message'),
            ('unknown_operator', '$base/rules/0/check/nope'),
          ]);
    });
  });

  group('nested states', () {
    final nested = FlowDefinition.parse(_flow({
      'kyc': {
        'meta': {'title': 'Verify'},
        'initial': 'phone',
        'onDone': 'done',
        'states': {
          'phone': {
            'on': {'NEXT': 'docs'},
          },
          'docs': {
            'initial': 'selfie',
            'states': {
              'selfie': {
                'on': {'NEXT': 'kycDone'},
              },
            },
          },
          'kycDone': {'type': 'final'},
        },
      },
      'done': {'type': 'final'},
    }, initial: 'kyc'));

    test('pathOf, parentOf and stateKeys describe the tree', () {
      expect(nested.stateKeys,
          ['kyc', 'phone', 'docs', 'selfie', 'kycDone', 'done']);
      expect(nested.pathOf('selfie'), ['kyc', 'docs', 'selfie']);
      expect(nested.pathOf('done'), ['done']);
      expect(nested.parentOf('selfie'), 'docs');
      expect(nested.parentOf('kyc'), isNull);
      expect(nested.metaOf('kyc'), {'title': 'Verify'});
      expect(() => nested.pathOf('zzz'), throwsArgumentError);
      expect(() => nested.parentOf('zzz'), throwsArgumentError);
      expect(nested.warnings, isEmpty);
    });

    test('observers see leaf keys only', () {
      final seen = <String>[];
      final engine = FlowEngine(nested,
          registry: const FlowRegistry(), observer: _Transitions(seen))
        ..start()
        ..send(const FlowEvent('NEXT'))
        ..send(const FlowEvent('NEXT'));
      expect(seen,
          ['null>phone', 'phone>selfie', 'selfie>kycDone', 'kycDone>done']);
      expect(engine.snapshot.status, FlowStatus.done);
    });

    test('restore rejects a snapshot whose state is a compound state', () {
      final engine = FlowEngine(nested, registry: const FlowRegistry())
        ..start();
      final json = engine.snapshot.toJson()..['state'] = 'kyc';
      expect(
          () => FlowEngine.restore(nested, FlowSnapshot.fromJson(json),
              registry: const FlowRegistry()),
          throwsA(isA<FlowRestoreException>()));
      final history = engine.snapshot.toJson()..['history'] = ['docs'];
      expect(
          () => FlowEngine.restore(nested, FlowSnapshot.fromJson(history),
              registry: const FlowRegistry()),
          throwsA(isA<FlowRestoreException>()));
    });

    test('restore resumes inside a section', () {
      final engine = FlowEngine(nested, registry: const FlowRegistry())
        ..start()
        ..send(const FlowEvent('NEXT'));
      final resumed = FlowEngine.restore(
          nested, FlowSnapshot.fromJson(engine.snapshot.toJson()),
          registry: const FlowRegistry())
        ..back();
      expect(resumed.snapshot.state, 'phone');
    });

    test('warnings follow the nesting', () {
      final definition = FlowDefinition.parse(_flow({
        'sec': {
          'initial': 'a',
          'on': {'SUBMIT': 'out'},
          'states': {
            'a': {
              'form': {
                'fields': {
                  'x': {'type': 'string'},
                },
              },
            },
            'lost': <String, Object?>{},
            'secDone': {'type': 'final'},
          },
        },
        'out': {'type': 'final'},
      }, initial: 'sec'));
      expect(definition.warnings.map((w) => (w.code, w.path)), [
        ('unreachable_state', '/states/sec/states/lost'),
        ('unreachable_state', '/states/sec/states/secDone'),
        ('unhandled_done', '/states/sec'),
      ]);
    });

    test(
        'a target deep in a section makes its ancestors reachable, '
        'not their initial children', () {
      final definition = FlowDefinition.parse(_flow({
        'a': {
          'on': {'GO': 'deep'},
        },
        'sec': {
          'initial': 'first',
          'on': {'OUT': 'done'},
          'states': {
            'first': <String, Object?>{},
            'deep': <String, Object?>{},
          },
        },
        'done': {'type': 'final'},
      }));
      expect(definition.warnings.map((w) => (w.code, w.path)), [
        ('unreachable_state', '/states/sec/states/first'),
      ]);
    });
  });

  group('delayed transitions', () {
    final timed = FlowDefinition.parse(_flow({
      'a': {
        'after': {'1000': 'b', '3000': 'c'},
      },
      'b': {
        'on': {'END': 'done'},
      },
      'c': {
        'on': {'END': 'done'},
      },
      'done': {'type': 'final'},
    }));
    final epoch = DateTime.utc(2026, 12, 20, 10);

    test('the snapshot lists due times, and they survive JSON', () {
      FakeAsync().run((clock) {
        final engine = FlowEngine(timed,
            registry: const FlowRegistry(), now: () => epoch.add(clock.elapsed))
          ..start();
        expect(engine.snapshot.timers, [
          FlowTimer('a', 1000, epoch.add(const Duration(seconds: 1))),
          FlowTimer('a', 3000, epoch.add(const Duration(seconds: 3))),
        ]);
        final json =
            jsonDecode(jsonEncode(engine.snapshot.toJson())) as JsonMap;
        expect((json['timers'] as List).first,
            {'state': 'a', 'delay': 1000, 'due': '2026-12-20T10:00:01.000Z'});
        expect(FlowSnapshot.fromJson(json).timers, engine.snapshot.timers);
        engine.dispose();
      });
    });

    test('restore resumes each timer for the time it had left', () {
      FakeAsync().run((clock) {
        DateTime now() => epoch.add(clock.elapsed);
        final first =
            FlowEngine(timed, registry: const FlowRegistry(), now: now)
              ..start();
        clock.elapse(const Duration(milliseconds: 400));
        final saved = FlowSnapshot.fromJson(
            jsonDecode(jsonEncode(first.snapshot.toJson())) as JsonMap);
        first.dispose();

        final resumed = FlowEngine.restore(timed, saved,
            registry: const FlowRegistry(), now: now);
        clock.elapse(const Duration(milliseconds: 599));
        expect(resumed.snapshot.state, 'a');
        clock.elapse(const Duration(milliseconds: 1));
        expect(resumed.snapshot.state, 'b');
        resumed.dispose();
      });
    });

    test('restore fires timers already due at once, in order', () {
      FakeAsync().run((clock) {
        final first = FlowEngine(timed,
            registry: const FlowRegistry(), now: () => epoch.add(clock.elapsed))
          ..start();
        final saved = first.snapshot;
        first.dispose();
        // Reopened an hour later: both are due; the 1000 ms one wins.
        final resumed = FlowEngine.restore(timed, saved,
            registry: const FlowRegistry(),
            now: () => epoch.add(const Duration(hours: 1)).add(clock.elapsed));
        clock.flushTimers();
        expect(resumed.snapshot.state, 'b');
        expect(resumed.snapshot.timers, isEmpty);
        resumed.dispose();
      });
    });

    test('a snapshot without timers (0.4) starts them afresh', () {
      FakeAsync().run((clock) {
        DateTime now() => epoch.add(clock.elapsed);
        final first =
            FlowEngine(timed, registry: const FlowRegistry(), now: now)
              ..start();
        clock.elapse(const Duration(milliseconds: 900));
        final json = first.snapshot.toJson()..remove('timers');
        first.dispose();
        final resumed = FlowEngine.restore(timed, FlowSnapshot.fromJson(json),
            registry: const FlowRegistry(), now: now);
        clock.elapse(const Duration(milliseconds: 999));
        expect(resumed.snapshot.state, 'a');
        clock.elapse(const Duration(milliseconds: 1));
        expect(resumed.snapshot.state, 'b');
        resumed.dispose();
      });
    });

    test('restore rejects a timer the active states do not have', () {
      final engine = FlowEngine(timed, registry: const FlowRegistry())..start();
      final json = engine.snapshot.toJson()
        ..['timers'] = [
          {'state': 'b', 'delay': 1000, 'due': '2026-12-20T10:00:01.000Z'},
        ];
      engine.dispose();
      expect(
          () => FlowEngine.restore(timed, FlowSnapshot.fromJson(json),
              registry: const FlowRegistry()),
          throwsA(isA<FlowRestoreException>()));
    });

    test('settled does not wait for timers', () async {
      final engine = FlowEngine(timed, registry: const FlowRegistry())..start();
      await engine.settled.timeout(const Duration(seconds: 1));
      expect(engine.snapshot.state, 'a');
      engine.dispose();
    });

    test('dispose cancels timers', () {
      FakeAsync().run((clock) {
        final engine = FlowEngine(timed, registry: const FlowRegistry())
          ..start()
          ..dispose();
        clock.elapse(const Duration(seconds: 10));
        expect(engine.snapshot.state, 'a');
        expect(clock.pendingTimers, isEmpty);
      });
    });

    test('observers see the delayed event', () {
      FakeAsync().run((clock) {
        final seen = <String>[];
        final engine = FlowEngine(timed,
            registry: const FlowRegistry(), observer: _Events(seen))
          ..start();
        clock.elapse(const Duration(seconds: 1));
        expect(seen, ['sdflow.init', 'sdflow.after.1000.a']);
        engine.dispose();
      });
    });
  });

  group('guard expressions', () {
    JsonMap guarded(Object? guard) => _flow({
          'a': {
            'on': {
              'GO': [
                {'target': 'b', 'guard': guard},
                'c',
              ],
            },
          },
          'b': {'type': 'final'},
          'c': {'type': 'final'},
        });

    List<FlowIssue> issuesOf(Object? guard) {
      try {
        FlowDefinition.parse(guarded(guard));
        return const [];
      } on FlowDefinitionException catch (e) {
        return e.issues;
      }
    }

    test('a runtime type mismatch fails the guard and reports it', () {
      final observer = _Recorder();
      final engine = FlowEngine(
          FlowDefinition.parse(guarded({
            '<': [
              {'var': 'event.data.age'},
              18,
            ],
          })),
          registry: const FlowRegistry(),
          observer: observer)
        ..start()
        ..send(const FlowEvent('GO', data: {'age': '17'}));
      expect(engine.snapshot.state, 'c');
      expect(observer.errors, ['expression_failed']);
    });

    test('an object with type or params is still a named guard', () {
      expect(
          issuesOf({'type': 'isVip', 'params': <String, Object?>{}}), isEmpty);
      expect(
          () => FlowEngine(FlowDefinition.parse(guarded({'type': 'isVip'})),
              registry: const FlowRegistry()),
          throwsA(isA<FlowDefinitionException>()
              .having((e) => e.issues.single.code, 'code', 'unknown_guard')));
    });

    test('a null guard means no guard', () {
      final engine = FlowEngine(FlowDefinition.parse(guarded(null)),
          registry: const FlowRegistry())
        ..start()
        ..send(const FlowEvent('GO'));
      expect(engine.snapshot.state, 'b');
    });

    test('load-time problems have their own codes', () {
      String codeOf(Object? guard) => issuesOf(guard).single.code;
      expect(codeOf({'==': 1, '!=': 2}), 'invalid_value');
      expect(codeOf({'and': List.filled(300, true)}), 'expression_too_large');
      expect(codeOf({'missing': <Object?>[]}), 'invalid_arity');
      expect(codeOf({'var': 5}), 'invalid_pointer');
      expect(codeOf({'var': 'context..age'}), 'invalid_pointer');
      expect(
          codeOf({
            'missing': ['context.a']
          }),
          'type_mismatch');
      expect(codeOf(42), 'type_mismatch');
      expect(
          codeOf({
            'in': ['a', 1]
          }),
          'type_mismatch');
    });
  });

  group('JsonPointer', () {
    test('unescapes ~1 and ~0', () {
      final pointer = JsonPointer.tryParse('/a~1b/c~0d')!;
      expect(pointer.tokens, ['a/b', 'c~d']);
      expect(
          pointer.read({
            'a/b': {'c~d': 1},
          }),
          1);
    });

    test('rejects invalid escapes and relative pointers', () {
      expect(JsonPointer.tryParse('/a~2'), isNull);
      expect(JsonPointer.tryParse('a'), isNull);
    });

    test('reads list indexes and treats missing paths as null', () {
      final doc = {
        'list': [10, 20],
      };
      expect(JsonPointer.tryParse('/list/1')!.read(doc), 20);
      expect(JsonPointer.tryParse('/list/01')!.read(doc), isNull);
      expect(JsonPointer.tryParse('/list/5')!.read(doc), isNull);
      expect(JsonPointer.tryParse('/nope/deep')!.read(doc), isNull);
    });
  });
}

final class _Recorder extends FlowObserver {
  final errors = <String>[];

  @override
  void onError(FlowErrorInfo error) => errors.add(error.code);
}

final class _Transitions extends FlowObserver {
  _Transitions(this.seen);

  final List<String> seen;

  @override
  void onTransition(String? from, String to, FlowEvent event) =>
      seen.add('$from>$to');
}

final class _Events extends FlowObserver {
  _Events(this.seen);

  final List<String> seen;

  @override
  void onTransition(String? from, String to, FlowEvent event) =>
      seen.add(event.type);
}

final class _Explosive extends FlowObserver {
  @override
  void onTransition(String? from, String to, FlowEvent event) =>
      throw StateError('observer bug');
}

final class _FormRecorder extends FlowObserver {
  final invalid = <String>[];

  @override
  void onFormInvalid(String state, Map<String, FieldError> errors) =>
      invalid.add([
        state,
        for (final e in errors.entries) '${e.key}:${e.value.code}'
      ].join(' '));
}
