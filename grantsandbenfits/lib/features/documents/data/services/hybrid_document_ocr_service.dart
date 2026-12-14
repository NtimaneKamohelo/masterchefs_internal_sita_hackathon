import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:grantsandbenfits/features/documents/data/services/document_ocr_service.dart';
import 'package:grantsandbenfits/features/documents/domain/entities/uploaded_document.dart';

/// Hybrid OCR: on-device ML Kit first, then optional Gemini refine via a
/// trusted HTTPS/HTTP proxy. The Flutter app never receives GEMINI_API_KEY.
class HybridDocumentOcrService implements DocumentOcrService {
  HybridDocumentOcrService({
    required DocumentOcrService local,
    required String endpoint,
    http.Client? httpClient,
    this.timeout = const Duration(seconds: 25),
  }) : _local = local,
       _endpoint = endpoint.replaceAll(RegExp(r'/+$'), ''),
       _http = httpClient ?? http.Client();

  final DocumentOcrService _local;
  final String _endpoint;
  final http.Client _http;
  final Duration timeout;

  @override
  Future<String> extractText(UploadedDocument document) async {
    final localText = await _local.extractText(document);
    if (document.isSyntheticSample || _endpoint.isEmpty) {
      return localText;
    }

    try {
      // Send text first for speed/reliability. Vision is optional on the proxy.
      final uri = Uri.parse('$_endpoint/v1/ocr/refine');
      final response = await _http
          .post(
            uri,
            headers: const {'content-type': 'application/json'},
            body: jsonEncode({
              'fileName': document.fileName,
              'documentType': document.type.name,
              'mlKitText': localText,
            }),
          )
          .timeout(timeout);

      if (response.statusCode >= 400) {
        return localText;
      }

      final decoded = jsonDecode(response.body);
      if (decoded is! Map) return localText;
      final refined = '${decoded['refinedText'] ?? ''}'.trim();
      if (refined.isEmpty) return localText;

      // Keep local draft as a secondary search signal for stamp keywords.
      return '$refined\n$localText';
    } catch (_) {
      // Network / proxy failures must not block document scanning.
      return localText;
    }
  }

  _ImagePayload? _prepareImagePayload(UploadedDocument document) {
    final lower = document.fileName.toLowerCase();
    Uint8List? bytes;
    var mimeType = 'image/jpeg';

    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) {
      bytes = document.bytes;
      mimeType = 'image/jpeg';
    } else if (lower.endsWith('.png')) {
      bytes = document.bytes;
      mimeType = 'image/png';
    } else if (lower.endsWith('.pdf')) {
      bytes = _extractLargestEmbeddedJpeg(document.bytes);
      mimeType = 'image/jpeg';
    }

    if (bytes == null || bytes.isEmpty) return null;
    // Skip huge payloads; text-only refine still helps.
    if (bytes.length > 1_800_000) return null;
    return _ImagePayload(base64: base64Encode(bytes), mimeType: mimeType);
  }

  Uint8List? _extractLargestEmbeddedJpeg(Uint8List pdfBytes) {
    Uint8List? largest;
    var index = 0;
    while (index < pdfBytes.length - 3) {
      if (pdfBytes[index] == 0xFF &&
          pdfBytes[index + 1] == 0xD8 &&
          pdfBytes[index + 2] == 0xFF) {
        var end = index + 3;
        while (end < pdfBytes.length - 1) {
          if (pdfBytes[end] == 0xFF && pdfBytes[end + 1] == 0xD9) {
            final candidate = Uint8List.sublistView(pdfBytes, index, end + 2);
            if (largest == null || candidate.length > largest.length) {
              largest = candidate;
            }
            index = end + 2;
            break;
          }
          end++;
        }
        if (end >= pdfBytes.length - 1) break;
      } else {
        index++;
      }
    }
    return largest;
  }
}

class _ImagePayload {
  const _ImagePayload({required this.base64, required this.mimeType});

  final String base64;
  final String mimeType;
}
