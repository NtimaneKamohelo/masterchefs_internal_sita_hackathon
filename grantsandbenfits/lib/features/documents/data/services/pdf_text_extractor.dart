import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Lightweight PDF content extractor for hackathon OCR.
///
/// Handles unencrypted / form PDFs (FlateDecode `Tj`/`TJ` text and embedded
/// JPEGs). Encrypted university transcripts are opened via PDFium in
/// [MlKitDocumentOcrService] instead.
class PdfTextExtractor {
  const PdfTextExtractor();

  /// Returns human-readable text recovered from PDF content streams.
  String extract(Uint8List pdfBytes) {
    if (pdfBytes.length < 5) return '';
    if (!(pdfBytes[0] == 0x25 &&
        pdfBytes[1] == 0x50 &&
        pdfBytes[2] == 0x44 &&
        pdfBytes[3] == 0x46)) {
      return '';
    }

    // Skip byte-stream parsing for encrypted PDFs — ciphertext looks like
    // garbage and confuses university/stamp detectors. PDFium handles those.
    if (_isEncrypted(pdfBytes)) return '';

    final bytes = pdfBytes;
    final parts = <String>[];
    var index = 0;

    while (index < bytes.length) {
      final streamAt = _indexOfAscii(bytes, 'stream', index);
      if (streamAt < 0) break;

      var dataStart = streamAt + 6;
      if (dataStart < bytes.length && bytes[dataStart] == 0x0D) dataStart++;
      if (dataStart < bytes.length && bytes[dataStart] == 0x0A) dataStart++;

      final endAt = _indexOfAscii(bytes, 'endstream', dataStart);
      if (endAt < 0) break;

      final raw = Uint8List.sublistView(bytes, dataStart, endAt);
      final decoded = _tryInflate(raw) ?? raw;
      final text = _extractPdfStrings(decoded);
      if (text.trim().isNotEmpty) {
        parts.add(text);
      }
      index = endAt + 9;
    }

    // Last-resort: searchable plaintext window (works after decrypt).
    final head = bytes.length > 262144
        ? Uint8List.sublistView(bytes, 0, 262144)
        : bytes;
    final rawHead = latin1.decode(head, allowInvalid: true);
    if (_looksLikeDocumentText(rawHead)) {
      parts.add(rawHead);
    }

    return parts.join('\n');
  }

  /// Returns embedded JPEG images (largest first), useful for crest/stamp OCR.
  List<Uint8List> extractEmbeddedJpegs(Uint8List pdfBytes, {int maxImages = 6}) {
    final bytes = pdfBytes;
    final found = <Uint8List>[];
    var index = 0;
    while (index < bytes.length - 3) {
      if (bytes[index] == 0xFF &&
          bytes[index + 1] == 0xD8 &&
          bytes[index + 2] == 0xFF) {
        var end = index + 3;
        while (end < bytes.length - 1) {
          if (bytes[end] == 0xFF && bytes[end + 1] == 0xD9) {
            found.add(Uint8List.sublistView(bytes, index, end + 2));
            index = end + 2;
            break;
          }
          end++;
        }
        if (end >= bytes.length - 1) break;
      } else {
        index++;
      }
    }

    // Also recover JPEG payloads nested after FlateDecode of DCT streams.
    index = 0;
    while (index < bytes.length) {
      final streamAt = _indexOfAscii(bytes, 'stream', index);
      if (streamAt < 0) break;
      var dataStart = streamAt + 6;
      if (dataStart < bytes.length && bytes[dataStart] == 0x0D) dataStart++;
      if (dataStart < bytes.length && bytes[dataStart] == 0x0A) dataStart++;
      final endAt = _indexOfAscii(bytes, 'endstream', dataStart);
      if (endAt < 0) break;
      final raw = Uint8List.sublistView(bytes, dataStart, endAt);
      final decoded = _tryInflate(raw);
      if (decoded != null) {
        final nested = _findJpegsIn(decoded);
        found.addAll(nested);
      } else {
        found.addAll(_findJpegsIn(raw));
      }
      index = endAt + 9;
    }

    found.sort((a, b) => b.length.compareTo(a.length));
    // De-dupe by length+header fingerprint.
    final unique = <Uint8List>[];
    final seen = <String>{};
    for (final img in found) {
      if (img.length < 100) continue;
      final key = '${img.length}:${img[0]}${img[1]}${img[img.length - 1]}';
      if (seen.add(key)) unique.add(img);
      if (unique.length >= maxImages) break;
    }
    return unique;
  }

  List<Uint8List> _findJpegsIn(Uint8List data) {
    final found = <Uint8List>[];
    var index = 0;
    while (index < data.length - 3) {
      if (data[index] == 0xFF &&
          data[index + 1] == 0xD8 &&
          data[index + 2] == 0xFF) {
        var end = index + 3;
        while (end < data.length - 1) {
          if (data[end] == 0xFF && data[end + 1] == 0xD9) {
            found.add(Uint8List.sublistView(data, index, end + 2));
            index = end + 2;
            break;
          }
          end++;
        }
        if (end >= data.length - 1) break;
      } else {
        index++;
      }
    }
    return found;
  }

  bool _isEncrypted(Uint8List bytes) =>
      _indexOfAscii(bytes, '/Encrypt', 0) >= 0;

  bool _looksLikeDocumentText(String raw) {
    final lower = raw.toLowerCase();
    return lower.contains('bursary') ||
        lower.contains('application') ||
        lower.contains('sita') ||
        lower.contains('academic transcript') ||
        lower.contains('academic record') ||
        lower.contains('university') ||
        lower.contains('registrar') ||
        lower.contains('student number') ||
        lower.contains('vanderbijlpark') ||
        lower.contains('qualification') ||
        lower.contains('saps') ||
        lower.contains('payslip') ||
        lower.contains('total guaranteed package') ||
        lower.contains('proof of address') ||
        lower.contains('certified') ||
        lower.contains('official stamp') ||
        lower.contains('signature') ||
        lower.contains('crest') ||
        lower.contains('unisa');
  }

  Uint8List? _tryInflate(Uint8List raw) {
    if (raw.isEmpty) return null;
    try {
      return Uint8List.fromList(ZLibCodec().decode(raw));
    } catch (_) {}
    try {
      return Uint8List.fromList(ZLibCodec(raw: true).decode(raw));
    } catch (_) {}
    if (raw.length > 2 && (raw[0] == 0x0D || raw[0] == 0x0A)) {
      return _tryInflate(Uint8List.sublistView(raw, 1));
    }
    return null;
  }

  String _extractPdfStrings(Uint8List data) {
    final out = StringBuffer();
    var i = 0;
    while (i < data.length) {
      final b = data[i];
      if (b == 0x28) {
        final parsed = _readLiteralString(data, i);
        if (parsed != null) {
          final text = parsed.$1.trim();
          if (text.isNotEmpty && _looksUseful(text)) {
            if (out.isNotEmpty) out.write(' ');
            out.write(text);
          }
          i = parsed.$2;
          continue;
        }
      }
      i++;
    }
    return out.toString();
  }

  (String, int)? _readLiteralString(Uint8List data, int start) {
    if (start >= data.length || data[start] != 0x28) return null;
    final buf = StringBuffer();
    var i = start + 1;
    var depth = 1;
    while (i < data.length && depth > 0) {
      final c = data[i];
      if (c == 0x5C && i + 1 < data.length) {
        final n = data[i + 1];
        switch (n) {
          case 0x6E:
            buf.write('\n');
            i += 2;
            break;
          case 0x72:
            buf.write('\r');
            i += 2;
            break;
          case 0x74:
            buf.write('\t');
            i += 2;
            break;
          case 0x62:
            buf.write('\b');
            i += 2;
            break;
          case 0x66:
            buf.write('\f');
            i += 2;
            break;
          case 0x28:
          case 0x29:
          case 0x5C:
            buf.writeCharCode(n);
            i += 2;
            break;
          default:
            if (n >= 0x30 && n <= 0x37) {
              var oct = n - 0x30;
              var len = 1;
              while (len < 3 &&
                  i + 1 + len < data.length &&
                  data[i + 1 + len] >= 0x30 &&
                  data[i + 1 + len] <= 0x37) {
                oct = (oct << 3) + (data[i + 1 + len] - 0x30);
                len++;
              }
              buf.writeCharCode(oct & 0xFF);
              i += 1 + len;
            } else {
              buf.writeCharCode(n);
              i += 2;
            }
        }
        continue;
      }
      if (c == 0x28) {
        depth++;
        buf.write('(');
        i++;
        continue;
      }
      if (c == 0x29) {
        depth--;
        if (depth == 0) {
          i++;
          break;
        }
        buf.write(')');
        i++;
        continue;
      }
      buf.writeCharCode(c);
      i++;
    }
    return (buf.toString(), i);
  }

  bool _looksUseful(String text) {
    if (text.length > 800) return false;
    final printable = text.replaceAll(RegExp(r'[^\x20-\x7E\n\r\t]'), '');
    if (printable.trim().length < 2) return false;
    if (printable.trim().length < text.length * 0.55 && text.length > 8) {
      return false;
    }
    return true;
  }

  int _indexOfAscii(Uint8List data, String needle, int start) {
    final n = ascii.encode(needle);
    if (n.isEmpty || start >= data.length) return -1;
    outer:
    for (var i = start; i <= data.length - n.length; i++) {
      for (var j = 0; j < n.length; j++) {
        if (data[i + j] != n[j]) continue outer;
      }
      return i;
    }
    return -1;
  }
}
