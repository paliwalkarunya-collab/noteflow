import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme_tokens.dart';
import '../../state/noteflow_controller.dart';
import 'global_search_service.dart';
import 'page_search_indexer.dart';

Future<GlobalSearchTarget?> showGlobalSearchDialog(
  BuildContext context, {
  required NoteflowController controller,
  required PageSearchIndexer indexer,
  String initialQuery = '',
}) {
  return showDialog<GlobalSearchTarget>(
    context: context,
    builder: (BuildContext dialogContext) {
      return _GlobalSearchDialog(
        controller: controller,
        indexer: indexer,
        initialQuery: initialQuery,
      );
    },
  );
}

class _GlobalSearchDialog extends StatefulWidget {
  const _GlobalSearchDialog({
    required this.controller,
    required this.indexer,
    required this.initialQuery,
  });

  final NoteflowController controller;
  final PageSearchIndexer indexer;
  final String initialQuery;

  @override
  State<_GlobalSearchDialog> createState() => _GlobalSearchDialogState();
}

class _GlobalSearchDialogState extends State<_GlobalSearchDialog> {
  late final TextEditingController _queryController;
  String? _statusMessage;

  @override
  void initState() {
    super.initState();
    _queryController = TextEditingController(text: widget.initialQuery);
  }

  @override
  void dispose() {
    _queryController.dispose();
    super.dispose();
  }

  Future<void> _triggerIndexNow() async {
    final updated = await widget.indexer.indexAllNotebooks();
    if (!mounted) {
      return;
    }
    setState(() {
      _statusMessage = updated == 0
          ? 'All pages are up to date.'
          : 'Indexed $updated ${updated == 1 ? 'page' : 'pages'}.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final media = MediaQuery.sizeOf(context);
    final dialogWidth = math.min(560.0, media.width - 24.0);
    final maxDialogHeight = math.min(560.0, media.height * 0.78);

    return Dialog(
      key: const ValueKey<String>('global-search-dialog'),
      backgroundColor: tokens.modalSurface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: dialogWidth,
          maxHeight: maxDialogHeight,
        ),
        child: ListenableBuilder(
          listenable: Listenable.merge(<Listenable>[
            widget.controller,
            widget.indexer.isIndexing,
          ]),
          builder: (BuildContext context, _) {
            final query = _queryController.text;
            final groups = searchWorkspaceNotebooks(
              widget.controller.notebooks,
              query,
            );
            final coverage =
                countSearchIndexCoverage(widget.controller.notebooks);
            final isIndexing = widget.indexer.isIndexing.value;

            return Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Icon(Icons.manage_search_rounded, color: tokens.accent),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Global Search',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: tokens.primaryText,
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      SizedBox(
                        height: 44,
                        child: OutlinedButton.icon(
                          key: const ValueKey<String>('global-search-index-now'),
                          onPressed: isIndexing ? null : _triggerIndexNow,
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(44, 44),
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                          ),
                          icon: isIndexing
                              ? SizedBox(
                                  width: 15,
                                  height: 15,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: tokens.accent,
                                  ),
                                )
                              : const Icon(Icons.auto_fix_high_outlined, size: 17),
                          label: Text(isIndexing ? 'Indexing…' : 'Index Now'),
                        ),
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        tooltip: 'Close search',
                        onPressed: () => Navigator.of(context).pop(),
                        constraints: const BoxConstraints(
                          minWidth: 44,
                          minHeight: 44,
                        ),
                        icon: Icon(Icons.close, color: tokens.secondaryText),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    key: const ValueKey<String>('global-search-input'),
                    controller: _queryController,
                    autofocus: true,
                    onChanged: (_) => setState(() {}),
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      hintText: 'Search handwriting, PDFs, text, titles, #tags…',
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 12,
                      ),
                      prefixIcon: Icon(
                        Icons.search,
                        size: 20,
                        color: tokens.mutedText,
                      ),
                      suffixIcon: query.isEmpty
                          ? null
                          : IconButton(
                              tooltip: 'Clear query',
                              onPressed: () {
                                _queryController.clear();
                                setState(() {});
                              },
                              constraints: const BoxConstraints(
                                minWidth: 44,
                                minHeight: 44,
                              ),
                              icon: Icon(
                                Icons.close,
                                size: 18,
                                color: tokens.mutedText,
                              ),
                            ),
                    ),
                  ),
                  if (_statusMessage != null || coverage.pendingPages > 0) ...<Widget>[
                    const SizedBox(height: 8),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            _statusMessage ??
                                '${coverage.indexedPages} indexed · ${coverage.pendingPages} pending handwriting/PDF pages',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                  color: tokens.secondaryText,
                                ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 10),
                  Divider(
                    height: tokens.hairlineWidth,
                    thickness: tokens.hairlineWidth,
                    color: tokens.hairlineDivider,
                  ),
                  const SizedBox(height: 8),
                  Flexible(
                    child: query.trim().isEmpty
                        ? _buildEmptyPrompt(context, tokens, coverage)
                        : groups.isEmpty
                            ? _buildNoMatches(context, tokens, query.trim())
                            : ListView.separated(
                                shrinkWrap: true,
                                itemCount: groups.length,
                                separatorBuilder: (_, _) =>
                                    const SizedBox(height: 10),
                                itemBuilder: (BuildContext context, int index) {
                                  return _SearchGroupCard(
                                    group: groups[index],
                                    onTapHit: (GlobalSearchHit hit) {
                                      Navigator.of(context).pop(
                                        GlobalSearchTarget(
                                          notebookId: hit.notebookId,
                                          pageIndex: hit.pageIndex,
                                        ),
                                      );
                                    },
                                  );
                                },
                              ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildEmptyPrompt(
    BuildContext context,
    AppThemeTokens tokens,
    ({int indexedPages, int pendingPages}) coverage,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(Icons.saved_search_rounded, size: 34, color: tokens.mutedText),
          const SizedBox(height: 8),
          Text(
            'Search across every notebook, text box, PDF, and handwritten page.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: tokens.secondaryText,
                ),
          ),
          const SizedBox(height: 4),
          Text(
            '${coverage.indexedPages} pages indexed',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: tokens.mutedText,
                ),
          ),
        ],
      ),
    );
  }

  Widget _buildNoMatches(
    BuildContext context,
    AppThemeTokens tokens,
    String query,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(Icons.search_off_rounded, size: 34, color: tokens.mutedText),
          const SizedBox(height: 8),
          Text(
            'No matches for "$query"',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: tokens.primaryText,
                ),
          ),
          const SizedBox(height: 4),
          Text(
            'Tap Index Now to scan unindexed handwriting and PDF pages.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: tokens.secondaryText,
                ),
          ),
        ],
      ),
    );
  }
}

class _SearchGroupCard extends StatelessWidget {
  const _SearchGroupCard({
    required this.group,
    required this.onTapHit,
  });

  final GlobalSearchGroup group;
  final ValueChanged<GlobalSearchHit> onTapHit;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return Container(
      decoration: BoxDecoration(
        color: tokens.cardSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: tokens.hairlineDivider,
          width: tokens.hairlineWidth,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: Row(
              children: <Widget>[
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: Color(group.coverColorValue),
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    group.notebookTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: tokens.primaryText,
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                ),
                Text(
                  '${group.hits.length} ${group.hits.length == 1 ? 'hit' : 'hits'}',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: tokens.mutedText,
                      ),
                ),
              ],
            ),
          ),
          Divider(
            height: tokens.hairlineWidth,
            thickness: tokens.hairlineWidth,
            color: tokens.hairlineDivider,
          ),
          for (var i = 0; i < group.hits.length; i++) ...<Widget>[
            _SearchHitTile(
              hit: group.hits[i],
              onTap: () => onTapHit(group.hits[i]),
            ),
            if (i < group.hits.length - 1)
              Divider(
                height: tokens.hairlineWidth,
                thickness: tokens.hairlineWidth,
                color: tokens.hairlineDivider,
              ),
          ],
        ],
      ),
    );
  }
}

class _SearchHitTile extends StatelessWidget {
  const _SearchHitTile({
    required this.hit,
    required this.onTap,
  });

  final GlobalSearchHit hit;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final baseStyle = Theme.of(context).textTheme.bodySmall?.copyWith(
              color: tokens.secondaryText,
              height: 1.35,
            ) ??
        TextStyle(color: tokens.secondaryText, fontSize: 13);

    final start = hit.matchStart.clamp(0, hit.snippet.length);
    final end = (start + hit.matchLength).clamp(start, hit.snippet.length);

    return InkWell(
      key: ValueKey<String>(
        'global-search-hit-${hit.notebookId}-${hit.pageIndex}-${hit.source.name}',
      ),
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      hit.locationLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                            color: tokens.primaryText,
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.accentSoft,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      hit.sourceLabel,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            color: tokens.accent,
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text.rich(
                TextSpan(
                  style: baseStyle,
                  children: <InlineSpan>[
                    if (start > 0) TextSpan(text: hit.snippet.substring(0, start)),
                    if (end > start)
                      TextSpan(
                        text: hit.snippet.substring(start, end),
                        style: baseStyle.copyWith(
                          color: tokens.primaryText,
                          fontWeight: FontWeight.w700,
                          backgroundColor: tokens.accentSoft,
                        ),
                      ),
                    if (end < hit.snippet.length)
                      TextSpan(text: hit.snippet.substring(end)),
                  ],
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
