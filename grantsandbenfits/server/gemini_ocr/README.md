# Gemini OCR proxy (trusted server)

This proxy keeps `GEMINI_API_KEY` off the Flutter client while improving OCR accuracy.

## Setup

```powershell
cd server\gemini_ocr
Copy-Item .env.example .env
# Edit .env and set GEMINI_API_KEY to a Google AI Studio key (starts with AIza...)
# Create one at: https://aistudio.google.com/apikey
dart pub get
dart run bin/server.dart
```

### If you see POST /v1/ocr/refine → 502
That means Gemini rejected the request. Common causes:
1. Wrong key type (must be Google AI Studio `AIza...`, not a Firebase/other `AQ.` key)
2. Model not available for your key — set `GEMINI_MODEL=gemini-1.5-flash` in `.env`
3. Generative Language API not enabled / quota exceeded

Check the proxy terminal for the logged Gemini status/body, then test:

```powershell
curl http://127.0.0.1:8787/health
curl -X POST http://127.0.0.1:8787/v1/ocr/refine -H "Content-Type: application/json" -d "{\"fileName\":\"demo.pdf\",\"documentType\":\"southAfricanId\",\"mlKitText\":\"SOUTH AFRICAN POLICE SERVICE CLIENT SERVICE CENTRE EVATON\"}"
```

## Point the Flutter app at the proxy

In `env/env.json` (never put the Gemini key here):

```json
"GEMINI_OCR_ENDPOINT": "http://10.0.2.2:8787"
```

- Android emulator: `http://10.0.2.2:8787`
- Physical phone on same Wi-Fi: `http://<your-pc-lan-ip>:8787`
- Windows desktop run: `http://127.0.0.1:8787`

Then run:

```powershell
flutter pub get
flutter run --dart-define-from-file=env/env.json
```

## Flow

1. ML Kit extracts draft text on-device
2. App POSTs draft text (+ optional image) to `/v1/ocr/refine`
3. Proxy calls Gemini and returns refined text
4. Local rules engine validates stamps/fields using the refined text
