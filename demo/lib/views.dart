// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:sdflow_flutter/sdflow_flutter.dart';

import 'theme.dart';

/// The views a playground flow can name in `meta.view`. Each one reads its
/// content from `meta`, so a definition controls the whole screen.
final demoViews = <String, FlowViewBuilder>{
  'form': (context, step) => FormView(step: step),
  'choice': (context, step) => ChoiceView(step: step),
  'message': (context, step) => MessageView(step: step),
  'loading': (context, step) => LoadingView(step: step),
};

/// Shown for a `meta.view` the kit does not have.
Widget unknownView(BuildContext context, FlowStep step) => _Screen(
      step: step,
      title: 'No view named "${step.meta['view'] ?? ''}"',
      body: 'Set meta.view to one of: ${demoViews.keys.join(', ')}.',
      children: const [],
    );

String? _text(JsonMap map, String key) =>
    map[key] is String ? map[key] as String : null;

List<JsonMap> _list(JsonMap map, String key) => map[key] is List
    ? (map[key] as List).whereType<JsonMap>().toList()
    : const [];

/// `{label, event, data}` from meta, with defaults.
({String label, String event, JsonMap data}) _action(JsonMap? raw,
        {String label = 'Continue', String event = 'NEXT'}) =>
    (
      label: raw == null ? label : _text(raw, 'label') ?? label,
      event: raw == null ? event : _text(raw, 'event') ?? event,
      data: raw?['data'] is JsonMap ? raw!['data'] as JsonMap : const {},
    );

/// The shared layout: back button when the flow allows it, a title, an
/// optional body, content, and an optional bottom action.
class _Screen extends StatelessWidget {
  const _Screen({
    required this.step,
    required this.title,
    required this.body,
    required this.children,
    this.bottom,
  });

  final FlowStep step;
  final String? title, body;
  final List<Widget> children;
  final Widget? bottom;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(automaticallyImplyLeading: step.canGoBack),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(Ds.s6, Ds.s2, Ds.s6, Ds.s6),
        children: [
          if (title != null)
            Text(title!,
                style:
                    text.headlineMedium!.copyWith(fontWeight: FontWeight.w700)),
          if (body != null) ...[
            const SizedBox(height: Ds.s2),
            Text(body!,
                style:
                    text.bodyLarge!.copyWith(color: scheme.onSurfaceVariant)),
          ],
          const SizedBox(height: Ds.s6),
          ...children,
        ],
      ),
      bottomNavigationBar: bottom == null
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(Ds.s6),
                child: bottom,
              ),
            ),
    );
  }
}

/// `meta`: `title`, `body`, `fields: [{name, label, type, hint}]`,
/// `submit: {label, event}`. Sends the field values as event data; a
/// `number` field sends a number, or null when empty.
class FormView extends StatefulWidget {
  const FormView({super.key, required this.step});

  final FlowStep step;

  @override
  State<FormView> createState() => _FormViewState();
}

class _FormViewState extends State<FormView> {
  late final _fields = _list(widget.step.meta, 'fields');
  late final _controllers = [for (final _ in _fields) TextEditingController()];

  @override
  void dispose() {
    for (final c in _controllers) {
      c.dispose();
    }
    super.dispose();
  }

  void _submit() {
    final submit = _action(
        widget.step.meta['submit'] is JsonMap
            ? widget.step.meta['submit'] as JsonMap
            : null,
        event: 'SUBMIT');
    widget.step.send(submit.event, {
      ...submit.data,
      for (var i = 0; i < _fields.length; i++)
        _text(_fields[i], 'name') ?? 'field$i': _fields[i]['type'] == 'number'
            ? num.tryParse(_controllers[i].text.trim())
            : _controllers[i].text,
    });
  }

  @override
  Widget build(BuildContext context) {
    final meta = widget.step.meta;
    final submit =
        _action(meta['submit'] is JsonMap ? meta['submit'] as JsonMap : null);
    return _Screen(
      step: widget.step,
      title: _text(meta, 'title'),
      body: _text(meta, 'body'),
      bottom: FilledButton(onPressed: _submit, child: Text(submit.label)),
      children: [
        for (var i = 0; i < _fields.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: Ds.s4),
            child: TextField(
              controller: _controllers[i],
              keyboardType: switch (_fields[i]['type']) {
                'number' => TextInputType.number,
                'email' => TextInputType.emailAddress,
                'phone' => TextInputType.phone,
                _ => TextInputType.text,
              },
              textInputAction: i == _fields.length - 1
                  ? TextInputAction.done
                  : TextInputAction.next,
              onSubmitted: i == _fields.length - 1 ? (_) => _submit() : null,
              decoration: InputDecoration(
                labelText:
                    _text(_fields[i], 'label') ?? _text(_fields[i], 'name'),
                hintText: _text(_fields[i], 'hint'),
              ),
            ),
          ),
      ],
    );
  }
}

/// `meta`: `title`, `body`, `options: [{label, event, data}]`.
class ChoiceView extends StatelessWidget {
  const ChoiceView({super.key, required this.step});

  final FlowStep step;

  @override
  Widget build(BuildContext context) => _Screen(
        step: step,
        title: _text(step.meta, 'title'),
        body: _text(step.meta, 'body'),
        children: [
          for (final raw in _list(step.meta, 'options'))
            Padding(
              padding: const EdgeInsets.only(bottom: Ds.s3),
              child: OutlinedButton(
                onPressed: () {
                  final option = _action(raw, label: '');
                  step.send(option.event, option.data);
                },
                child: Text(_action(raw, label: '').label),
              ),
            ),
        ],
      );
}

/// `meta`: `title`, `body`, `action: {label, event}` (no button without it).
class MessageView extends StatelessWidget {
  const MessageView({super.key, required this.step});

  final FlowStep step;

  @override
  Widget build(BuildContext context) {
    final raw = step.meta['action'];
    final action = raw is JsonMap ? _action(raw) : null;
    return _Screen(
      step: step,
      title: _text(step.meta, 'title'),
      body: _text(step.meta, 'body'),
      bottom: action == null
          ? null
          : FilledButton(
              onPressed: () => step.send(action.event, action.data),
              child: Text(action.label),
            ),
      children: const [],
    );
  }
}

/// `meta`: `title`. Usually on a state with `invoke` and `history: false`.
class LoadingView extends StatelessWidget {
  const LoadingView({super.key, required this.step});

  final FlowStep step;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(automaticallyImplyLeading: false),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator.adaptive(),
              const SizedBox(height: Ds.s4),
              Text(_text(step.meta, 'title') ?? 'Loading',
                  style: Theme.of(context).textTheme.bodyLarge),
            ],
          ),
        ),
      );
}
