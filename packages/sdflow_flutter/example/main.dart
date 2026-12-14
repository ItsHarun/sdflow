// A three-step onboarding flow. In a real app the JSON comes from your server;
// the app only registers views (by `meta.view`) and named guards/services.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:sdflow_flutter/sdflow_flutter.dart';

final onboarding = FlowDefinition.parse({
  'sdflow': 1,
  'id': 'onboarding',
  'version': '1',
  'initial': 'name',
  'states': {
    'name': {
      'meta': {'view': 'text_input', 'label': 'Your name'},
      'on': {
        'SUBMIT': {
          'target': 'saving',
          'actions': [
            {
              'type': 'assign',
              'params': {'path': '/name', 'from': '/event/data/value'},
            },
          ],
        },
      },
    },
    'saving': {
      'meta': {'view': 'loading', 'history': false},
      'invoke': {'src': 'saveProfile', 'onDone': 'welcome'},
    },
    'welcome': {
      'meta': {'view': 'message', 'text': 'All set!', 'back': false},
      'on': {'CONTINUE': 'done'},
    },
    'done': {'type': 'final', 'output': '/context'},
  },
});

final views = <String, FlowViewBuilder>{
  'text_input': (context, step) => TextInputView(step: step),
  'loading': (context, step) =>
      const Scaffold(body: Center(child: CircularProgressIndicator())),
  'message': (context, step) => Scaffold(
        appBar: AppBar(automaticallyImplyLeading: step.canGoBack),
        body: Center(child: Text(step.meta['text'] as String)),
        floatingActionButton: FloatingActionButton(
          onPressed: () => step.send('CONTINUE'),
          child: const Icon(Icons.arrow_forward),
        ),
      ),
};

/// A view driven by its state's `meta`: the label comes from the server.
class TextInputView extends StatefulWidget {
  /// Creates the view for [step].
  const TextInputView({super.key, required this.step});

  /// The step this view renders.
  final FlowStep step;

  @override
  State<TextInputView> createState() => _TextInputViewState();
}

class _TextInputViewState extends State<TextInputView> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(),
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: TextField(
            controller: _controller,
            decoration:
                InputDecoration(labelText: widget.step.meta['label'] as String),
          ),
        ),
        floatingActionButton: FloatingActionButton(
          onPressed: () =>
              widget.step.send('SUBMIT', {'value': _controller.text}),
          child: const Icon(Icons.check),
        ),
      );
}

void main() => runApp(const OnboardingApp());

/// Hosts the flow and shows its output when it finishes.
class OnboardingApp extends StatefulWidget {
  /// Creates the example app.
  const OnboardingApp({super.key, this.saveProfile});

  /// Replaces the fake network call, for tests.
  final FlowService? saveProfile;

  @override
  State<OnboardingApp> createState() => _OnboardingAppState();
}

class _OnboardingAppState extends State<OnboardingApp> {
  late final FlowEngine _engine = FlowEngine(
    onboarding,
    registry: FlowRegistry(services: {
      'saveProfile': widget.saveProfile ??
          (args) => Future<Object?>.delayed(const Duration(seconds: 1)),
    }),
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
            ? Scaffold(body: Center(child: Text('Finished: $_output')))
            : FlowNavigator(
                engine: _engine,
                views: views,
                // Native transitions and the iOS back swipe. With material_ui,
                // import MaterialPage from there instead.
                pageBuilder: (c) => MaterialPage<void>(
                    key: c.key, name: c.name, canPop: c.canPop, child: c.child),
                onDone: (output) => setState(() => _output = output),
              ),
      );
}
