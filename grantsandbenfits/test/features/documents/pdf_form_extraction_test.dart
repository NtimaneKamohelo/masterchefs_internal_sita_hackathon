import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:grantsandbenfits/features/documents/data/datasources/local_ai_document_agent_data_source.dart';
import 'package:grantsandbenfits/features/documents/data/services/document_ocr_service.dart';
import 'package:grantsandbenfits/features/documents/data/services/pdf_text_extractor.dart';
import 'package:grantsandbenfits/features/documents/domain/entities/document_type.dart';
import 'package:grantsandbenfits/features/documents/domain/entities/document_verification_result.dart';
import 'package:grantsandbenfits/features/documents/domain/entities/uploaded_document.dart';

void main() {
  final fixedNow = DateTime.utc(2026, 12, 14);

  test('PdfTextExtractor recovers Tj fills from FlateDecode streams', () {
    final bytes = File('test/fixtures/sita_bursary_form_filled.pdf').readAsBytesSync();
    final text = const PdfTextExtractor().extract(Uint8List.fromList(bytes));

    expect(text.toLowerCase(), contains('bursary application form'));
    expect(text, contains('muhluri'));
    expect(text, contains('rikhotso'));
    expect(text, contains('0112215359087'));
    expect(text, contains('muhluri.rikhotso@sita.co.za'));
    expect(text, contains('0781646509'));
    expect(text.toLowerCase(), contains('centurion'));
  });

  test('agent validates digitally filled SITA bursary PDF without ML Kit', () async {
    final bytes = File('test/fixtures/sita_bursary_form_filled.pdf').readAsBytesSync();
    final agent = LocalAiDocumentAgentDataSource(
      ocrService: MlKitDocumentOcrService(),
      simulatedLatency: Duration.zero,
      clock: () => fixedNow,
    );

    final result = await agent.analyze(
      UploadedDocument(
        fileName: 'Bursary application form - SITA Internal.pdf',
        sizeBytes: bytes.length,
        type: DocumentType.applicationForm,
        bytes: Uint8List.fromList(bytes),
      ),
    );

    expect(result.verdict, VerificationVerdict.authentic);
    expect(result.authority, CertifyingAuthority.applicationForm);
    expect(result.extractedSummary['Filled fields'], contains('Full name'));
    expect(result.extractedSummary['Filled fields'], contains('ID number'));
    expect(result.extractedSummary['Filled fields'], contains('Contact'));
    expect(result.extractedSummary['ID reference (POPIA masked)'], '011221•••••87');
  });

  test('extracts filled answers from real SITA Internal bursary PDF when present', () async {
    final realPath =
        r'C:\Users\muhluriR\Downloads\Bursary application form - SITA Internal.pdf';
    final file = File(realPath);
    if (!file.existsSync()) {
      // Skip on machines without the user-provided sample.
      return;
    }

    final bytes = await file.readAsBytes();
    final text = const PdfTextExtractor().extract(Uint8List.fromList(bytes));
    expect(text, contains('0112215359087'));
    expect(text.toLowerCase(), contains('muhluri'));
    expect(text.toLowerCase(), contains('sita.co.za'));

    final agent = LocalAiDocumentAgentDataSource(
      ocrService: MlKitDocumentOcrService(),
      simulatedLatency: Duration.zero,
      clock: () => fixedNow,
    );
    final result = await agent.analyze(
      UploadedDocument(
        fileName: 'Bursary application form - SITA Internal.pdf',
        sizeBytes: bytes.length,
        type: DocumentType.applicationForm,
        bytes: Uint8List.fromList(bytes),
      ),
    );

    expect(result.checks.any((c) => c.ruleCode == 'FORM-DOC-01' && c.passed), isTrue);
    expect(result.checks.any((c) => c.ruleCode == 'FORM-DOC-02' && c.passed), isTrue);
    expect(result.checks.any((c) => c.ruleCode == 'FORM-DOC-03' && c.passed), isTrue);
    expect(result.verdict, VerificationVerdict.authentic);
    expect(
      result.extractedSummary['Applicant name']?.toLowerCase(),
      anyOf(contains('muhluri'), contains('rikhotso')),
    );
  }, timeout: const Timeout(Duration(minutes: 2)));
}
