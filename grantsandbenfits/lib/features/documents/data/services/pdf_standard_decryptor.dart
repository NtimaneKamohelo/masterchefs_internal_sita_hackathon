import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Decrypts PDF Standard Security (V2 / R3, RC4) when the user password is empty.
///
/// Many university academic transcripts (e.g. VUT `w31pkg.pdf`) are encrypted
/// with an empty open password. Without decrypting, OCR only sees ciphertext
/// and cannot read student name, campus, registrar signature, or crest labels.
class PdfStandardDecryptor {
  const PdfStandardDecryptor();

  static const _padding = <int>[
    0x28, 0xBF, 0x4E, 0x5E, 0x4E, 0x75, 0x8A, 0x41,
    0x64, 0x00, 0x4E, 0x56, 0xFF, 0xFA, 0x01, 0x08,
    0x2E, 0x2E, 0x00, 0xB6, 0xD0, 0x68, 0x3E, 0x80,
    0x2F, 0x0C, 0xA9, 0xFE, 0x64, 0x53, 0x69, 0x7A,
  ];

  /// Returns decrypted PDF bytes when possible; otherwise the original bytes.
  Uint8List maybeDecrypt(Uint8List pdfBytes) {
    if (!_looksLikePdf(pdfBytes) || !_isEncrypted(pdfBytes)) {
      return pdfBytes;
    }

    try {
      final info = _parseEncryptInfo(pdfBytes);
      if (info == null) return pdfBytes;
      // Only handle the common university-export case: RC4 V2/R3.
      if (info.revision < 2 || info.revision > 3 || info.version > 2) {
        return pdfBytes;
      }

      final fileKey = _computeFileKey(
        password: '',
        oEntry: info.oEntry,
        permissions: info.permissions,
        documentId: info.documentId,
        revision: info.revision,
        keyLengthBytes: info.keyLengthBytes,
      );

      return _decryptAllStreams(pdfBytes, fileKey, info.keyLengthBytes);
    } catch (_) {
      return pdfBytes;
    }
  }

  bool _looksLikePdf(Uint8List bytes) =>
      bytes.length > 5 &&
      bytes[0] == 0x25 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x44 &&
      bytes[3] == 0x46;

  bool _isEncrypted(Uint8List bytes) =>
      _indexOfAscii(bytes, '/Encrypt', 0) >= 0;

  _EncryptInfo? _parseEncryptInfo(Uint8List bytes) {
    final latin = latin1.decode(bytes, allowInvalid: true);
    final encRef = RegExp(r'/Encrypt\s+(\d+)\s+(\d+)\s+R').firstMatch(latin);
    if (encRef == null) return null;
    final encObjNum = int.parse(encRef.group(1)!);

    final encObj = _extractObjectBody(bytes, encObjNum);
    if (encObj == null) return null;

    final oEntry = _extractBinaryString(encObj, '/O') ??
        _extractHexString(encObj, '/O');
    final idEntry = _extractDocumentId(bytes);
    if (oEntry == null || idEntry == null) return null;

    final permissions = int.tryParse(
          RegExp(r'/P\s+(-?\d+)').firstMatch(latin1.decode(encObj, allowInvalid: true))?.group(1) ??
              '',
        ) ??
        0;
    final revision = int.tryParse(
          RegExp(r'/R\s+(\d+)').firstMatch(latin1.decode(encObj, allowInvalid: true))?.group(1) ??
              '3',
        ) ??
        3;
    final version = int.tryParse(
          RegExp(r'/V\s+(\d+)').firstMatch(latin1.decode(encObj, allowInvalid: true))?.group(1) ??
              '2',
        ) ??
        2;
    final lengthBits = int.tryParse(
          RegExp(r'/Length\s+(\d+)').firstMatch(latin1.decode(encObj, allowInvalid: true))?.group(1) ??
              '40',
        ) ??
        40;

    return _EncryptInfo(
      oEntry: oEntry,
      documentId: idEntry,
      permissions: permissions,
      revision: revision,
      version: version,
      keyLengthBytes: (lengthBits / 8).round().clamp(5, 16),
    );
  }

  Uint8List? _extractObjectBody(Uint8List bytes, int objectNumber) {
    final pattern = ascii.encode('$objectNumber 0 obj');
    final start = _indexOfBytes(bytes, pattern, 0);
    if (start < 0) return null;
    final end = _indexOfAscii(bytes, 'endobj', start);
    if (end < 0) return null;
    return Uint8List.sublistView(bytes, start, end);
  }

  Uint8List? _extractDocumentId(Uint8List bytes) {
    final latin = latin1.decode(bytes, allowInvalid: true);
    final match = RegExp(
      r'/ID\s*\[\s*<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>',
    ).firstMatch(latin);
    if (match == null) return null;
    return Uint8List.fromList(_hexToBytes(match.group(1)!));
  }

  Uint8List? _extractBinaryString(Uint8List objectBytes, String key) {
    final keyBytes = ascii.encode(key);
    final at = _indexOfBytes(objectBytes, keyBytes, 0);
    if (at < 0) return null;
    var i = at + keyBytes.length;
    while (i < objectBytes.length &&
        (objectBytes[i] == 0x20 ||
            objectBytes[i] == 0x0A ||
            objectBytes[i] == 0x0D ||
            objectBytes[i] == 0x09)) {
      i++;
    }
    if (i >= objectBytes.length || objectBytes[i] != 0x28) return null;
    // Literal string (
    i++;
    final out = <int>[];
    var depth = 1;
    while (i < objectBytes.length && depth > 0) {
      final c = objectBytes[i];
      if (c == 0x5C && i + 1 < objectBytes.length) {
        final n = objectBytes[i + 1];
        if (n >= 0x30 && n <= 0x37) {
          var oct = n - 0x30;
          var len = 1;
          while (len < 3 &&
              i + 1 + len < objectBytes.length &&
              objectBytes[i + 1 + len] >= 0x30 &&
              objectBytes[i + 1 + len] <= 0x37) {
            oct = (oct << 3) + (objectBytes[i + 1 + len] - 0x30);
            len++;
          }
          out.add(oct & 0xFF);
          i += 1 + len;
        } else {
          out.add(n);
          i += 2;
        }
        continue;
      }
      if (c == 0x28) {
        depth++;
        out.add(c);
        i++;
        continue;
      }
      if (c == 0x29) {
        depth--;
        if (depth == 0) break;
        out.add(c);
        i++;
        continue;
      }
      out.add(c);
      i++;
    }
    return Uint8List.fromList(out);
  }

  Uint8List? _extractHexString(Uint8List objectBytes, String key) {
    final latin = latin1.decode(objectBytes, allowInvalid: true);
    final match = RegExp('$key\\s*<([0-9A-Fa-f\\s]+)>').firstMatch(latin);
    if (match == null) return null;
    return Uint8List.fromList(_hexToBytes(match.group(1)!.replaceAll(RegExp(r'\s+'), '')));
  }

  List<int> _hexToBytes(String hex) {
    final cleaned = hex.replaceAll(RegExp(r'[^0-9A-Fa-f]'), '');
    final out = <int>[];
    for (var i = 0; i + 1 < cleaned.length; i += 2) {
      out.add(int.parse(cleaned.substring(i, i + 2), radix: 16));
    }
    return out;
  }

  Uint8List _computeFileKey({
    required String password,
    required Uint8List oEntry,
    required int permissions,
    required Uint8List documentId,
    required int revision,
    required int keyLengthBytes,
  }) {
    final passBytes = Uint8List(32);
    final rawPass = utf8.encode(password);
    final copyLen = rawPass.length > 32 ? 32 : rawPass.length;
    passBytes.setRange(0, copyLen, rawPass);
    if (copyLen < 32) {
      passBytes.setRange(copyLen, 32, _padding);
    }

    final step1 = md5.convert(passBytes).bytes;
    final builder = BytesBuilder();
    builder.add(step1);
    builder.add(oEntry);
    builder.add([
      permissions & 0xFF,
      (permissions >> 8) & 0xFF,
      (permissions >> 16) & 0xFF,
      (permissions >> 24) & 0xFF,
    ]);
    builder.add(documentId);
    var hash = md5.convert(builder.toBytes()).bytes;
    if (revision >= 3) {
      for (var i = 0; i < 50; i++) {
        hash = md5.convert(hash.sublist(0, keyLengthBytes)).bytes;
      }
    }
    return Uint8List.fromList(hash.sublist(0, keyLengthBytes));
  }

  Uint8List _objectKey(Uint8List fileKey, int objectNumber, int generation, int keyLengthBytes) {
    final builder = BytesBuilder();
    builder.add(fileKey);
    builder.add([
      objectNumber & 0xFF,
      (objectNumber >> 8) & 0xFF,
      (objectNumber >> 16) & 0xFF,
      generation & 0xFF,
      (generation >> 8) & 0xFF,
    ]);
    final hash = md5.convert(builder.toBytes()).bytes;
    final len = (keyLengthBytes + 5).clamp(0, 16);
    return Uint8List.fromList(hash.sublist(0, len));
  }

  Uint8List _decryptAllStreams(
    Uint8List pdfBytes,
    Uint8List fileKey,
    int keyLengthBytes,
  ) {
    final output = Uint8List.fromList(pdfBytes);
    final objHeader = RegExp(r'(\d+)\s+(\d+)\s+obj');
    final latin = latin1.decode(pdfBytes, allowInvalid: true);

    for (final match in objHeader.allMatches(latin)) {
      final objNum = int.parse(match.group(1)!);
      final gen = int.parse(match.group(2)!);
      final objStart = match.start;
      final endObj = latin.indexOf('endobj', objStart);
      if (endObj < 0) continue;
      final objSlice = latin.substring(objStart, endObj);
      if (!objSlice.contains('stream')) continue;

      // Skip the Encrypt dictionary itself.
      if (objSlice.contains('/Filter /Standard') ||
          objSlice.contains('/Filter/Standard')) {
        continue;
      }

      final streamKeyword = _indexOfBytes(
        pdfBytes,
        ascii.encode('stream'),
        objStart,
      );
      if (streamKeyword < 0 || streamKeyword > endObj) continue;
      var dataStart = streamKeyword + 6;
      if (dataStart < pdfBytes.length && pdfBytes[dataStart] == 0x0D) dataStart++;
      if (dataStart < pdfBytes.length && pdfBytes[dataStart] == 0x0A) dataStart++;
      final endStream = _indexOfAscii(pdfBytes, 'endstream', dataStart);
      if (endStream < 0 || endStream > endObj + 32) continue;

      final cipher = Uint8List.sublistView(pdfBytes, dataStart, endStream);
      if (cipher.isEmpty) continue;
      final key = _objectKey(fileKey, objNum, gen, keyLengthBytes);
      final plain = _rc4(key, cipher);
      output.setRange(dataStart, endStream, plain);
    }
    return output;
  }

  Uint8List _rc4(Uint8List key, Uint8List data) {
    final s = List<int>.generate(256, (i) => i);
    var j = 0;
    for (var i = 0; i < 256; i++) {
      j = (j + s[i] + key[i % key.length]) & 0xFF;
      final tmp = s[i];
      s[i] = s[j];
      s[j] = tmp;
    }
    final out = Uint8List(data.length);
    var x = 0;
    var y = 0;
    for (var n = 0; n < data.length; n++) {
      x = (x + 1) & 0xFF;
      y = (y + s[x]) & 0xFF;
      final tmp = s[x];
      s[x] = s[y];
      s[y] = tmp;
      out[n] = data[n] ^ s[(s[x] + s[y]) & 0xFF];
    }
    return out;
  }

  int _indexOfAscii(Uint8List data, String needle, int start) =>
      _indexOfBytes(data, ascii.encode(needle), start);

  int _indexOfBytes(Uint8List data, List<int> needle, int start) {
    if (needle.isEmpty || start >= data.length) return -1;
    outer:
    for (var i = start; i <= data.length - needle.length; i++) {
      for (var j = 0; j < needle.length; j++) {
        if (data[i + j] != needle[j]) continue outer;
      }
      return i;
    }
    return -1;
  }
}

class _EncryptInfo {
  const _EncryptInfo({
    required this.oEntry,
    required this.documentId,
    required this.permissions,
    required this.revision,
    required this.version,
    required this.keyLengthBytes,
  });

  final Uint8List oEntry;
  final Uint8List documentId;
  final int permissions;
  final int revision;
  final int version;
  final int keyLengthBytes;
}
