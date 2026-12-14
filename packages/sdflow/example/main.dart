// Runs a phone-signup flow end to end with stubbed services.
// `dart run example/main.dart`
import 'package:sdflow/sdflow.dart';

/// In a real app this JSON comes from your server.
const signup = <String, Object?>{
  'sdflow': 1,
  'id': 'signup',
  'version': '1',
  'initial': 'phone',
  'context': {'phone': null, 'user': null},
  'states': {
    'phone': {
      'meta': {'view': 'phone_entry'},
      'on': {
        'SUBMIT': {
          'target': 'sendingOtp',
          'guard': 'isValidPhone',
          'actions': [
            {
              'type': 'assign',
              'params': {'path': '/phone', 'from': '/event/data/phone'},
            },
          ],
        },
      },
    },
    'sendingOtp': {
      'meta': {'view': 'loading', 'history': false},
      'invoke': {
        'src': 'requestOtp',
        'input': {'phone': '/context/phone'},
        'onDone': 'otp',
        'onError': {'target': 'phone', 'actions': 'showError'},
      },
    },
    'otp': {
      'meta': {'view': 'otp_entry'},
      'on': {'VERIFY': 'verifying', 'RESEND': 'sendingOtp'},
    },
    'verifying': {
      'meta': {'view': 'loading', 'history': false, 'back': false},
      'invoke': {
        'src': 'verifyOtp',
        'input': {'phone': '/context/phone', 'code': '/event/data/code'},
        'onDone': {
          'target': 'route',
          'actions': [
            {
              'type': 'assign',
              'params': {'path': '/user', 'from': '/event/output'},
            },
          ],
        },
        'onError': {'target': 'otp', 'actions': 'showError'},
      },
    },
    'route': {
      'always': [
        {'target': 'profile', 'guard': 'isNewUser'},
        {'target': 'done'},
      ],
    },
    'profile': {
      'meta': {'view': 'profile_form', 'back': false},
      'on': {'SAVE': 'done'},
    },
    'done': {'type': 'final', 'output': '/context/user'},
  },
};

Future<void> main() async {
  final engine = FlowEngine(
    FlowDefinition.parse(signup),
    registry: FlowRegistry(
      guards: {
        'isValidPhone': (args) =>
            (args.event.data['phone'] as String? ?? '').length >= 10,
        'isNewUser': (args) => (args.context['user'] as Map?)?['isNew'] == true,
      },
      actions: {
        'showError': (args) => print('  ! ${args.event.error?.message}'),
      },
      services: {
        'requestOtp': (args) async => null,
        'verifyOtp': (args) async {
          if (args.input['code'] != '1234') {
            throw const FlowServiceException('bad_code', 'Wrong code');
          }
          return {'phone': args.input['phone'], 'isNew': true};
        },
      },
    ),
    observer: const _Log(),
  )..start();

  Future<void> send(String type, [JsonMap data = const {}]) async {
    print('> $type $data');
    engine.send(FlowEvent(type, data: data));
    await engine.settled;
  }

  await send('SUBMIT', {'phone': '5550100200'});
  await send('VERIFY', {'code': '0000'});
  await send('VERIFY', {'code': '1234'});
  await send('SAVE');
  print('output: ${engine.snapshot.output}');
}

final class _Log extends FlowObserver {
  const _Log();

  @override
  void onTransition(String? from, String to, FlowEvent event) =>
      print('  ${from ?? '(start)'} -> $to');
}
