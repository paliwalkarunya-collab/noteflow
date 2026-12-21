import 'dart:math' as math;

import '../../models/models.dart';
import 'page_search_indexer.dart';

enum SearchMatchSource {
  title,
  tag,
  textBox,
  pdfOrOcr,
}

class GlobalSearchHit {
  const GlobalSearchHit({
    required this.notebookId,
    required this.notebookTitle,
    required this.coverColorValue,
    required this.pageIndex,
    required this.pageNumber,
    required this.source,
    required this.snippet,
    required this.matchStart,
    required this.matchLength,
    this.pageId,
    this.isPdfPage = false,
  });

  final String notebookId;
  final String notebookTitle;
  final int coverColorValue;
  final int pageIndex;
  final int pageNumber;
  final SearchMatchSource source;
  final String snippet;
  final int matchStart;
  final int matchLength;
  final String? pageId;
  final bool isPdfPage;

  String get sourceLabel {
    switch (source) {
      case SearchMatchSource.title:
        return 'Title';
      case SearchMatchSource.tag:
        return 'Tag';
      case SearchMatchSource.textBox:
        return 'Text';
      case SearchMatchSource.pdfOrOcr:
        return isPdfPage ? 'PDF / Ink' : 'Handwriting';
    }
  }

  String get locationLabel => '$notebookTitle · Page $pageNumber';
}

class GlobalSearchGroup {
  const GlobalSearchGroup({
    required this.notebookId,
    required this.notebookTitle,
    required this.coverColorValue,
    required this.hits,
  });

  final String notebookId;
  final String notebookTitle;
  final int coverColorValue;
  final List<GlobalSearchHit> hits;
}

class GlobalSearchTarget {
  const GlobalSearchTarget({
    required this.notebookId,
    required this.pageIndex,
  });

  final String notebookId;
  final int pageIndex;
}

({String snippet, int matchStart, int matchLength}) buildMatchSnippet(
  String sourceText,
  String lowerQuery, {
  int maxRadius = 32,
}) {
  final normalized = sourceText.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (normalized.isEmpty) {
    return (snippet: '', matchStart: 0, matchLength: 0);
  }
  final lowerText = normalized.toLowerCase();
  final idx = lowerText.indexOf(lowerQuery);
  if (idx < 0) {
    final end = math.min(normalized.length, maxRadius * 2);
    final clipped =
        end < normalized.length ? '${normalized.substring(0, end)}…' : normalized;
    return (snippet: clipped, matchStart: 0, matchLength: 0);
  }

  final rawStart = math.max(0, idx - maxRadius);
  final rawEnd = math.min(normalized.length, idx + lowerQuery.length + maxRadius);
  final prefix = rawStart > 0 ? '…' : '';
  final suffix = rawEnd < normalized.length ? '…' : '';
  final body = normalized.substring(rawStart, rawEnd);
  final snippet = '$prefix$body$suffix';
  final matchStart = prefix.length + (idx - rawStart);
  return (
    snippet: snippet,
    matchStart: matchStart,
    matchLength: lowerQuery.length,
  );
}

List<GlobalSearchGroup> searchWorkspaceNotebooks(
  List<Notebook> notebooks,
  String rawQuery,
) {
  final trimmed = rawQuery.trim();
  if (trimmed.isEmpty) {
    return const <GlobalSearchGroup>[];
  }
  final lowerQuery = trimmed.toLowerCase();
  final groups = <GlobalSearchGroup>[];

  for (final nb in notebooks) {
    if (nb.isTrashed) {
      continue;
    }
    final hits = <GlobalSearchHit>[];

    if (nb.title.toLowerCase().contains(lowerQuery)) {
      final s = buildMatchSnippet(nb.title, lowerQuery);
      hits.add(
        GlobalSearchHit(
          notebookId: nb.id,
          notebookTitle: nb.title,
          coverColorValue: nb.coverColorValue,
          pageIndex: 0,
          pageNumber: 1,
          source: SearchMatchSource.title,
          snippet: s.snippet,
          matchStart: s.matchStart,
          matchLength: s.matchLength,
          pageId: nb.pages.isNotEmpty ? nb.pages.first.id : null,
        ),
      );
    }

    for (final tag in nb.tags) {
      if (tag.toLowerCase().contains(lowerQuery)) {
        final s = buildMatchSnippet(tag, lowerQuery);
        hits.add(
          GlobalSearchHit(
            notebookId: nb.id,
            notebookTitle: nb.title,
            coverColorValue: nb.coverColorValue,
            pageIndex: 0,
            pageNumber: 1,
            source: SearchMatchSource.tag,
            snippet: s.snippet,
            matchStart: s.matchStart,
            matchLength: s.matchLength,
            pageId: nb.pages.isNotEmpty ? nb.pages.first.id : null,
          ),
        );
        break;
      }
    }

    for (var i = 0; i < nb.pages.length; i++) {
      final page = nb.pages[i];
      var addedTextBoxHit = false;
      for (final box in page.textBoxes) {
        if (box.text.toLowerCase().contains(lowerQuery)) {
          final s = buildMatchSnippet(box.text, lowerQuery);
          hits.add(
            GlobalSearchHit(
              notebookId: nb.id,
              notebookTitle: nb.title,
              coverColorValue: nb.coverColorValue,
              pageIndex: i,
              pageNumber: i + 1,
              source: SearchMatchSource.textBox,
              snippet: s.snippet,
              matchStart: s.matchStart,
              matchLength: s.matchLength,
              pageId: page.id,
              isPdfPage: page.isPdfPage,
            ),
          );
          addedTextBoxHit = true;
          break;
        }
      }

      final ocrText = page.indexedOcrText;
      if (ocrText != null &&
          ocrText.isNotEmpty &&
          ocrText.toLowerCase().contains(lowerQuery)) {
        // Avoid duplicate page hit only if textBox didn't already cover it;
        // actually showing OCR/PDF hit as well is helpful when both match!
        if (!addedTextBoxHit ||
            ocrText.toLowerCase() !=
                page.textBoxes
                    .map((PageTextBox b) => b.text)
                    .join('\n')
                    .toLowerCase()) {
          final s = buildMatchSnippet(ocrText, lowerQuery);
          hits.add(
            GlobalSearchHit(
              notebookId: nb.id,
              notebookTitle: nb.title,
              coverColorValue: nb.coverColorValue,
              pageIndex: i,
              pageNumber: i + 1,
              source: SearchMatchSource.pdfOrOcr,
              snippet: s.snippet,
              matchStart: s.matchStart,
              matchLength: s.matchLength,
              pageId: page.id,
              isPdfPage: page.isPdfPage,
            ),
          );
        }
      }
    }

    if (hits.isNotEmpty) {
      groups.add(
        GlobalSearchGroup(
          notebookId: nb.id,
          notebookTitle: nb.title,
          coverColorValue: nb.coverColorValue,
          hits: List<GlobalSearchHit>.unmodifiable(hits),
        ),
      );
    }
  }

  return List<GlobalSearchGroup>.unmodifiable(groups);
}

({int indexedPages, int pendingPages}) countSearchIndexCoverage(
  List<Notebook> notebooks,
) {
  var indexed = 0;
  var pending = 0;
  for (final nb in notebooks) {
    for (final page in nb.pages) {
      if (!pageHasIndexableInkOrPdf(page)) {
        continue;
      }
      if (PageSearchIndexer.needsIndexing(page)) {
        pending++;
      } else {
        indexed++;
      }
    }
  }
  return (indexedPages: indexed, pendingPages: pending);
}
