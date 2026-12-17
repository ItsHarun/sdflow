import 'dart:async';
import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:sdflow_flutter/sdflow_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import 'editor.dart';
import 'inspector.dart';
import 'presets.dart';
import 'theme.dart';
import 'views.dart';

/// Edit a flow definition on one side, run it live on the other.
class Playground extends StatefulWidget {
  const Playground({
    super.key,
    this.debounce = const Duration(milliseconds: 400),
  });

  /// How long typing must pause before the definition reloads.
  final Duration debounce;

  @override
  State<Playground> createState() => _PlaygroundState();
}

class _PlaygroundState extends State<Playground> {
  final _editor = TextEditingController();
  final _log = FlowLog();
  Preset _preset = presets.first;
  Timer? _debounce;
  FlowEngine? _engine;
  int? _stateCount;
  List<Problem> _problems = const [];
  bool _stale = false;
  int _pane = 0;

  late final _registry = FlowRegistry(
    services: {
      // Waits input.ms (default 800) and returns its input.
      'wait': (args) async {
        await Future<void>.delayed(
          Duration(milliseconds: (args.input['ms'] as num?)?.toInt() ?? 800),
        );
        return args.input;
      },
      // Waits, then fails with input.code.
      'fail': (args) async {
        await Future<void>.delayed(const Duration(milliseconds: 800));
        throw FlowServiceException(
          args.input['code'] as String? ?? 'failed',
          'the service failed',
        );
      },
    },
    actions: {
      'track': (args) =>
          _log.add(LogKind.action, 'track ${jsonEncode(args.params)}'),
    },
  );

  @override
  void initState() {
    super.initState();
    _editor.text = _preset.json;
    _editor.addListener(_onEdit);
    _reload();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _engine?.dispose();
    _editor.dispose();
    _log.dispose();
    super.dispose();
  }

  String _lastSource = '';

  void _onEdit() {
    if (_editor.text == _lastSource) return; // selection moved, text did not
    _debounce?.cancel();
    _debounce = Timer(widget.debounce, () => setState(_reload));
  }

  /// Parses the editor text. If it is valid, replaces the running flow;
  /// otherwise keeps the last valid one and lists the problems.
  void _reload() {
    _lastSource = _editor.text;
    final Object? json;
    try {
      json = jsonDecode(_editor.text);
    } on FormatException catch (e) {
      return _fail([
        (
          code: 'json_syntax',
          where: _position(e),
          message: e.message,
          warning: false,
        ),
      ]);
    }
    if (json is! JsonMap) {
      return _fail([
        (
          code: 'invalid_value',
          where: '',
          message: 'A definition is a JSON object.',
          warning: false,
        ),
      ]);
    }
    try {
      final definition = FlowDefinition.parse(json);
      final engine = FlowEngine(
        definition,
        registry: _registry,
        observer: _log,
      );
      _engine?.dispose();
      _log.clear();
      _engine = engine..start();
      _stateCount = definition.stateKeys.length;
      _stale = false;
      _problems = [for (final w in definition.warnings) _problem(w, true)];
    } on FlowDefinitionException catch (e) {
      _fail([for (final i in e.issues) _problem(i, false)]);
    }
  }

  void _fail(List<Problem> problems) {
    _problems = problems;
    _stale = _engine != null;
  }

  static Problem _problem(FlowIssue i, bool warning) => (
    code: i.code,
    where: i.path.isEmpty ? '/' : i.path,
    message: i.message,
    warning: warning,
  );

  String _position(FormatException e) {
    final offset = e.offset;
    if (offset == null || offset > _editor.text.length) return '';
    final before = _editor.text.substring(0, offset);
    final line = '\n'.allMatches(before).length + 1;
    final column = offset - before.lastIndexOf('\n');
    return 'line $line, column $column';
  }

  void _restart() => setState(_reload);

  void _choose(Preset preset) => setState(() {
    _preset = preset;
    _lastSource = preset.json; // no debounced second reload
    _editor.text = preset.json;
    _reload();
  });

  void _format() {
    try {
      _editor.text = const JsonEncoder.withIndent('  ')
          .convert(jsonDecode(_editor.text));
    } on FormatException {
      // Nothing to format until the JSON parses; the problems panel says why.
    }
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 1100;
    final editor = EditorPane(
      controller: _editor,
      problems: _problems,
      stateCount: _stale ? null : _stateCount,
      stale: _stale,
    );
    final preview = _Preview(engine: _engine, log: _log, onRestart: _restart);
    final inspector = Inspector(engine: _engine, log: _log);

    return Scaffold(
      appBar: _header(context, wide),
      body: wide
          ? Row(
              children: [
                Expanded(child: editor),
                const VerticalDivider(width: 1),
                SizedBox(width: 440, child: preview),
                const VerticalDivider(width: 1),
                SizedBox(width: 360, child: inspector),
              ],
            )
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: Ds.s4,
                    vertical: Ds.s2,
                  ),
                  child: SegmentedButton<int>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: 0, label: Text('Preview')),
                      ButtonSegment(value: 1, label: Text('Editor')),
                      ButtonSegment(value: 2, label: Text('Inspector')),
                    ],
                    selected: {_pane},
                    onSelectionChanged: (s) => setState(() => _pane = s.single),
                  ),
                ),
                const Divider(),
                Expanded(
                  child: IndexedStack(
                    index: _pane,
                    children: [preview, editor, inspector],
                  ),
                ),
              ],
            ),
    );
  }

  PreferredSizeWidget _header(BuildContext context, bool wide) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final compact = MediaQuery.sizeOf(context).width < 720;
    return AppBar(
      titleSpacing: Ds.s4,
      title: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: 'sdflow',
              style: text.titleMedium!.copyWith(fontWeight: FontWeight.w700),
            ),
            if (!compact)
              TextSpan(
                text: '  playground',
                style: text.titleMedium!.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ),
      actions: [
        DropdownButtonHideUnderline(
          child: DropdownButton<Preset>(
            value: _preset,
            borderRadius: BorderRadius.circular(Ds.radiusSm),
            items: [
              for (final p in presets)
                DropdownMenuItem(value: p, child: Text(p.name)),
            ],
            onChanged: (p) => _choose(p!),
          ),
        ),
        if (!compact)
          TextButton(onPressed: _format, child: const Text('Format')),
        IconButton(
          tooltip: 'Restart the flow',
          onPressed: _restart,
          icon: const Icon(Icons.restart_alt),
        ),
        if (compact)
          PopupMenuButton<Uri>(
            tooltip: 'Links',
            onSelected: launchUrl,
            itemBuilder: (_) => [
              PopupMenuItem(value: _repo, child: const Text('GitHub')),
              PopupMenuItem(value: _pub, child: const Text('pub.dev')),
            ],
          )
        else ...[
          TextButton(
            onPressed: () => launchUrl(_repo),
            child: const Text('GitHub'),
          ),
          TextButton(
            onPressed: () => launchUrl(_pub),
            child: const Text('pub.dev'),
          ),
        ],
        const SizedBox(width: Ds.s2),
      ],
      bottom: const PreferredSize(
        preferredSize: Size.fromHeight(1),
        child: Divider(),
      ),
    );
  }
}

final _repo = Uri.parse('https://github.com/ItsHarun/sdflow');
final _pub = Uri.parse('https://pub.dev/packages/sdflow_flutter');

/// The running flow in a phone-sized frame, with a status line under it.
class _Preview extends StatelessWidget {
  const _Preview({
    required this.engine,
    required this.log,
    required this.onRestart,
  });

  final FlowEngine? engine;
  final FlowLog log;
  final VoidCallback onRestart;

  @override
  Widget build(BuildContext context) {
    final engine = this.engine;
    final scheme = Theme.of(context).colorScheme;
    final ds = Ds.of(context);
    final flow = engine == null
        ? const SizedBox.shrink()
        : FlowNavigator(
            key: ObjectKey(engine),
            engine: engine,
            views: demoViews,
            fallback: unknownView,
          );
    // On a phone-sized window the flow fills the pane; elsewhere it sits in
    // a phone-sized frame, scaled to fit.
    final framed = MediaQuery.sizeOf(context).width >= 720;
    return ColoredBox(
      color: ds.canvas,
      child: Padding(
        padding: EdgeInsets.all(framed ? Ds.s6 : 0),
        child: Column(
          children: [
            Expanded(
              child: framed
                  ? FittedBox(
                      child: Container(
                        width: 390,
                        height: 800,
                        clipBehavior: Clip.antiAlias,
                        decoration: BoxDecoration(
                          color: scheme.surface,
                          borderRadius: BorderRadius.circular(Ds.radiusXl),
                          border: Border.all(color: scheme.outlineVariant),
                        ),
                        child: flow,
                      ),
                    )
                  : ClipRect(child: flow),
            ),
            const SizedBox(height: Ds.s2),
            Container(
              height: Ds.hitMin,
              padding: EdgeInsets.symmetric(horizontal: framed ? 0 : Ds.s4),
              child: engine == null
                  ? null
                  : StreamBuilder<FlowSnapshot>(
                      stream: engine.changes,
                      builder: (context, _) => ListenableBuilder(
                        listenable: log,
                        builder: (context, _) =>
                            _status(context, engine.snapshot),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _status(BuildContext context, FlowSnapshot s) {
    final scheme = Theme.of(context).colorScheme;
    final ds = Ds.of(context);
    final last = log.lines.isEmpty ? null : log.lines.last;
    final (icon, color, text) = switch (s.status) {
      FlowStatus.done => (Icons.check_circle, ds.success, 'Finished'),
      FlowStatus.error => (Icons.error, scheme.error, 'Stopped with an error'),
      _ when last?.kind == LogKind.ignored => (
        Icons.info_outline,
        ds.warning,
        last!.text,
      ),
      _ => (Icons.circle_outlined, scheme.onSurfaceVariant, 'In ${s.state}'),
    };
    return Semantics(
      liveRegion: true,
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: Ds.s2),
          Expanded(
            child: Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
          if (s.status != FlowStatus.active)
            TextButton(onPressed: onRestart, child: const Text('Restart')),
        ],
      ),
    );
  }
}
