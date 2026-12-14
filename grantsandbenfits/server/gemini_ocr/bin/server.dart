import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_router/shelf_router.dart';

/// Trusted OCR refine proxy.
///
/// Holds GEMINI_API_KEY in process env / local `.env` only. The Flutter client
/// must call this service and must never embed the Gemini key.
Future<void> main(List<String> args) async {
  final dotenv = await _loadDotEnv(File('.env'));
  final apiKey =
      (Platform.environment['GEMINI_API_KEY'] ?? dotenv['GEMINI_API_KEY'] ?? '')
          .trim();
  if (apiKey.isEmpty ||
      apiKey.contains('your_') ||
      apiKey == 'your_gemini_api_key_here') {
    stderr.writeln(
      'GEMINI_API_KEY is missing/placeholder. Copy .env.example to .env and set a real Google AI Studio key (AIza...).',
    );
    exitCode = 1;
    return;
  }

  if (!apiKey.startsWith('AIza')) {
    stderr.writeln(
      'WARNING: GEMINI_API_KEY does not look like a Google AI Studio key (expected AIza...).',
    );
  }

  final port =
      int.tryParse(
        Platform.environment['PORT'] ?? dotenv['PORT'] ?? '',
      ) ??
      8787;
  final model =
      (Platform.environment['GEMINI_MODEL'] ??
              dotenv['GEMINI_MODEL'] ??
              'gemini-1.5-flash')
          .trim();
  final enableVision =
      (Platform.environment['GEMINI_OCR_VISION'] ??
              dotenv['GEMINI_OCR_VISION'] ??
              'false')
          .trim()
          .toLowerCase() ==
      'true';
  final timeoutSeconds =
      int.tryParse(
        Platform.environment['GEMINI_TIMEOUT_SECONDS'] ??
            dotenv['GEMINI_TIMEOUT_SECONDS'] ??
            '',
      ) ??
      15;

  final app = Router()
    ..get('/', (_) {
      return Response.ok(
        jsonEncode({
          'service': 'gemini-ocr-proxy',
          'health': '/health',
          'refine': 'POST /v1/ocr/refine',
          'model': model,
          'vision': enableVision,
          'timeoutSeconds': timeoutSeconds,
        }),
        headers: {'content-type': 'application/json'},
      );
    })
    ..get(
      '/health',
      (_) => Response.ok(
        jsonEncode({
          'ok': true,
          'model': model,
          'vision': enableVision,
          'timeoutSeconds': timeoutSeconds,
        }),
        headers: {'content-type': 'application/json'},
      ),
    )
    ..post('/v1/ocr/refine', (Request request) async {
      return _refine(
        request,
        apiKey: apiKey,
        model: model,
        enableVision: enableVision,
        timeout: Duration(seconds: timeoutSeconds),
      );
    });

  final handler = const Pipeline()
      .addMiddleware(logRequests())
      .addMiddleware(_cors())
      .addHandler(app.call);

  final server = await shelf_io.serve(handler, InternetAddress.anyIPv4, port);
  stdout.writeln(
    'Gemini OCR proxy listening on http://0.0.0.0:${server.port}',
  );
  stdout.writeln(
    'Model: $model | vision=$enableVision | timeout=${timeoutSeconds}s',
  );
  stdout.writeln(
    'Flutter: set GEMINI_OCR_ENDPOINT to http://10.0.2.2:$port (Android emulator) '
    'or http://<your-lan-ip>:$port (physical device).',
  );
}

Middleware _cors() {
  const headers = {
    'Access-Control-Allow-Origin': '*',
    'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
    'Access-Control-Allow-Headers': 'Origin, Content-Type',
  };
  return (inner) {
    return (request) async {
      if (request.method == 'OPTIONS') {
        return Response.ok('', headers: headers);
      }
      final response = await inner(request);
      return response.change(headers: {...response.headers, ...headers});
    };
  };
}

Future<Response> _refine(
  Request request, {
  required String apiKey,
  required String model,
  required bool enableVision,
  required Duration timeout,
}) async {
  String clippedText = '';
  try {
    final raw = await request.readAsString();
    if (raw.isEmpty) {
      return _jsonError(400, 'Request body is required.');
    }
    final body = jsonDecode(raw);
    if (body is! Map) {
      return _jsonError(400, 'JSON object required.');
    }

    final fileName = '${body['fileName'] ?? 'document'}';
    final documentType = '${body['documentType'] ?? 'unknown'}';
    final mlKitText = '${body['mlKitText'] ?? ''}';
    final imageBase64 = '${body['imageBase64'] ?? ''}';
    final mimeType = '${body['mimeType'] ?? 'image/jpeg'}';

    if (mlKitText.trim().isEmpty && imageBase64.trim().isEmpty) {
      return _jsonError(
        400,
        'Provide mlKitText and/or imageBase64 for refinement.',
      );
    }

    clippedText = mlKitText.length > 8000
        ? mlKitText.substring(0, 8000)
        : mlKitText;
    final clippedImage = (!enableVision || imageBase64.length > 600_000)
        ? ''
        : imageBase64;

    final prompt =
        'You are an OCR accuracy assistant for South African grants/bursary documents.\n'
        'Improve and normalize the extracted text from a scanned document.\n'
        'Preserve stamp wording exactly when present (e.g. SOUTH AFRICAN POLICE SERVICE, '
        'CLIENT SERVICE CENTRE, station names, FORCE NUMBER).\n'
        'Preserve labeled form fields and values (Full Name, ID Number, Residential Address, '
        'Postal Address, Signature, Date).\n'
        'Return ONLY plain readable text that a rules engine can search. No markdown.\n'
        'Document type: $documentType\n'
        'File name: $fileName\n'
        'ML Kit draft text:\n$clippedText';

    final modelsToTry = <String>[
      if (model.isNotEmpty) model,
      if (model != 'gemini-1.5-flash') 'gemini-1.5-flash',
      if (model != 'gemini-2.0-flash') 'gemini-2.0-flash',
    ];

    Object? lastError;
    for (final candidate in modelsToTry) {
      final textOnly = await _callGemini(
        apiKey: apiKey,
        model: candidate,
        parts: [
          {'text': prompt},
        ],
        timeout: timeout,
      );

      if (textOnly == null) {
        lastError = {
          'model': candidate,
          'mode': 'text-only',
          'error': 'timeout after ${timeout.inSeconds}s',
        };
        stderr.writeln(
          'Gemini timeout model=$candidate mode=text-only after ${timeout.inSeconds}s',
        );
        continue;
      }

      if (textOnly.statusCode < 400) {
        final refined = _extractGeminiText(jsonDecode(textOnly.body)).trim();
        if (refined.isNotEmpty) {
          stdout.writeln('Gemini OK with model=$candidate (text-only)');
          return Response.ok(
            jsonEncode({
              'refinedText': refined,
              'confidence': 0.9,
              'source': 'gemini',
              'model': candidate,
              'notes': 'Gemini refined OCR text (text-only).',
            }),
            headers: {'content-type': 'application/json'},
          );
        }
        lastError = {
          'model': candidate,
          'mode': 'text-only',
          'error': 'empty response',
        };
      } else {
        lastError = {
          'model': candidate,
          'mode': 'text-only',
          'status': textOnly.statusCode,
          'body': _clip(textOnly.body),
        };
        stderr.writeln(
          'Gemini text-only failed model=$candidate status=${textOnly.statusCode} body=${_clip(textOnly.body)}',
        );
        if (textOnly.statusCode == 400 ||
            textOnly.statusCode == 401 ||
            textOnly.statusCode == 403) {
          break;
        }
      }

      if (clippedImage.isEmpty) continue;

      final withImage = await _callGemini(
        apiKey: apiKey,
        model: candidate,
        parts: [
          {'text': prompt},
          {
            'inline_data': {'mime_type': mimeType, 'data': clippedImage},
          },
        ],
        timeout: timeout,
      );
      if (withImage == null) {
        lastError = {
          'model': candidate,
          'mode': 'vision',
          'error': 'timeout after ${timeout.inSeconds}s',
        };
        stderr.writeln(
          'Gemini timeout model=$candidate mode=vision after ${timeout.inSeconds}s',
        );
        continue;
      }
      if (withImage.statusCode < 400) {
        final refined = _extractGeminiText(jsonDecode(withImage.body)).trim();
        if (refined.isNotEmpty) {
          stdout.writeln('Gemini OK with model=$candidate (vision)');
          return Response.ok(
            jsonEncode({
              'refinedText': refined,
              'confidence': 0.93,
              'source': 'gemini',
              'model': candidate,
              'notes': 'Gemini refined OCR text (vision).',
            }),
            headers: {'content-type': 'application/json'},
          );
        }
      } else {
        lastError = {
          'model': candidate,
          'mode': 'vision',
          'status': withImage.statusCode,
          'body': _clip(withImage.body),
        };
        stderr.writeln(
          'Gemini vision failed model=$candidate status=${withImage.statusCode} body=${_clip(withImage.body)}',
        );
      }
    }

    return _mlKitFallback(
      clippedText,
      note:
          'Gemini timed out or failed; kept ML Kit draft so scanning can continue.',
      geminiError: lastError,
    );
  } on TimeoutException catch (error) {
    stderr.writeln('Proxy timeout: $error');
    return _mlKitFallback(
      clippedText,
      note: 'Gemini timed out; kept ML Kit draft.',
    );
  } catch (error, stack) {
    stderr.writeln('Proxy failure: $error\n$stack');
    if (clippedText.trim().isNotEmpty) {
      return _mlKitFallback(
        clippedText,
        note: 'Proxy error; kept ML Kit draft.',
        geminiError: '$error',
      );
    }
    return Response(
      500,
      body: jsonEncode({'error': 'Proxy failure: $error'}),
      headers: {'content-type': 'application/json'},
    );
  }
}

Response _mlKitFallback(
  String text, {
  required String note,
  Object? geminiError,
}) {
  if (text.trim().isEmpty) {
    return Response(
      502,
      body: jsonEncode({
        'error': note,
        'geminiError': geminiError,
      }),
      headers: {'content-type': 'application/json'},
    );
  }
  return Response.ok(
    jsonEncode({
      'refinedText': text,
      'confidence': 0.55,
      'source': 'mlkit-fallback',
      'notes': note,
      if (geminiError != null) 'geminiError': geminiError,
    }),
    headers: {'content-type': 'application/json'},
  );
}

Future<http.Response?> _callGemini({
  required String apiKey,
  required String model,
  required List<Map<String, Object?>> parts,
  required Duration timeout,
}) async {
  final uri = Uri.parse(
    'https://generativelanguage.googleapis.com/v1beta/models/'
    '$model:generateContent?key=$apiKey',
  );
  try {
    return await http
        .post(
          uri,
          headers: {'content-type': 'application/json'},
          body: jsonEncode({
            'contents': [
              {'parts': parts},
            ],
            'generationConfig': {
              'temperature': 0.1,
              'maxOutputTokens': 1024,
            },
          }),
        )
        .timeout(timeout);
  } on TimeoutException {
    return null;
  } on SocketException catch (error) {
    stderr.writeln('Gemini socket error: $error');
    return null;
  } on http.ClientException catch (error) {
    stderr.writeln('Gemini client error: $error');
    return null;
  }
}

Response _jsonError(int status, String message) {
  return Response(
    status,
    body: jsonEncode({'error': message}),
    headers: {'content-type': 'application/json'},
  );
}

String _clip(String value, [int max = 600]) {
  final compact = value.replaceAll('\n', ' ');
  return compact.length <= max ? compact : compact.substring(0, max);
}

String _extractGeminiText(Object? decoded) {
  if (decoded is! Map) return '';
  final candidates = decoded['candidates'];
  if (candidates is! List || candidates.isEmpty) return '';
  final first = candidates.first;
  if (first is! Map) return '';
  final content = first['content'];
  if (content is! Map) return '';
  final parts = content['parts'];
  if (parts is! List) return '';
  final buffer = StringBuffer();
  for (final part in parts) {
    if (part is Map && part['text'] is String) {
      buffer.writeln(part['text']);
    }
  }
  return buffer.toString();
}

Future<Map<String, String>> _loadDotEnv(File file) async {
  if (!await file.exists()) return {};
  final values = <String, String>{};
  for (final line in await file.readAsLines()) {
    final trimmed = line.trim();
    if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
    final index = trimmed.indexOf('=');
    if (index <= 0) continue;
    final key = trimmed.substring(0, index).trim();
    var value = trimmed.substring(index + 1).trim();
    if ((value.startsWith('"') && value.endsWith('"')) ||
        (value.startsWith("'") && value.endsWith("'"))) {
      value = value.substring(1, value.length - 1);
    }
    values[key] = value;
  }
  return values;
}
