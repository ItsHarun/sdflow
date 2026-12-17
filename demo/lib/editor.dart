// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'theme.dart';

/// One line in the problems panel.
typedef Problem = ({String code, String where, String message, bool warning});

/// The JSON editor and, under it, what is wrong with it.
class EditorPane extends StatelessWidget {
  const EditorPane({
    super.key,
    required this.controller,
    required this.problems,
    required this.stateCount,
    required this.stale,
  });

  final TextEditingController controller;
  final List<Problem> problems;

  /// States in the running definition, or null when it does not parse.
  final int? stateCount;

  /// Whether the preview runs an older, valid version of the text.
  final bool stale;

  @override
  Widget build(BuildContext context) {
    final ds = Ds.of(context);
    return ColoredBox(
      color: ds.canvas,
      child: Column(
        children: [
          Expanded(
            child: Semantics(
              label: 'Flow definition JSON',
              child: TextField(
                key: const ValueKey('editor'),
                controller: controller,
                maxLines: null,
                expands: true,
                textAlignVertical: TextAlignVertical.top,
                style: mono(context),
                keyboardType: TextInputType.multiline,
                autocorrect: false,
                enableSuggestions: false,
                smartQuotesType: SmartQuotesType.disabled,
                smartDashesType: SmartDashesType.disabled,
                decoration: const InputDecoration(
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: EdgeInsets.all(Ds.s4),
                ),
              ),
            ),
          ),
          const Divider(),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.3,
            ),
            child: _Problems(
              problems: problems,
              stateCount: stateCount,
              stale: stale,
            ),
          ),
        ],
      ),
    );
  }
}

class _Problems extends StatelessWidget {
  const _Problems({
    required this.problems,
    required this.stateCount,
    required this.stale,
  });

  final List<Problem> problems;
  final int? stateCount;
  final bool stale;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ds = Ds.of(context);
    final text = Theme.of(context).textTheme;
    final errors = problems.where((p) => !p.warning).length;
    final summary = errors == 0
        ? (
            Icons.check_circle,
            ds.success,
            'Valid · $stateCount states'
                '${problems.isEmpty ? '' : ' · ${problems.length} warnings'}',
          )
        : (
            Icons.error,
            scheme.error,
            '$errors ${errors == 1 ? 'problem' : 'problems'}'
                '${stale ? ' · the preview runs the last valid version' : ''}',
          );
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.all(Ds.s4),
      children: [
        Semantics(
          liveRegion: true,
          child: Row(
            children: [
              Icon(summary.$1, size: 18, color: summary.$2),
              const SizedBox(width: Ds.s2),
              Expanded(child: Text(summary.$3, style: text.bodyMedium)),
            ],
          ),
        ),
        for (final p in problems)
          Padding(
            padding: const EdgeInsets.only(top: Ds.s3),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  p.warning ? Icons.warning_amber : Icons.close,
                  size: 18,
                  color: p.warning ? ds.warning : scheme.error,
                ),
                const SizedBox(width: Ds.s2),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${p.code}  ${p.where}', style: mono(context)),
                      Text(
                        p.message,
                        style: text.bodySmall!.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
