// A sign-in flow whose screens are A2UI JSON inside the flow definition. In a
// real app the whole document comes from your server: it can change the steps,
// the rules and the screens without an app release.
import 'package:a2ui_flutter/basic_catalog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sdflow_a2ui/sdflow_a2ui.dart';
import 'package:sdflow_flutter/sdflow_flutter.dart';

Map<String, Object?> _text(String id, Object text, [String variant = 'body']) =>
    {'id': id, 'component': 'Text', 'text': text, 'variant': variant};

Map<String, Object?> _button(
  String id,
  String label,
  Map<String, Object?> event, {
  String variant = 'primary',
}) => {
  'id': id,
  'component': 'Button',
  'variant': variant,
  'child': '${id}_label',
  'action': {'event': event},
};

/// The flow and its screens: one document.
final signIn = FlowDefinition.parse({
  'sdflow': 1,
  'id': 'sign-in',
  'version': '1',
  'initial': 'phone',
  'states': {
    'phone': {
      'meta': {
        'view': 'a2ui',
        'a2ui': {
          'dataModel': {
            'form': {'phone': ''},
          },
          'components': [
            {
              'id': 'root',
              'component': 'Column',
              'children': ['title', 'field', 'error', 'send'],
            },
            _text('title', '## Sign in'),
            {
              'id': 'field',
              'component': 'TextField',
              'label': 'Phone number',
              'variant': 'number',
              'value': {'@path': '/form/phone'},
            },
            _text('error', {
              '@path': '/sdflow/errors/phone/message',
            }, 'caption'),
            _button('send', 'Send code', {
              'name': 'SUBMIT',
              'context': {
                'phone': {'@path': '/form/phone'},
              },
            }),
            _text('send_label', 'Send code'),
          ],
        },
      },
      'form': {
        'fields': {
          'phone': {
            'type': 'string',
            'required': true,
            'pattern': r'^[0-9]{7,15}$',
            'maxLength': 15,
            'bind': '/phone',
            'messages': {
              'required': 'Enter your phone number',
              'pattern': 'Use 7 to 15 digits',
            },
          },
        },
      },
      'on': {'SUBMIT': 'sending'},
    },
    'sending': {
      'meta': {
        'view': 'a2ui',
        'history': false,
        'a2ui': {
          'components': [_text('root', '### Sending a code…')],
        },
      },
      'invoke': {
        'src': 'sendCode',
        'input': {'phone': '/context/phone'},
        'onDone': 'code',
      },
    },
    'code': {
      'meta': {
        'view': 'a2ui',
        'a2ui': {
          'dataModel': {
            'form': {'code': ''},
          },
          'components': [
            {
              'id': 'root',
              'component': 'Column',
              'children': [
                'title',
                'sent',
                'field',
                'error',
                'verify',
                'change',
              ],
            },
            _text('title', '## Enter the code'),
            _text('sent', {
              '@call': 'formatString',
              'args': {
                'value': r'Sent to ${/sdflow/context/phone}. It is 123456.',
              },
            }),
            {
              'id': 'field',
              'component': 'TextField',
              'label': '6-digit code',
              'variant': 'number',
              'value': {'@path': '/form/code'},
            },
            _text('error', {'@path': '/sdflow/errors/code/message'}, 'caption'),
            _button('verify', 'Verify', {
              'name': 'SUBMIT',
              'context': {
                'code': {'@path': '/form/code'},
              },
            }),
            _text('verify_label', 'Verify'),
            _button('change', 'Change number', {
              'name': 'BACK',
            }, variant: 'borderless'),
            _text('change_label', 'Change number'),
          ],
        },
      },
      'form': {
        'fields': {
          'code': {
            'type': 'string',
            'required': true,
            'pattern': '^123456\$',
            'maxLength': 6,
            'messages': {'pattern': 'That code is not right'},
          },
        },
      },
      'on': {'SUBMIT': 'done'},
    },
    'done': {'type': 'final', 'output': '/context'},
  },
});

void main() => runApp(const SignInApp());

/// Hosts the flow and shows its output when it finishes.
class SignInApp extends StatefulWidget {
  /// Creates the example app.
  const SignInApp({super.key, this.sendCode});

  /// Replaces the fake network call, for tests.
  final FlowService? sendCode;

  @override
  State<SignInApp> createState() => _SignInAppState();
}

class _SignInAppState extends State<SignInApp> {
  late final FlowEngine _engine = FlowEngine(
    signIn,
    registry: FlowRegistry(
      services: {
        'sendCode':
            widget.sendCode ??
            (args) => Future<Object?>.delayed(const Duration(seconds: 1)),
      },
    ),
  )..start();
  Object? _output;

  @override
  void dispose() {
    _engine.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    home: _output != null
        ? Scaffold(body: Center(child: Text('Signed in: $_output')))
        : FlowNavigator(
            engine: _engine,
            views: {
              'a2ui': a2uiView(catalogs: [basicCatalog()]),
            },
            // The basic catalog uses material_ui widgets, which need a
            // Material above them; a Scaffold gives one, and its AppBar back
            // button goes back through the flow.
            pageBuilder: (c) => MaterialPage<void>(
              key: c.key,
              name: c.name,
              canPop: c.canPop,
              child: Scaffold(
                appBar: AppBar(),
                body: Padding(
                  padding: const EdgeInsets.all(24),
                  child: c.child,
                ),
              ),
            ),
            onDone: (output) => setState(() => _output = output),
          ),
  );
}
