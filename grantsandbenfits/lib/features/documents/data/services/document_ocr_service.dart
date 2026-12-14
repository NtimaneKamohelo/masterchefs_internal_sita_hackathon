import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:grantsandbenfits/features/documents/data/services/pdf_text_extractor.dart';
import 'package:grantsandbenfits/features/documents/domain/entities/uploaded_document.dart';
import 'package:image/image.dart' as img;
import 'package:pdfrx/pdfrx.dart';

/// Extracts readable text from uploaded images and PDFs.
abstract interface class DocumentOcrService {
  Future<String> extractText(UploadedDocument document);
}

/// On-device OCR using Google ML Kit on Android/iOS, with PDFium text extraction
/// for encrypted/digitally issued PDFs (e.g. VUT academic transcripts).
class MlKitDocumentOcrService implements DocumentOcrService {
  MlKitDocumentOcrService({PdfTextExtractor? pdfTextExtractor})
      : _pdfTextExtractor = pdfTextExtractor ?? const PdfTextExtractor();

  final PdfTextExtractor _pdfTextExtractor;
  static bool _pdfrxReady = false;

  @override
  Future<String> extractText(UploadedDocument document) async {
    final lower = document.fileName.toLowerCase();
    final isPdf = lower.endsWith('.pdf');

    final pdfiumText = isPdf ? await _extractWithPdfrx(document.bytes) : '';
    final embeddedPdfText =
        isPdf ? _pdfTextExtractor.extract(document.bytes) : '';
    // Synthetic / fixture PDFs are often `%PDF-1.4` + plaintext (no streams).
    final rawText = _extractRawText(document.bytes);
    final usableRaw =
        isPdf && _documentSignalScore(rawText) > 0 ? rawText : '';
    final fallbackText = isPdf
        ? _preferRicherText(
            _preferRicherText(pdfiumText, embeddedPdfText),
            usableRaw,
          )
        : rawText;

    if (document.isSyntheticSample || kIsWeb) {
      return fallbackText;
    }

    if (!Platform.isAndroid && !Platform.isIOS) {
      // Desktop: PDFium text is enough for digitally issued transcripts.
      return fallbackText;
    }

    final ocrChunks = <String>[];

    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) {
      final text = await _runMlKitOcr(document.bytes, 'jpg');
      if (text.isNotEmpty) ocrChunks.add(text);
    } else if (lower.endsWith('.png')) {
      final text = await _runMlKitOcr(document.bytes, 'png');
      if (text.isNotEmpty) ocrChunks.add(text);
    } else if (isPdf) {
      // Render pages (crest/stamp/signature artwork) then OCR with ML Kit.
      final pageImages = await _renderPdfPages(document.bytes);
      for (final image in pageImages) {
        final text = await _runMlKitOcr(image, 'png');
        if (text.isNotEmpty) ocrChunks.add(text);
      }
      // Also try any embedded JPEGs recovered from the byte stream.
      final embedded = _pdfTextExtractor.extractEmbeddedJpegs(document.bytes);
      for (final image in embedded) {
        final text = await _runMlKitOcr(image, 'jpg');
        if (text.isNotEmpty) ocrChunks.add(text);
      }
    }

    final ocrText = ocrChunks.join('\n');
    final merged = <String>[
      if (fallbackText.trim().isNotEmpty) fallbackText.trim(),
      if (ocrText.trim().isNotEmpty) ocrText.trim(),
    ].join('\n');

    if (merged.trim().isNotEmpty) return merged;
    return isPdf ? '' : _extractRawText(document.bytes);
  }

  String _preferRicherText(String a, String b) {
    final aScore = _documentSignalScore(a);
    final bScore = _documentSignalScore(b);
    if (aScore == 0 && bScore == 0) {
      return a.length >= b.length ? a : b;
    }
    return aScore >= bScore ? a : b;
  }

  int _documentSignalScore(String text) {
    final lower = text.toLowerCase();
    var score = 0;
    for (final token in [
      'academic transcript',
      'academic record',
      'university',
      'registrar',
      'vanderbijlpark',
      'student number',
      'certificate of conduct',
      'bursary',
      'application form',
      'qualification',
      'saps',
      'south african police',
      'payslip',
      'total guaranteed package',
      'company name',
      'proof of address',
      'residential',
      'postal',
      'id number',
      'commissioner of oaths',
      'certified',
      'official stamp',
      'examinations stamp',
      'signature',
      'crest',
      'emblem',
      'unisa',
      'nsfas',
    ]) {
      if (lower.contains(token)) score += 3;
    }
    if (RegExp(r'\b\d{13}\b').hasMatch(text)) score += 2;
    score += (text.length / 500).floor().clamp(0, 5);
    return score;
  }

  Future<String> _extractWithPdfrx(Uint8List pdfBytes) async {
    try {
      await _ensurePdfrx();
      final doc = await PdfDocument.openData(
        pdfBytes,
        sourceName: 'upload.pdf',
        firstAttemptByEmptyPassword: true,
      );
      try {
        final buffer = StringBuffer();
        for (final page in doc.pages) {
          final raw = await page.loadText();
          final text = raw?.fullText.trim() ?? '';
          if (text.isNotEmpty) {
            if (buffer.isNotEmpty) buffer.writeln();
            buffer.write(text);
          }
        }
        return buffer.toString();
      } finally {
        await doc.dispose();
      }
    } catch (_) {
      return '';
    }
  }

  Future<List<Uint8List>> _renderPdfPages(Uint8List pdfBytes) async {
    try {
      await _ensurePdfrx();
      final doc = await PdfDocument.openData(
        pdfBytes,
        sourceName: 'upload.pdf',
        firstAttemptByEmptyPassword: true,
      );
      try {
        if (doc.pages.isEmpty) return const [];
        // First + last page usually carry crest/letterhead and registrar stamp.
        final indexes = <int>{
          0,
          doc.pages.length - 1,
          if (doc.pages.length > 2) doc.pages.length - 2,
        }.toList()
          ..sort();
        final out = <Uint8List>[];
        for (final i in indexes) {
          final page = doc.pages[i];
          final scale = 1.5;
          final rendered = await page.render(
            width: (page.width * scale).round(),
            height: (page.height * scale).round(),
          );
          if (rendered == null) continue;
          try {
            final image = rendered.createImageNF();
            out.add(Uint8List.fromList(img.encodePng(image)));
          } finally {
            rendered.dispose();
          }
        }
        return out;
      } finally {
        await doc.dispose();
      }
    } catch (_) {
      return const [];
    }
  }

  Future<void> _ensurePdfrx() async {
    if (_pdfrxReady) return;
    // Unit tests (and some desktop hosts) lack path_provider; set cache first
    // so pdfrxFlutterInitialize skips getTemporaryDirectory().
    Pdfrx.cacheDirectoryPath ??= Directory.systemTemp.path;
    await pdfrxFlutterInitialize();
    _pdfrxReady = true;
  }

  Future<String> _runMlKitOcr(Uint8List imageBytes, String extension) async {
    File? tempFile;
    TextRecognizer? recognizer;
    try {
      final timestamp = DateTime.now().microsecondsSinceEpoch;
      tempFile = File(
        '${Directory.systemTemp.path}${Platform.pathSeparator}gb_ocr_$timestamp.$extension',
      );
      await tempFile.writeAsBytes(imageBytes, flush: true);

      recognizer = TextRecognizer(script: TextRecognitionScript.latin);
      final inputImage = InputImage.fromFilePath(tempFile.path);
      final recognized = await recognizer.processImage(inputImage);
      return recognized.text;
    } catch (_) {
      return '';
    } finally {
      await recognizer?.close();
      if (tempFile != null && await tempFile.exists()) {
        try {
          await tempFile.delete();
        } catch (_) {}
      }
    }
  }

  String _extractRawText(Uint8List bytes) {
    final slice = bytes.length > 65536
        ? Uint8List.sublistView(bytes, 0, 65536)
        : bytes;
    return latin1.decode(slice, allowInvalid: true);
  }
}
