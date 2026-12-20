import 'pdf_storage.dart';

PdfStorage createDefaultPdfStorage() {
  throw UnsupportedError(
    'No PDF storage backend is available on this platform.',
  );
}
