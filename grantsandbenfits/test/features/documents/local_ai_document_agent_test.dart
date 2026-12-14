import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:grantsandbenfits/features/documents/data/datasources/local_ai_document_agent_data_source.dart';
import 'package:grantsandbenfits/features/documents/domain/entities/document_type.dart';
import 'package:grantsandbenfits/features/documents/domain/entities/document_verification_result.dart';
import 'package:grantsandbenfits/features/documents/domain/entities/uploaded_document.dart';

void main() {
  final fixedNow = DateTime.utc(2026, 11, 27);
  final agent = LocalAiDocumentAgentDataSource(
    simulatedLatency: Duration.zero,
    clock: () => fixedNow,
  );

  Uint8List pdfBytes(String text) =>
      Uint8List.fromList(utf8.encode('%PDF-1.4\n$text'));

  test('marks SAPS-certified document within 90 days as authentic and masks ID', () async {
    final bytes = pdfBytes(
      'SOUTH AFRICAN POLICE SERVICE SAPS CERTIFIED 2026-11-10 ID 9901015009087',
    );
    final result = await agent.analyze(
      UploadedDocument(
        fileName: 'id_saps.pdf',
        sizeBytes: bytes.length,
        type: DocumentType.southAfricanId,
        bytes: bytes,
      ),
    );

    expect(result.verdict, VerificationVerdict.authentic);
    expect(result.authority, CertifyingAuthority.saps);
    expect(result.popiaRedacted, isTrue);
    expect(
      result.extractedSummary['ID reference (POPIA masked)'],
      '990101•••••87',
    );
  });

  test('marks Post Office-certified document as authentic', () async {
    final bytes = pdfBytes(
      'SOUTH AFRICAN POST OFFICE SAPO CERTIFIED 2026-11-20',
    );
    final result = await agent.analyze(
      UploadedDocument(
        fileName: 'payslip_post_office.pdf',
        sizeBytes: bytes.length,
        type: DocumentType.payslip,
        bytes: bytes,
      ),
    );

    expect(result.verdict, VerificationVerdict.authentic);
    expect(result.authority, CertifyingAuthority.postOffice);
  });

  test('flags uncertified document as not authentic', () async {
    final bytes = pdfBytes('ACADEMIC TRANSCRIPT NO STAMP');
    final result = await agent.analyze(
      UploadedDocument(
        fileName: 'transcript.pdf',
        sizeBytes: bytes.length,
        type: DocumentType.academicTranscript,
        bytes: bytes,
      ),
    );

    expect(result.verdict, VerificationVerdict.notAuthentic);
    expect(result.authority, CertifyingAuthority.none);
  });

  test('flags expired SAPS certification as needs review', () async {
    final bytes = pdfBytes('SAPS CERTIFIED 2026-01-01');
    final result = await agent.analyze(
      UploadedDocument(
        fileName: 'old_saps.pdf',
        sizeBytes: bytes.length,
        type: DocumentType.proofOfResidence,
        bytes: bytes,
      ),
    );

    expect(result.verdict, VerificationVerdict.needsReview);
    expect(result.authority, CertifyingAuthority.saps);
  });

  test('flags invalid file header bytes as not authentic', () async {
    final badBytes = Uint8List.fromList(utf8.encode('NOT_A_REAL_PDF SAPS'));
    final result = await agent.analyze(
      UploadedDocument(
        fileName: 'fake.pdf',
        sizeBytes: badBytes.length,
        type: DocumentType.southAfricanId,
        bytes: badBytes,
      ),
    );

    expect(result.verdict, VerificationVerdict.notAuthentic);
  });

  test('detects Evaton SAPS Client Service Centre stamp with spaced date and bilingual block', () async {
    final bytes = pdfBytes('''
SOUTH AFRICAN POLICE SERVICE
CLIENT SERVICE CENTRE
2023 -01- 0 3
EVATON
SOUTH AFRICAN POLICE SERVICE
EK SERTIFISEER DAT HIERDIE DOKUMENT
I CERTIFY THAT THIS DOCUMENT IS A TRUE REPRODUCTION (COPY) OF THE ORIGINAL DOCUMENT
HANDTEKENING / SIGNATURE
MAGS NOMMER / FORCE NUMBER 70133581
Department of Home Affairs Identification Act, Act 68 of 1997
''');
    final result = await agent.analyze(
      UploadedDocument(
        fileName: 'ID Jan 03 2023 (1).pdf',
        sizeBytes: bytes.length,
        type: DocumentType.southAfricanId,
        bytes: bytes,
      ),
    );

    expect(result.authority, CertifyingAuthority.saps);
    expect(result.extractedSummary['SAPS Station'], 'EVATON');
    expect(result.extractedSummary['Certification date'], '2023-01-03');
    // Certified in 2023 relative to 2026-11-27 -> detected SAPS stamp, flagged for 90-day expiry review
    expect(result.verdict, VerificationVerdict.needsReview);
  });

  test('validates Capitec Bank Proof of Address with Residential and Postal Address without certification', () async {
    final bytes = pdfBytes('''
Proof of Account Details
Capitec Bank
06/10/2026
Branch: 470010
Residential Address: 2741 3 Wright Road Evaton Evaton 1984
Postal Address: 2741 3 Wright Road Evaton Evaton 1984
''');
    final result = await agent.analyze(
      UploadedDocument(
        fileName: 'POA.pdf',
        sizeBytes: bytes.length,
        type: DocumentType.proofOfResidence,
        bytes: bytes,
      ),
    );

    expect(result.verdict, VerificationVerdict.authentic);
    expect(result.authority, CertifyingAuthority.saBank);
    expect(result.extractedSummary['Issuing institution'], 'Capitec Bank');
    expect(result.extractedSummary['Certification required'], 'No (Bank Proof of Address)');
  });

  test('validates Academic Transcript with major SA university name and official stamp', () async {
    final bytes = pdfBytes('''
University of the Witwatersrand
Official Academic Transcript
Registrar Official Stamp
2026-11-10
''');
    final result = await agent.analyze(
      UploadedDocument(
        fileName: 'wits_transcript.pdf',
        sizeBytes: bytes.length,
        type: DocumentType.academicTranscript,
        bytes: bytes,
      ),
    );

    expect(result.verdict, VerificationVerdict.authentic);
    expect(result.authority, CertifyingAuthority.saUniversity);
    expect(result.extractedSummary['University'], 'University of the Witwatersrand (Wits)');
  });

  test('validates a completed NSFAS bursary application form without certification', () async {
    final bytes = pdfBytes('''
NSFAS Bursary Application Form
Full Name: Thabo Mokoena
ID Number: 9901015009087
Residential Address: 459 Tsitsa Street Pretoria 0048
Email: thabo@example.com
Phone: 0821234567
Applicant Signature: signed by applicant
Date: 2026-12-10
''');
    final result = await agent.analyze(
      UploadedDocument(
        fileName: 'nsfas_application_form.pdf',
        sizeBytes: bytes.length,
        type: DocumentType.applicationForm,
        bytes: bytes,
      ),
    );

    expect(result.verdict, VerificationVerdict.authentic);
    expect(result.authority, CertifyingAuthority.applicationForm);
    expect(result.extractedSummary['Form scheme'], 'NSFAS');
    expect(result.extractedSummary['Certification required'], 'No (Application Form)');
  });

  test('flags incomplete bursary application form for re-upload', () async {
    final bytes = pdfBytes('''
SITA Bursary Application Form
Full Name: 
ID Number: 
Residential Address: 
Signature: ____
Date: ____
''');
    final result = await agent.analyze(
      UploadedDocument(
        fileName: 'incomplete_bursary_form.pdf',
        sizeBytes: bytes.length,
        type: DocumentType.applicationForm,
        bytes: bytes,
      ),
    );

    expect(result.verdict, VerificationVerdict.needsReview);
    expect(result.authority, CertifyingAuthority.applicationForm);
    expect(result.checks.any((c) => c.ruleCode == 'FORM-DOC-02' && !c.passed), isTrue);
  });
}
