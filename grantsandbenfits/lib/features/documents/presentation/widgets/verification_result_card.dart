import 'package:flutter/material.dart';
import 'package:grantsandbenfits/core/theme/app_colors.dart';
import 'package:grantsandbenfits/features/documents/domain/entities/document_verification_result.dart';

class VerificationResultCard extends StatelessWidget {
  const VerificationResultCard({
    required this.result,
    this.onReupload,
    super.key,
  });

  final DocumentVerificationResult result;
  final VoidCallback? onReupload;

  @override
  Widget build(BuildContext context) {
    final (badgeBg, badgeFg, icon) = switch (result.verdict) {
      VerificationVerdict.authentic => (
        AppColors.successSurface,
        AppColors.forestDark,
        Icons.verified_outlined,
      ),
      VerificationVerdict.needsReview => (
        const Color(0xFFFFF7E8),
        const Color(0xFF7A5600),
        Icons.rate_review_outlined,
      ),
      VerificationVerdict.notAuthentic => (
        AppColors.dangerSurface,
        AppColors.danger,
        Icons.gpp_bad_outlined,
      ),
    };

    final confidencePct = (result.confidence * 100).round();

    return Card(
      elevation: 0,
      color: AppColors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AppColors.line),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: badgeBg,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(icon, size: 16, color: badgeFg),
                      const SizedBox(width: 6),
                      Text(
                        result.verdict.label,
                        style: TextStyle(
                          color: badgeFg,
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
                const Spacer(),
                Text(
                  '$confidencePct% confidence',
                  style: const TextStyle(
                    color: AppColors.muted,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              result.fileName,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
            ),
            const SizedBox(height: 4),
            Text(
              '${result.documentType.label} • ${result.authority.label}',
              style: const TextStyle(color: AppColors.muted),
            ),
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.sand,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'PAJA Plain-Language Explanation',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                      color: AppColors.ink,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    result.explanation,
                    style: const TextStyle(height: 1.4, color: AppColors.ink),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'AI Verification Checks',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            for (final check in result.checks)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      check.passed
                          ? Icons.check_circle_outline
                          : Icons.error_outline,
                      size: 18,
                      color: check.passed ? AppColors.forest : AppColors.danger,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${check.ruleCode}: ${check.title}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            check.detail,
                            style: const TextStyle(
                              color: AppColors.muted,
                              fontSize: 13,
                              height: 1.35,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            if (result.extractedSummary.isNotEmpty) ...[
              const Divider(height: 24),
              const Text(
                'Extracted Evidence (POPIA Minimised)',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              for (final entry in result.extractedSummary.entries)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 165,
                        child: Text(
                          entry.key,
                          style: const TextStyle(
                            color: AppColors.muted,
                            fontSize: 13,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          entry.value,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
            if (result.verdict != VerificationVerdict.authentic &&
                onReupload != null) ...[
              const SizedBox(height: 16),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.dangerSurface,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _reuploadGuidance(result),
                  style: const TextStyle(
                    color: AppColors.danger,
                    fontWeight: FontWeight.w600,
                    height: 1.35,
                    fontSize: 13,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.forestDark,
                    foregroundColor: AppColors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: onReupload,
                  icon: const Icon(Icons.upload_file_outlined),
                  label: Text(
                    'Re-upload ${result.documentType.label}',
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  static String _reuploadGuidance(DocumentVerificationResult result) {
    final failed = result.checks.where((c) => !c.passed).toList();
    if (failed.any((c) => c.ruleCode == 'CERT-02')) {
      return 'Action needed: the certification stamp has expired (older than 90 days). Re-upload a freshly certified copy.';
    }
    if (failed.any((c) => c.ruleCode == 'POA-02')) {
      return 'Action needed: Residential Address and/or Postal Address lines are missing. Re-upload a complete bank proof of address.';
    }
    if (failed.any((c) => c.ruleCode == 'FORM-DOC-02' || c.ruleCode == 'FORM-DOC-03')) {
      return 'Action needed: the bursary/application form is incomplete (missing fields, signature, or date). Fill all fields and re-upload.';
    }
    if (failed.any((c) => c.ruleCode == 'FORM-DOC-01')) {
      return 'Action needed: this does not look like a bursary/application form. Re-upload a clearer form document.';
    }
    if (failed.any((c) => c.ruleCode == 'ACAD-02')) {
      return 'Action needed: the university stamp was not found. Re-upload a stamped academic transcript.';
    }
    if (failed.any((c) => c.ruleCode == 'CERT-01' || c.ruleCode == 'ACAD-01' || c.ruleCode == 'POA-01')) {
      return 'Action needed: required stamp or issuing authority was not detected. Re-upload a clearer or correctly issued document.';
    }
    if (failed.isNotEmpty) {
      return 'Action needed: ${failed.first.detail} Re-upload a corrected document.';
    }
    return 'Action needed: AI verification found issues. Re-upload a corrected document for another scan.';
  }
}
