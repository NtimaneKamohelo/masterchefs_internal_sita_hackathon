import 'package:flutter_test/flutter_test.dart';
import 'package:grantsandbenfits/features/bursaries/domain/entities/bursary_program.dart';
import 'package:grantsandbenfits/features/bursaries/domain/usecases/assess_bursary_form.dart';
import 'package:grantsandbenfits/features/documents/domain/entities/document_type.dart';
import 'package:grantsandbenfits/features/documents/domain/entities/document_verification_result.dart';
import 'package:grantsandbenfits/features/profile/domain/entities/user_profile.dart';

void main() {
  const assess = AssessBursaryForm();
  const bursary = BursaryProgram(
    id: 'nsfas-2026',
    name: 'NSFAS Bursary Scheme',
    provider: 'NSFAS',
    summary: 'Test',
    coverage: 'Tuition',
    closingDate: '15 February 2027',
    requiredDocuments: [
      DocumentType.southAfricanId,
      DocumentType.proofOfResidence,
    ],
    eligibilityRules: ['Income threshold'],
  );

  test('flags incomplete profile and missing documents', () {
    final result = assess(
      bursary: bursary,
      profile: null,
      approvedDocuments: const [],
    );

    expect(result.isReadyToSubmit, isFalse);
    expect(result.missingFields, isNotEmpty);
    expect(result.missingDocuments, contains(DocumentType.southAfricanId));
    expect(result.checks.any((c) => !c.passed), isTrue);
  });

  test('passes when profile and required approved documents are present', () {
    final profile = UserProfile(
      userId: 'u1',
      fullName: 'Ada Lovelace',
      idNumber: '9901015009087',
      streetAddress: '1 Main Road',
      city: 'Pretoria',
      province: 'Gauteng',
      postalCode: '0001',
      annualHouseholdIncome: 280000,
    );
    final docs = [
      DocumentVerificationResult(
        id: 'd1',
        fileName: 'id.pdf',
        documentType: DocumentType.southAfricanId,
        verdict: VerificationVerdict.authentic,
        authority: CertifyingAuthority.saps,
        confidence: 0.95,
        scannedAt: DateTime.utc(2026, 12, 1),
        checks: const [],
        extractedSummary: const {},
        explanation: 'ok',
        popiaRedacted: true,
      ),
      DocumentVerificationResult(
        id: 'd2',
        fileName: 'poa.pdf',
        documentType: DocumentType.proofOfResidence,
        verdict: VerificationVerdict.authentic,
        authority: CertifyingAuthority.saBank,
        confidence: 0.95,
        scannedAt: DateTime.utc(2026, 12, 1),
        checks: const [],
        extractedSummary: const {},
        explanation: 'ok',
        popiaRedacted: true,
      ),
    ];

    final result = assess(
      bursary: bursary,
      profile: profile,
      approvedDocuments: docs,
    );

    expect(result.isReadyToSubmit, isTrue);
    expect(result.missingFields, isEmpty);
    expect(result.missingDocuments, isEmpty);
  });
}
