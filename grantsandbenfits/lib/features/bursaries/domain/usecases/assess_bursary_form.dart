import 'package:equatable/equatable.dart';
import 'package:grantsandbenfits/features/bursaries/domain/entities/bursary_program.dart';
import 'package:grantsandbenfits/features/documents/domain/entities/document_type.dart';
import 'package:grantsandbenfits/features/documents/domain/entities/document_verification_result.dart';
import 'package:grantsandbenfits/features/profile/domain/entities/user_profile.dart';

enum BursaryFormCheckStatus { passed, failed, warning }

class BursaryFormCheck extends Equatable {
  const BursaryFormCheck({
    required this.ruleCode,
    required this.title,
    required this.status,
    required this.detail,
  });

  final String ruleCode;
  final String title;
  final BursaryFormCheckStatus status;
  final String detail;

  bool get passed => status == BursaryFormCheckStatus.passed;

  @override
  List<Object?> get props => [ruleCode, title, status, detail];
}

class BursaryFormAssessment extends Equatable {
  const BursaryFormAssessment({
    required this.bursaryId,
    required this.bursaryName,
    required this.isReadyToSubmit,
    required this.confidence,
    required this.summary,
    required this.checks,
    required this.missingFields,
    required this.missingDocuments,
    required this.actionGuidance,
  });

  final String bursaryId;
  final String bursaryName;
  final bool isReadyToSubmit;
  final double confidence;
  final String summary;
  final List<BursaryFormCheck> checks;
  final List<String> missingFields;
  final List<DocumentType> missingDocuments;
  final String actionGuidance;

  @override
  List<Object?> get props => [
    bursaryId,
    bursaryName,
    isReadyToSubmit,
    confidence,
    summary,
    checks,
    missingFields,
    missingDocuments,
    actionGuidance,
  ];
}

/// Local AI assessor that checks whether a bursary application pack is complete
/// before submission (profile fields + required approved documents).
class AssessBursaryForm {
  const AssessBursaryForm();

  BursaryFormAssessment call({
    required BursaryProgram bursary,
    required UserProfile? profile,
    required List<DocumentVerificationResult> approvedDocuments,
  }) {
    final missingFields = <String>[];
    final checks = <BursaryFormCheck>[];

    if (profile == null) {
      missingFields.addAll([
        'Full name',
        'South African ID',
        'Street address',
        'City',
        'Province',
        'Postal code',
        'Annual household income',
      ]);
      checks.add(
        const BursaryFormCheck(
          ruleCode: 'FORM-01',
          title: 'Applicant profile completed',
          status: BursaryFormCheckStatus.failed,
          detail:
              'No saved applicant profile was found. Complete all profile fields first.',
        ),
      );
    } else {
      void requireField(String label, String value) {
        if (value.trim().isEmpty) missingFields.add(label);
      }

      requireField('Full name', profile.fullName);
      requireField('South African ID', profile.idNumber);
      requireField('Street address', profile.streetAddress);
      requireField('City', profile.city);
      requireField('Province', profile.province);
      requireField('Postal code', profile.postalCode);

      if (profile.idNumber.trim().length != 13) {
        missingFields.add('Valid 13-digit South African ID');
      }
      if (profile.annualHouseholdIncome < 0) {
        missingFields.add('Annual household income');
      }

      checks.add(
        BursaryFormCheck(
          ruleCode: 'FORM-01',
          title: 'Applicant profile completed',
          status: missingFields.isEmpty
              ? BursaryFormCheckStatus.passed
              : BursaryFormCheckStatus.failed,
          detail: missingFields.isEmpty
              ? 'All required profile fields are filled (${profile.fullName}, ${profile.maskedIdNumber}).'
              : 'Missing or incomplete: ${missingFields.join(', ')}.',
        ),
      );

      checks.add(
        BursaryFormCheck(
          ruleCode: 'FORM-02',
          title: 'NSFAS household income declared',
          status: profile.annualHouseholdIncome >= 0
              ? BursaryFormCheckStatus.passed
              : BursaryFormCheckStatus.failed,
          detail:
              'Declared R${profile.annualHouseholdIncome}/year. '
              'Disability: ${profile.hasDisability ? "Yes (R600,000 threshold)" : "No (R350,000 threshold)"}.',
        ),
      );
    }

    final approvedTypes = {
      for (final doc in approvedDocuments) doc.documentType,
    };
    final missingDocuments = bursary.requiredDocuments
        .where((type) => !approvedTypes.contains(type))
        .toList();

    checks.add(
      BursaryFormCheck(
        ruleCode: 'FORM-03',
        title: 'Required certified documents attached',
        status: missingDocuments.isEmpty
            ? BursaryFormCheckStatus.passed
            : BursaryFormCheckStatus.failed,
        detail: missingDocuments.isEmpty
            ? 'All ${bursary.requiredDocuments.length} required document type(s) are approved and ready to attach.'
            : 'Still missing approved: ${missingDocuments.map((d) => d.label).join(', ')}. Re-upload if AI flagged stamp expiry or incomplete fields.',
      ),
    );

    final staleDocs = approvedDocuments
        .where(
          (doc) =>
              bursary.requiredDocuments.contains(doc.documentType) &&
              doc.verdict != VerificationVerdict.authentic,
        )
        .toList();
    // approvedDocuments should already be authentic, but guard anyway
    checks.add(
      BursaryFormCheck(
        ruleCode: 'FORM-04',
        title: 'Attached documents still valid',
        status: staleDocs.isEmpty
            ? BursaryFormCheckStatus.passed
            : BursaryFormCheckStatus.warning,
        detail: staleDocs.isEmpty
            ? 'Attached documents passed AI authenticity checks.'
            : 'Some attached documents need re-upload: ${staleDocs.map((d) => d.fileName).join(', ')}.',
      ),
    );

    final failed = checks.where((c) => !c.passed).length;
    final isReady = failed == 0 && profile != null && missingDocuments.isEmpty;
    final confidence = isReady
        ? 0.96
        : (0.35 + (0.15 * (checks.length - failed))).clamp(0.35, 0.85);

    final summary = isReady
        ? 'AI assessment: ${bursary.name} application pack is complete and ready to submit.'
        : 'AI assessment: ${bursary.name} is incomplete. Fix the flagged items before submitting.';

    final actionGuidance = isReady
        ? 'You can submit this application for official review.'
        : [
            if (missingFields.isNotEmpty)
              'Complete missing profile fields: ${missingFields.join(', ')}.',
            if (missingDocuments.isNotEmpty)
              'Upload and validate: ${missingDocuments.map((d) => d.label).join(', ')}. If a stamp expired or fields were incomplete, use Re-upload Document.',
          ].join(' ');

    return BursaryFormAssessment(
      bursaryId: bursary.id,
      bursaryName: bursary.name,
      isReadyToSubmit: isReady,
      confidence: confidence.toDouble(),
      summary: summary,
      checks: checks,
      missingFields: missingFields,
      missingDocuments: missingDocuments,
      actionGuidance: actionGuidance,
    );
  }
}
