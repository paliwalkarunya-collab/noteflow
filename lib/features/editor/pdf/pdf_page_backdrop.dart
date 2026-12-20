import 'dart:async' show unawaited;

import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../../core/theme/app_theme_tokens.dart';
import '../../../storage/pdf_storage.dart';
import 'pdf_color_filter.dart';

/// Renders a single PDF page strictly underneath NoteFlow's ink layers.
///
/// The opened [PdfDocument] stays cached across page turns within the same
/// [pdfDocumentId] and is always disposed when switching documents or unmounting.
/// When [invertColors] is `true`, [smartPdfInvertMatrix] wraps ONLY this widget
/// so user annotations on upper layers are never altered.
class PdfPageBackdrop extends StatefulWidget {
  const PdfPageBackdrop({
    super.key,
    required this.pdfStorage,
    required this.pdfDocumentId,
    required this.pdfPageNumber,
    required this.size,
    required this.invertColors,
    required this.fallbackPaperColor,
  });

  final PdfStorage pdfStorage;
  final String pdfDocumentId;
  final int pdfPageNumber;
  final Size size;
  final bool invertColors;
  final Color fallbackPaperColor;

  @override
  State<PdfPageBackdrop> createState() => _PdfPageBackdropState();
}

class _PdfPageBackdropState extends State<PdfPageBackdrop> {
  PdfDocument? _document;
  bool _isLoading = true;
  String? _errorMessage;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_loadDocument());
  }

  @override
  void didUpdateWidget(covariant PdfPageBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pdfDocumentId != widget.pdfDocumentId ||
        !identical(oldWidget.pdfStorage, widget.pdfStorage)) {
      unawaited(_loadDocument());
    }
  }

  @override
  void dispose() {
    _loadGeneration++;
    final doc = _document;
    _document = null;
    if (doc != null) {
      unawaited(doc.dispose());
    }
    super.dispose();
  }

  Future<void> _loadDocument() async {
    final generation = ++_loadGeneration;
    final previous = _document;
    _document = null;
    if (previous != null) {
      unawaited(previous.dispose());
    }

    if (mounted) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });
    }

    try {
      final bytes = await widget.pdfStorage.loadPdfBytes(widget.pdfDocumentId);
      if (generation != _loadGeneration || !mounted) {
        return;
      }
      if (bytes == null || bytes.isEmpty) {
        setState(() {
          _isLoading = false;
          _errorMessage = 'PDF file unavailable';
        });
        return;
      }

      pdfrxFlutterInitialize();
      if (generation != _loadGeneration || !mounted) {
        return;
      }

      final doc = await PdfDocument.openData(
        bytes,
        sourceName: 'noteflow-pdf-${widget.pdfDocumentId}',
        useProgressiveLoading: false,
      );
      if (generation != _loadGeneration || !mounted) {
        unawaited(doc.dispose());
        return;
      }

      setState(() {
        _document = doc;
        _isLoading = false;
        _errorMessage = null;
      });
    } catch (_) {
      if (generation != _loadGeneration || !mounted) {
        return;
      }
      setState(() {
        _isLoading = false;
        _errorMessage = 'Unable to render PDF page';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final doc = _document;
    final filter = buildSmartPdfColorFilter(widget.invertColors);

    Widget content;
    if (doc != null &&
        widget.pdfPageNumber >= 1 &&
        widget.pdfPageNumber <= doc.pages.length) {
      content = PdfPageView(
        document: doc,
        pageNumber: widget.pdfPageNumber,
        maximumDpi: 300,
        decoration: const BoxDecoration(color: Colors.white),
      );
      if (filter != null) {
        content = ColorFiltered(
          colorFilter: filter,
          child: content,
        );
      }
    } else if (_isLoading) {
      content = ColoredBox(
        color: widget.fallbackPaperColor,
        child: Center(
          child: SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: tokens.accent,
            ),
          ),
        ),
      );
    } else {
      content = ColoredBox(
        color: widget.fallbackPaperColor,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  Icons.picture_as_pdf_outlined,
                  size: 32,
                  color: tokens.mutedText,
                ),
                const SizedBox(height: 8),
                Text(
                  _errorMessage ?? 'PDF page out of range',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: tokens.secondaryText,
                      ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return SizedBox(
      width: widget.size.width,
      height: widget.size.height,
      child: IgnorePointer(child: content),
    );
  }
}
