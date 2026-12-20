import 'package:flutter/foundation.dart';

import '../../models/notebook.dart';

/// Immutable node representing a segment in the hierarchical `#parent/child`
/// tag tree shown in the library sidebar.
@immutable
class TagTreeNode {
  TagTreeNode({
    required this.fullTag,
    required this.segment,
    required this.depth,
    required this.notebookCount,
    List<TagTreeNode> children = const <TagTreeNode>[],
  }) : children = List<TagTreeNode>.unmodifiable(children);

  /// Canonical full tag path with leading `#`, e.g. `#ml` or `#ml/gans`.
  final String fullTag;

  /// Display label for this segment without leading `#`, e.g. `ml` or `gans`.
  final String segment;

  /// Zero-based depth in the tree (`0` for root tags like `#ml`).
  final int depth;

  /// Deduplicated count of notebooks carrying this tag or any descendant tag.
  final int notebookCount;

  /// Sorted child tag nodes.
  final List<TagTreeNode> children;

  bool get hasChildren => children.isNotEmpty;
}

class _MutableTagNode {
  _MutableTagNode({
    required this.fullTag,
    required this.segment,
    required this.depth,
  });

  final String fullTag;
  final String segment;
  final int depth;
  final Set<String> notebookIds = <String>{};
  final Map<String, _MutableTagNode> children = <String, _MutableTagNode>{};

  TagTreeNode freeze() {
    final sortedChildren = children.values.toList()
      ..sort(
        (_MutableTagNode a, _MutableTagNode b) =>
            a.segment.toLowerCase().compareTo(b.segment.toLowerCase()),
      );
    return TagTreeNode(
      fullTag: fullTag,
      segment: segment,
      depth: depth,
      notebookCount: notebookIds.length,
      children: sortedChildren.map((_MutableTagNode c) => c.freeze()).toList(),
    );
  }
}

/// Builds a hierarchical, case-insensitively merged tag tree with deduplicated
/// notebook counts for every parent and descendant segment.
///
/// Malformed, empty, slash-only, and whitespace tags are safely skipped.
List<TagTreeNode> buildTagTree(Iterable<Notebook> notebooks) {
  final roots = <String, _MutableTagNode>{};

  for (final notebook in notebooks) {
    final nbId = notebook.id;
    for (final rawTag in notebook.tags) {
      final normalized = Notebook.normalizeTag(rawTag);
      if (normalized.isEmpty) {
        continue;
      }
      final body = normalized.substring(1);
      final segments = body
          .split('/')
          .map((String s) => s.trim())
          .where((String s) => s.isNotEmpty)
          .toList();
      if (segments.isEmpty) {
        continue;
      }

      var currentMap = roots;
      final pathParts = <String>[];
      for (var i = 0; i < segments.length; i++) {
        final segment = segments[i];
        final key = segment.toLowerCase();
        final existing = currentMap[key];
        final _MutableTagNode node;
        if (existing != null) {
          node = existing;
          pathParts.add(node.segment);
        } else {
          pathParts.add(segment);
          node = _MutableTagNode(
            fullTag: '#${pathParts.join('/')}',
            segment: segment,
            depth: i,
          );
          currentMap[key] = node;
        }
        node.notebookIds.add(nbId);
        currentMap = node.children;
      }
    }
  }

  final sortedRoots = roots.values.toList()
    ..sort(
      (_MutableTagNode a, _MutableTagNode b) =>
          a.segment.toLowerCase().compareTo(b.segment.toLowerCase()),
    );
  return List<TagTreeNode>.unmodifiable(
    sortedRoots.map((_MutableTagNode node) => node.freeze()),
  );
}
