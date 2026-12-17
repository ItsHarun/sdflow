import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:sdflow_flutter/sdflow_flutter.dart';

import 'theme.dart';

/// What happened, newest last.
enum LogKind { transition, ignored, service, action, error, done }

typedef LogLine = ({LogKind kind, String text});

/// Records engine notifications for the inspector.
class FlowLog extends FlowObserver with ChangeNotifier {
  final lines = <LogLine>[];

  void add(LogKind kind, String text) {
    lines.add((kind: kind, text: text));
    notifyListeners();
  }

  void clear() {
    lines.clear();
    notifyListeners();
  }

  @override
  void onTransition(String? from, String to, FlowEvent event) => add(
      LogKind.transition,
      from == null ? 'start → $to' : '${event.type}  $from → $to');

  @override
  void onUnhandled(String state, FlowEvent event) => add(LogKind.ignored,
      '${event.type} ignored in "$state": no transition matched');

  @override
  void onFormInvalid(String state, Map<String, FieldError> errors) => add(
      LogKind.ignored,
      'form in "$state" rejected: '
      '${[
        for (final e in errors.entries)
          '${e.key.isEmpty ? 'rule' : e.key} ${e.value.code}'
      ].join(', ')}');

  @override
  void onInvokeStart(String invokeId, JsonMap input) =>
      add(LogKind.service, '$invokeId started ${_json(input)}');

  @override
  void onInvokeEnd(String invokeId, {Object? output, FlowErrorInfo? error}) =>
      add(
          error == null ? LogKind.service : LogKind.error,
          error == null
              ? '$invokeId done ${_json(output)}'
              : '$invokeId failed: ${error.code}');

  @override
  void onError(FlowErrorInfo error) =>
      add(LogKind.error, '${error.code}: ${error.message}');

  @override
  void onDone(Object? output) => add(LogKind.done, 'done ${_json(output)}');
}

String _json(Object? value) => jsonEncode(value);

String _pretty(Object? value) =>
    const JsonEncoder.withIndent('  ').convert(value);

/// State, context, history, output and the event log of [engine].
class Inspector extends StatelessWidget {
  const Inspector({super.key, required this.engine, required this.log});

  final FlowEngine? engine;
  final FlowLog log;

  @override
  Widget build(BuildContext context) {
    final engine = this.engine;
    if (engine == null) {
      return const _Empty('Fix the definition to run it.');
    }
    return StreamBuilder<FlowSnapshot>(
      stream: engine.changes,
      builder: (context, _) => ListenableBuilder(
        listenable: log,
        builder: (context, _) => _body(context, engine.snapshot),
      ),
    );
  }

  Widget _body(BuildContext context, FlowSnapshot s) {
    final scheme = Theme.of(context).colorScheme;
    final ds = Ds.of(context);
    final (statusColor, statusIcon) = switch (s.status) {
      FlowStatus.done => (ds.success, Icons.check_circle),
      FlowStatus.error => (scheme.error, Icons.error),
      _ => (scheme.onSurfaceVariant, Icons.play_circle),
    };
    return ListView(
      padding: const EdgeInsets.all(Ds.s4),
      children: [
        const _Heading('State'),
        Row(children: [
          Icon(statusIcon, size: 18, color: statusColor),
          const SizedBox(width: Ds.s2),
          Expanded(
            child: Text(
                '${s.state == null ? '-' : engine!.definition.pathOf(s.state!).join(' › ')}'
                ' · ${s.status.name}',
                style: mono(context)),
          ),
        ]),
        if (s.error case final error?) ...[
          const SizedBox(height: Ds.s2),
          Text('${error.code}: ${error.message}',
              style: mono(context, color: scheme.error)),
        ],
        const _Heading('Context'),
        SelectableText(_pretty(s.context), style: mono(context)),
        const _Heading('History'),
        Text(s.history.isEmpty ? 'empty' : s.history.join(' → '),
            style: mono(context,
                color: s.history.isEmpty ? scheme.onSurfaceVariant : null)),
        if (s.status == FlowStatus.done) ...[
          const _Heading('Output'),
          SelectableText(_pretty(s.output), style: mono(context)),
        ],
        const _Heading('Events'),
        for (final line in log.lines.reversed.take(100)) _LogRow(line: line),
      ],
    );
  }
}

class _LogRow extends StatelessWidget {
  const _LogRow({required this.line});

  final LogLine line;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ds = Ds.of(context);
    final color = switch (line.kind) {
      LogKind.error => scheme.error,
      LogKind.ignored => ds.warning,
      LogKind.done => ds.success,
      _ => scheme.onSurfaceVariant,
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: Ds.s2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 76,
            child: Text(line.kind.name,
                style: Theme.of(context)
                    .textTheme
                    .labelSmall!
                    .copyWith(color: color, height: 18 / 11)),
          ),
          Expanded(child: SelectableText(line.text, style: mono(context))),
        ],
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: Ds.s6, bottom: Ds.s2),
        child: Text(text,
            style: Theme.of(context)
                .textTheme
                .titleSmall!
                .copyWith(fontWeight: FontWeight.w600)),
      );
}

class _Empty extends StatelessWidget {
  const _Empty(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(Ds.s6),
          child: Text(text,
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ),
      );
}
