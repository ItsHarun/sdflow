import 'package:sdflow/sdflow.dart';

import 'flow_json.dart';

/// Words Mermaid reads as syntax when used as a state id; such states are
/// drawn under an alias.
const _mermaidKeywords = {
  'note', 'direction', 'state', 'end', 'as', 'class', 'classDef', 'style', //
  'click', 'hide', 'linkStyle', 'accTitle', 'accDescr',
};

/// A Mermaid `stateDiagram-v2` of [definition], which must be valid.
String toMermaid(JsonMap definition) {
  final states = statesOf(definition);
  final byKey = {for (final s in states) s.key: s};
  String id(String key) =>
      _mermaidKeywords.contains(key.toLowerCase()) ? '${key}_' : key;
  // A state that runs a subflow names it (SPEC §13.4).
  String label(StateJson s) => s.flow == null ? s.key : '${s.key} → ${s.flow}';
  final out = StringBuffer('stateDiagram-v2\n');

  void scope(String? parent, String initial, String indent) {
    out.writeln('$indent[*] --> ${id(initial)}');
    for (final s in states.where((s) => s.parent == parent)) {
      final alias = id(s.key) == s.key && s.flow == null
          ? ''
          : 'state "${label(s)}" as ${id(s.key)}';
      if (s.isCompound) {
        out.writeln('$indent${alias.isEmpty ? 'state ${s.key}' : alias} {');
        scope(s.key, s.initial!, '$indent  ');
        out.writeln('$indent}');
      } else {
        out.writeln('$indent${alias.isEmpty ? s.key : alias}');
      }
      if (s.isFinal) out.writeln('$indent${id(s.key)} --> [*]');
    }
    // Edges between siblings are drawn inside their composite, the rest at
    // the top level, where Mermaid resolves ids across composites.
    for (final s in states) {
      for (final t in transitionsOf(s)) {
        final target = t.target ?? s.key;
        final inside = s.parent == byKey[target]!.parent ? s.parent : null;
        if (inside == parent) {
          out.writeln('$indent${id(s.key)} --> ${id(target)}: ${_label(t)}');
        }
      }
    }
  }

  scope(null, definition['initial']! as String, '  ');
  return out.toString();
}

/// A Graphviz DOT digraph of [definition], which must be valid. Compound
/// states are clusters.
String toDot(JsonMap definition) {
  final states = statesOf(definition);
  final byKey = {for (final s in states) s.key: s};
  // A cluster can't be an edge's end, so edges to and from a compound state
  // use the point that marks its start, clipped at the cluster's border.
  // "key (start)" can't clash with a state: keys have no spaces.
  String node(String key) =>
      byKey[key]!.isCompound ? '"$key (start)"' : '"$key"';
  String clip(String attr, String key) =>
      byKey[key]!.isCompound ? ', $attr="cluster_$key"' : '';

  final out = StringBuffer()
    ..writeln('digraph "${definition['id']}" {')
    // newrank keeps labels on edges into clusters from piling up.
    ..writeln('  compound=true;')
    ..writeln('  newrank=true;')
    ..writeln('  node [shape=box, style=rounded, fontname="Helvetica"];')
    ..writeln('  edge [fontname="Helvetica", fontsize=10];')
    ..writeln('  "(start)" [shape=point];')
    ..writeln('  "(start)" -> ${node(definition['initial']! as String)};');

  void scope(String? parent, String indent) {
    for (final s in states.where((s) => s.parent == parent)) {
      if (s.isCompound) {
        out
          ..writeln('${indent}subgraph "cluster_${s.key}" {')
          ..writeln('$indent  label="${s.key}";')
          ..writeln('$indent  ${node(s.key)} [shape=point];')
          ..writeln('$indent  ${node(s.key)} -> ${node(s.initial!)};');
        scope(s.key, '$indent  ');
        out.writeln('$indent}');
      } else {
        final attrs = [
          if (s.isFinal) 'peripheries=2',
          if (s.flow case final flow?) 'label="${s.key} → $flow"',
        ];
        out.writeln(
            '$indent"${s.key}"${attrs.isEmpty ? '' : ' [${attrs.join(', ')}]'};');
      }
    }
  }

  scope(null, '  ');
  for (final s in states) {
    for (final t in transitionsOf(s)) {
      final target = t.target ?? s.key;
      final label = _label(t).replaceAll(r'\', r'\\').replaceAll('"', r'\"');
      out.writeln('  ${node(s.key)} -> ${node(target)} '
          '[label="$label"${clip('ltail', s.key)}${clip('lhead', target)}];');
    }
  }
  out.writeln('}');
  return out.toString();
}

/// The edge label: what fires the transition, then its guard.
String _label(TransitionJson t) {
  final trigger = switch (t.trigger) {
    Trigger.event => t.name!,
    Trigger.always => 'always',
    Trigger.after => 'after ${formatDelay(int.parse(t.name!))}',
    Trigger.done => 'done',
    Trigger.error => 'error',
  };
  return switch (t.guard) {
    null => trigger,
    // A registered guard, by name or as {type, params}.
    final String name || {'type': final String name} => '$trigger [$name]',
    // An inline expression (SPEC §3.9): its JSON would break the label.
    _ => '$trigger [expression]',
  };
}
