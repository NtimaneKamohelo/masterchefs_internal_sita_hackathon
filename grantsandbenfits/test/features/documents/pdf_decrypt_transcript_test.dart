import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:grantsandbenfits/features/documents/data/datasources/local_ai_document_agent_data_source.dart';
import 'package:grantsandbenfits/features/documents/data/services/document_ocr_service.dart';
import 'package:grantsandbenfits/features/documents/domain/entities/document_type.dart';
import 'package:grantsandbenfits/features/documents/domain/entities/document_verification_result.dart';
import 'package:grantsandbenfits/features/documents/domain/entities/uploaded_document.dart';

void main() {
  test('decrypts empty-password VUT transcript PDF and reads name/university/registrar', () async {
    final file = File(r'C:\Users\muhluriR\Desktop\w31pkg.pdf');
    if (!file.existsSync()) {
      // Optional: only runs on machines that have the sample transcript.
      return;
    }

    final bytes = await file.readAsBytes();
    final ocr = MlKitDocumentOcrService();
    final text = await ocr.extractText(
      UploadedDocument(
        fileName: 'w31pkg.pdf',
        sizeBytes: bytes.length,
        type: DocumentType.academicTranscript,
        bytes: Uint8List.fromList(bytes),
      ),
    );
    expect(text.toLowerCase(), contains('academic transcript'));
    expect(text.toLowerCase(), contains('vanderbijlpark'));
    expect(text.toUpperCase(), contains('RIKHOTSO'));
    expect(text.toLowerCase(), contains('university registrar'));

    final agent = LocalAiDocumentAgentDataSource(
      ocrService: ocr,
      simulatedLatency: Duration.zero,
      clock: () => DateTime.utc(2026, 12, 14),
    );
    final result = await agent.analyze(
      UploadedDocument(
        fileName: 'w31pkg.pdf',
        sizeBytes: bytes.length,
        type: DocumentType.academicTranscript,
        bytes: Uint8List.fromList(bytes),
      ),
    );

    expect(result.verdict, VerificationVerdict.authentic);
    expect(result.extractedSummary['University'], 'Vaal University of Technology (VUT)');
    expect(result.extractedSummary['Student name']?.toUpperCase(), contains('RIKHOTSO'));
    expect(result.checks.any((c) => c.ruleCode == 'ACAD-02' && c.passed), isTrue);
    expect(result.checks.any((c) => c.ruleCode == 'ACAD-03' && c.passed), isTrue);
    expect(result.checks.any((c) => c.ruleCode == 'ACAD-04' && c.passed), isTrue);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
