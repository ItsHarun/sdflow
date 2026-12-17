import 'dart:async';

import 'package:a2ui_flutter/basic_catalog.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_ui/material_ui.dart' as mui;
import 'package:sdflow_a2ui/sdflow_a2ui.dart';
import 'package:sdflow_flutter/sdflow_flutter.dart';

import 'theme.dart';

/// The views a playground flow can name in `meta.view`. Each one reads its
/// content from `meta`, so a definition controls the whole screen.
final demoViews = <String, FlowViewBuilder>{
  'form': (context, step) => FormView(step: step),
  'choice': (context, step) => ChoiceView(step: step),
  'message': (context, step) => MessageView(step: step),
  'loading': (context, step) => LoadingView(step: step),
  'a2ui': (context, step) => _Screen(
    step: step,
    title: null,
    body: null,
    children: [_A2uiContent(step: step)],
  ),
};

final _a2ui = a2uiView(catalogs: [basicCatalog()]);

/// A step drawn from `meta.a2ui` (SPEC §12). The basic catalog's widgets come
/// from material_ui, so they get its localizations and a theme matching the
/// playground's.
class _A2uiContent extends StatelessWidget {
  const _A2uiContent({required this.step});

  final FlowStep step;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Localizations.override(
      context: context,
      delegates: const [mui.DefaultMaterialLocalizations.delegate],
      child: mui.Theme(
        data: buildA2uiTheme(Theme.of(context)),
        child: mui.Material(color: scheme.surface, child: _a2ui(context, step)),
      ),
    );
  }
}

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
({String label, String event, JsonMap data}) _action(
  JsonMap? raw, {
  String label = 'Continue',
  String event = 'NEXT',
}) => (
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

  /// The label for [timer] from its state's `meta.countdown` (delay →
  /// label), or null to show no countdown.
  String? _countdownLabel(FlowTimer timer) {
    final labels = step.engine.definition.metaOf(timer.state)['countdown'];
    return labels is JsonMap ? _text(labels, '${timer.delay}') : null;
  }

  /// "Delivery · Step 2 of 3" when the step is inside a section (SPEC §3.11):
  /// the section's `meta.title`, and the position among its children that
  /// have a view and are recorded for BACK.
  String? _section() {
    final path = step.path;
    if (path.length < 2) return null;
    final definition = step.engine.definition;
    final parent = path[path.length - 2];
    final title = _text(definition.metaOf(parent), 'title') ?? parent;
    final steps = [
      for (final key in definition.stateKeys)
        if (definition.parentOf(key) == parent &&
            definition.metaOf(key)['view'] != null &&
            definition.metaOf(key)['history'] != false)
          key,
    ];
    final index = steps.indexOf(step.state);
    return index < 0 ? title : '$title · Step ${index + 1} of ${steps.length}';
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(automaticallyImplyLeading: step.canGoBack),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(Ds.s6, Ds.s2, Ds.s6, Ds.s6),
        children: [
          if (_section() case final section?) ...[
            Text(
              section,
              style: text.labelLarge!.copyWith(color: scheme.primary),
            ),
            const SizedBox(height: Ds.s1),
          ],
          if (title != null)
            Text(
              title!,
              style: text.headlineMedium!.copyWith(fontWeight: FontWeight.w700),
            ),
          if (body != null) ...[
            const SizedBox(height: Ds.s2),
            Text(
              body!,
              style: text.bodyLarge!.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
          for (final timer in step.timers)
            if (_countdownLabel(timer) case final label?) ...[
              const SizedBox(height: Ds.s2),
              Countdown(label: label, due: timer.due),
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

/// Renders the state's `form` (SPEC §3.10): one input per field, labelled by
/// its `title`, prefilled from context, with the engine's errors under it.
/// `meta`: `title`, `body`, `submit: {label}`. Sends what was typed as is:
/// numeric fields send a number when the text parses, else the text, so the
/// engine reports a `type` error instead of the view guessing.
class FormView extends StatefulWidget {
  const FormView({super.key, required this.step});

  final FlowStep step;

  @override
  State<FormView> createState() => _FormViewState();
}

class _FormViewState extends State<FormView> {
  late final _fields = widget.step.form?.fields ?? const <FlowField>[];
  late final _initial = widget.step.initialValues;
  late final _controllers = {
    for (final f in _fields)
      if (f.type != 'boolean')
        f.name: TextEditingController(text: _initial[f.name]?.toString()),
  };
  late final _checks = {
    for (final f in _fields)
      if (f.type == 'boolean') f.name: _initial[f.name] == true,
  };

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Object? _value(FlowField field) {
    if (field.type == 'boolean') return _checks[field.name];
    final text = _controllers[field.name]!.text;
    if (field.type == 'string') return text;
    final trimmed = text.trim();
    return trimmed.isEmpty ? null : num.tryParse(trimmed) ?? text;
  }

  void _submit() => widget.step.send(widget.step.form?.event ?? 'SUBMIT', {
    for (final f in _fields) f.name: _value(f),
  });

  String? _error(String field) {
    final error = widget.step.formErrors[field];
    return error == null ? null : error.message ?? 'Invalid (${error.code})';
  }

  Widget? _subtitle(BuildContext context, FlowField field) {
    final error = _error(field.name);
    final text = error ?? field.description;
    if (text == null) return null;
    return Text(
      text,
      style: error == null
          ? null
          : TextStyle(color: Theme.of(context).colorScheme.error),
    );
  }

  @override
  Widget build(BuildContext context) {
    final meta = widget.step.meta;
    final submit = _action(
      meta['submit'] is JsonMap ? meta['submit'] as JsonMap : null,
    );
    final formError = _error('');
    final last = _fields.lastOrNull;
    return _Screen(
      step: widget.step,
      title: _text(meta, 'title'),
      body: _text(meta, 'body'),
      bottom: FilledButton(onPressed: _submit, child: Text(submit.label)),
      children: [
        for (final field in _fields)
          Padding(
            padding: const EdgeInsets.only(bottom: Ds.s4),
            child: field.type == 'boolean'
                ? CheckboxListTile(
                    value: _checks[field.name],
                    onChanged: (v) =>
                        setState(() => _checks[field.name] = v ?? false),
                    title: Text(field.title ?? field.name),
                    subtitle: _subtitle(context, field),
                    controlAffinity: ListTileControlAffinity.leading,
                    contentPadding: EdgeInsets.zero,
                  )
                : TextField(
                    controller: _controllers[field.name],
                    keyboardType: field.type == 'string'
                        ? TextInputType.text
                        : const TextInputType.numberWithOptions(
                            signed: true,
                            decimal: true,
                          ),
                    textInputAction: field == last
                        ? TextInputAction.done
                        : TextInputAction.next,
                    onSubmitted: field == last ? (_) => _submit() : null,
                    decoration: InputDecoration(
                      labelText: field.title ?? field.name,
                      helperText: field.description,
                      errorText: _error(field.name),
                    ),
                  ),
          ),
        if (formError != null)
          Text(
            formError,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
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
          Text(
            _text(step.meta, 'title') ?? 'Loading',
            style: Theme.of(context).textTheme.bodyLarge,
          ),
        ],
      ),
    ),
  );
}

/// "The code expires in 0:42", counting down to [due] (SPEC §3.12).
class Countdown extends StatefulWidget {
  const Countdown({super.key, required this.label, required this.due});

  final String label;
  final DateTime due;

  @override
  State<Countdown> createState() => _CountdownState();
}

class _CountdownState extends State<Countdown> {
  late final Timer _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(
      const Duration(seconds: 1),
      (_) => setState(() {}),
    );
  }

  @override
  void dispose() {
    _ticker.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final left = widget.due.difference(DateTime.now().toUtc());
    final seconds = left.isNegative ? 0 : (left.inMilliseconds / 1000).ceil();
    final time =
        '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: '${widget.label} $time',
      child: ExcludeSemantics(
        child: Row(
          children: [
            Icon(
              Icons.timer_outlined,
              size: 18,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(width: Ds.s2),
            Expanded(
              child: Text(
                '${widget.label} $time',
                style: Theme.of(context).textTheme.bodyMedium!
                    .copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
