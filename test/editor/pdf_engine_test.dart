import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noteflow/core/theme/app_theme_tokens.dart';
import 'package:noteflow/features/editor/editor_controller.dart';
import 'package:noteflow/features/editor/pdf/pdf_color_filter.dart';
import 'package:noteflow/features/editor/pdf/pdf_import_service.dart';
import 'package:noteflow/models/models.dart';
import 'package:noteflow/state/noteflow_controller.dart';
import 'package:noteflow/storage/in_memory_pdf_storage.dart';
import 'package:noteflow/storage/in_memory_storage_backend.dart';
import 'package:noteflow/storage/notebook_repository.dart';
import 'package:noteflow/storage/pdf_storage.dart';
import 'package:noteflow/storage/pdf_storage_io.dart';

({double r, double g, double b, double a}) _applyMatrix(
  List<double> m,
  double r,
  double g,
  double b, [
  double a = 255.0,
]) {
  double clamp(double v) => v.clamp(0.0, 255.0);
  return (
    r: clamp(m[0] * r + m[1] * g + m[2] * b + m[3] * a + m[4]),
    g: clamp(m[5] * r + m[6] * g + m[7] * b + m[8] * a + m[9]),
    b: clamp(m[10] * r + m[11] * g + m[12] * b + m[13] * a + m[14]),
    a: clamp(m[15] * r + m[16] * g + m[17] * b + m[18] * a + m[19]),
  );
}

void main() {
  group('PDF domain model serialization and backwards compatibility', () {
    test('NotePage round-trips PDF metadata and custom dimensions', () {
      final page = NotePage(
        id: 'pdf-p1',
        index: 0,
        pageSize: PageSize.custom,
        customWidth: 960,
        customHeight: 540,
        template: PaperTemplate.blank,
        pdfDocumentId: 'doc-123',
        pdfPageNumber: 2,
        layers: <NoteLayer>[NoteLayer(id: 'l1', name: 'Layer 1')],
      );

      expect(page.isPdfPage, isTrue);
      expect(page.effectiveLogicalSize, const Size(960, 540));

      final restored = NotePage.fromJson(
        jsonDecode(jsonEncode(page.toJson())) as Map<String, dynamic>,
      );
      expect(restored, equals(page));
      expect(restored.hashCode, equals(page.hashCode));
      expect(restored.pdfDocumentId, 'doc-123');
      expect(restored.pdfPageNumber, 2);
      expect(restored.effectiveLogicalSize, const Size(960, 540));

      final cleared = restored.copyWith(clearPdf: true, clearCustomSize: true);
      expect(cleared.isPdfPage, isFalse);
      expect(cleared.pdfDocumentId, isNull);
      expect(cleared.pdfPageNumber, isNull);
      expect(cleared.customWidth, isNull);
      expect(cleared.customHeight, isNull);
      expect(cleared.effectiveLogicalSize, PageSize.custom.logicalSize);
    });

    test('NotePage.fromJson stays backwards-compatible with Phase 1 & 2 JSON', () {
      final legacy = NotePage.fromJson(const <String, dynamic>{
        'id': 'legacy-p1',
        'index': 0,
        'canvasMode': 'fixedPage',
        'pageSize': 'a4',
        'template': 'dotted',
        'paperColorValue': 0,
        'layers': <Map<String, dynamic>>[
          <String, dynamic>{'id': 'l1', 'name': 'Layer 1'},
        ],
      });

      expect(legacy.isPdfPage, isFalse);
      expect(legacy.pdfDocumentId, isNull);
      expect(legacy.pdfPageNumber, isNull);
      expect(legacy.customWidth, isNull);
      expect(legacy.customHeight, isNull);
      expect(legacy.effectiveLogicalSize, PageSize.a4.logicalSize);

      final encoded = legacy.toJson();
      expect(encoded.containsKey('pdfDocumentId'), isFalse);
      expect(encoded.containsKey('pdfPageNumber'), isFalse);
      expect(encoded.containsKey('customWidth'), isFalse);
      expect(encoded.containsKey('customHeight'), isFalse);
    });

    test('AppSettings.smartPdfDarkMode defaults false and persists', () {
      final legacy = AppSettings.fromJson(const <String, dynamic>{
        'themeMode': 'oledDark',
        'oledTrueBlack': true,
        'toolbarDockEdge': 'top',
      });
      expect(legacy.smartPdfDarkMode, isFalse);

      final updated = legacy.copyWith(smartPdfDarkMode: true);
      final restored = AppSettings.fromJson(
        jsonDecode(jsonEncode(updated.toJson())) as Map<String, dynamic>,
      );
      expect(restored, equals(updated));
      expect(restored.smartPdfDarkMode, isTrue);
    });
  });

  group('Smart PDF Dark Mode color matrix', () {
    test('activates only when toggle is ON and theme is OLED Dark', () {
      expect(
        shouldApplySmartPdfDarkMode(
          smartPdfDarkMode: true,
          themeMode: AppThemeMode.oledDark,
        ),
        isTrue,
      );
      expect(
        shouldApplySmartPdfDarkMode(
          smartPdfDarkMode: false,
          themeMode: AppThemeMode.oledDark,
        ),
        isFalse,
      );
      expect(
        shouldApplySmartPdfDarkMode(
          smartPdfDarkMode: true,
          themeMode: AppThemeMode.lightPaper,
        ),
        isFalse,
      );
      expect(
        shouldApplySmartPdfDarkMode(
          smartPdfDarkMode: true,
          themeMode: AppThemeMode.warmSepia,
        ),
        isFalse,
      );

      expect(buildSmartPdfColorFilter(false), isNull);
      expect(buildSmartPdfColorFilter(true), isNotNull);
    });

    test('inverts white/black while preserving hue families', () {
      expect(smartPdfInvertMatrix, hasLength(20));

      final white = _applyMatrix(smartPdfInvertMatrix, 255, 255, 255);
      expect(white.r, closeTo(0, 0.5));
      expect(white.g, closeTo(0, 0.5));
      expect(white.b, closeTo(0, 0.5));
      expect(white.a, 255);

      final black = _applyMatrix(smartPdfInvertMatrix, 0, 0, 0);
      expect(black.r, closeTo(255, 0.5));
      expect(black.g, closeTo(255, 0.5));
      expect(black.b, closeTo(255, 0.5));
      expect(black.a, 255);

      final red = _applyMatrix(smartPdfInvertMatrix, 255, 0, 0);
      expect(red.r, greaterThan(red.g));
      expect(red.r, greaterThan(red.b));

      final green = _applyMatrix(smartPdfInvertMatrix, 0, 255, 0);
      expect(green.g, greaterThan(green.r));
      expect(green.g, greaterThan(green.b));

      final blue = _applyMatrix(smartPdfInvertMatrix, 0, 0, 255);
      expect(blue.b, greaterThan(blue.r));
      expect(blue.b, greaterThan(blue.g));
    });
  });

  group('PdfStorage implementations', () {
    test('sanitizePdfDocumentId strips path separators and unsafe characters',
        () {
      expect(sanitizePdfDocumentId('../secret/doc id.pdf'), '.._secret_doc_id.pdf');
      expect(sanitizePdfDocumentId(''), 'default');
    });

    test('InMemoryPdfStorage saves, defensively copies, loads, and deletes',
        () async {
      final storage = InMemoryPdfStorage();
      final bytes = Uint8List.fromList(<int>[37, 80, 68, 70, 45, 49, 46, 55]);

      await storage.savePdfBytes('doc-1', bytes);
      bytes[0] = 0;

      final loaded = await storage.loadPdfBytes('doc-1');
      expect(loaded, isNotNull);
      expect(loaded!.first, 37);

      await storage.deletePdfBytes('doc-1');
      expect(await storage.loadPdfBytes('doc-1'), isNull);
    });

    test('IoPdfStorage persists under noteflow/pdfs and deletes cleanly',
        () async {
      final tempDir = await Directory.systemTemp.createTemp('noteflow_pdf_test');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final storage = IoPdfStorage(
        directoryProvider: () async => tempDir,
      );
      final payload = Uint8List.fromList(<int>[37, 80, 68, 70, 1, 2, 3, 4]);

      await storage.savePdfBytes('lecture/01', payload);
      final loaded = await storage.loadPdfBytes('lecture/01');
      expect(loaded, equals(payload));

      final expectedFile = File(
        '${tempDir.path}${Platform.pathSeparator}noteflow${Platform.pathSeparator}pdfs${Platform.pathSeparator}lecture_01.pdf',
      );
      expect(await expectedFile.exists(), isTrue);

      await storage.deletePdfBytes('lecture/01');
      expect(await storage.loadPdfBytes('lecture/01'), isNull);
      expect(await expectedFile.exists(), isFalse);
    });
  });

  group('PdfImportService and controller flows', () {
    test('derivePdfNotebookTitle and normalizePdfPageSize handle edge cases', () {
      expect(derivePdfNotebookTitle('Lecture 04.PDF'), 'Lecture 04');
      expect(derivePdfNotebookTitle('  slides.pdf  '), 'slides');
      expect(derivePdfNotebookTitle('   '), 'Imported PDF');

      final standard = normalizePdfPageSize(const Size(612, 792));
      expect(standard, const Size(612, 792));

      final huge = normalizePdfPageSize(const Size(3200, 1600));
      expect(huge.width, closeTo(1600, 0.01));
      expect(huge.height, closeTo(800, 0.01));

      final invalid = normalizePdfPageSize(const Size(0, -10));
      expect(invalid, PageSize.a4.logicalSize);
    });

    test('imports PDF pages, inserts after current page, and cleans up orphans',
        () async {
      final pdfStorage = InMemoryPdfStorage();
      final repo = LocalNotebookRepository(backend: InMemoryStorageBackend());
      final nf = NoteflowController(repository: repo, pdfStorage: pdfStorage);
      await nf.initialize();
      addTearDown(nf.dispose);

      nf.setSmartPdfDarkMode(true);
      expect(nf.settings.smartPdfDarkMode, isTrue);

      final service = PdfImportService(
        pdfStorage: pdfStorage,
        pageSizesReader: (Uint8List _, String _) async => const <Size>[
          Size(612, 792),
          Size(960, 540),
        ],
      );

      await expectLater(
        service.importPdfBytes(name: 'empty.pdf', bytes: Uint8List(0)),
        throwsA(isA<PdfImportException>()),
      );

      final imported = await service.importPdfBytes(
        name: 'Linear Algebra.pdf',
        bytes: Uint8List.fromList(<int>[37, 80, 68, 70]),
      );
      expect(imported.title, 'Linear Algebra');
      expect(imported.pages, hasLength(2));
      expect(imported.pages[0].pdfPageNumber, 1);
      expect(imported.pages[0].effectiveLogicalSize, const Size(612, 792));
      expect(imported.pages[1].pdfPageNumber, 2);
      expect(imported.pages[1].effectiveLogicalSize, const Size(960, 540));
      expect(await pdfStorage.loadPdfBytes(imported.pdfDocumentId), isNotNull);

      final pdfNotebook = nf.createPdfNotebook(
        title: imported.title,
        pages: imported.pages,
      );
      expect(pdfNotebook.pages, hasLength(2));

      final editor = EditorController(
        noteflowController: nf,
        notebookId: pdfNotebook.id,
      );
      addTearDown(editor.dispose);

      final extraImport = await service.importPdfBytes(
        name: 'Appendix.pdf',
        bytes: Uint8List.fromList(<int>[37, 80, 68, 70, 50]),
      );
      final insertedAt = editor.insertPdfPages(extraImport.pages);
      expect(insertedAt, 1);
      expect(editor.pages, hasLength(4));
      expect(editor.currentPageIndex, 1);
      expect(editor.pages[1].pdfDocumentId, extraImport.pdfDocumentId);
      expect(editor.pages[2].pdfDocumentId, extraImport.pdfDocumentId);
      expect(editor.pages[3].pdfDocumentId, imported.pdfDocumentId);
      for (var i = 0; i < editor.pages.length; i++) {
        expect(editor.pages[i].index, i);
      }

      // Deleting the notebook removes both unreferenced PDF documents.
      nf.deleteNotebook(pdfNotebook.id);
      await Future<void>.delayed(Duration.zero);
      expect(await pdfStorage.loadPdfBytes(imported.pdfDocumentId), isNull);
      expect(await pdfStorage.loadPdfBytes(extraImport.pdfDocumentId), isNull);
    });
  });
}
