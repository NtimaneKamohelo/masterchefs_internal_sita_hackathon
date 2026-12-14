import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:grantsandbenfits/core/constants/route_paths.dart';
import 'package:grantsandbenfits/core/theme/app_colors.dart';
import 'package:grantsandbenfits/core/widgets/form_message.dart';
import 'package:grantsandbenfits/core/widgets/primary_button.dart';
import 'package:grantsandbenfits/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:grantsandbenfits/features/bursaries/domain/entities/bursary_program.dart';
import 'package:grantsandbenfits/features/bursaries/domain/usecases/assess_bursary_form.dart';
import 'package:grantsandbenfits/features/bursaries/presentation/bloc/bursaries_bloc.dart';
import 'package:grantsandbenfits/features/bursaries/presentation/bloc/bursaries_event.dart';
import 'package:grantsandbenfits/features/bursaries/presentation/bloc/bursaries_state.dart';

class BursariesPage extends StatelessWidget {
  const BursariesPage({super.key});

  Future<void> _openRouteAndRefresh(BuildContext context, String route) async {
    final bloc = context.read<BursariesBloc>();
    final userId = context.read<AuthBloc>().state.user?.id ?? '';
    await context.push(route);
    if (context.mounted) {
      bloc.add(BursariesLoadRequested(userId));
    }
  }

  Future<void> _confirmOneTapApply(
    BuildContext context,
    BursaryProgram bursary,
    BursariesState state,
  ) async {
    final bloc = context.read<BursariesBloc>();
    final assessment = state.formAssessment;
    final readyAssessment =
        assessment != null && assessment.bursaryId == bursary.id
        ? assessment
        : null;

    if (readyAssessment == null || !readyAssessment.isReadyToSubmit) {
      bloc.add(BursaryFormAssessRequested(bursary));
      return;
    }

    final profile = state.profile;
    final matchingDocs = state.approvedDocuments
        .where((doc) => bursary.requiredDocuments.contains(doc.documentType))
        .toList();

    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Quick Apply — ${bursary.name}',
                  style: Theme.of(sheetContext).textTheme.titleLarge,
                ),
                const SizedBox(height: 6),
                const Text(
                  'AI confirmed the form pack is complete. Your saved profile and approved documents are pre-filled below.',
                  style: TextStyle(color: AppColors.muted, height: 1.35),
                ),
                const SizedBox(height: 16),
                const Text(
                  'Pre-filled Profile',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                if (profile != null)
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.sand,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      '${profile.fullName}\n'
                      'ID: ${profile.maskedIdNumber}\n'
                      '${profile.formattedAddress}\n'
                      'Household income: R${profile.annualHouseholdIncome} / yr • '
                      'Disability: ${profile.hasDisability ? "Yes (R600,000 NSFAS threshold)" : "No (R350,000 NSFAS threshold)"}',
                      style: const TextStyle(height: 1.4),
                    ),
                  )
                else
                  const FormMessage(
                    message: 'Profile not completed yet. Complete your profile first.',
                    isError: true,
                  ),
                const SizedBox(height: 14),
                const Text(
                  'Pre-attached Approved Documents',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                if (matchingDocs.isNotEmpty)
                  for (final doc in matchingDocs)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.verified_outlined,
                            size: 16,
                            color: AppColors.forest,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${doc.documentType.label} — ${doc.fileName}',
                              style: const TextStyle(fontSize: 13),
                            ),
                          ),
                        ],
                      ),
                    )
                else
                  const FormMessage(
                    message:
                        'No approved documents attached yet. Scan a document first.',
                    isError: true,
                  ),
                const SizedBox(height: 20),
                PrimaryButton(
                  label: 'Submit Application',
                  onPressed: profile != null && matchingDocs.isNotEmpty
                      ? () => Navigator.of(sheetContext).pop(true)
                      : null,
                ),
              ],
            ),
          ),
        );
      },
    );

    if (confirmed == true) {
      bloc.add(BursaryApplyRequested(bursary));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: AppColors.forestDark,
        foregroundColor: AppColors.white,
        title: const Text('Available Bursaries'),
      ),
      body: BlocBuilder<BursariesBloc, BursariesState>(
        builder: (context, state) {
          if (state.isLoading && state.bursaries.isEmpty) {
            return const Center(child: CircularProgressIndicator());
          }

          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              _AutoFillReadinessCard(
                state: state,
                onOpenProfile: () =>
                    _openRouteAndRefresh(context, RoutePaths.profile),
                onOpenDocuments: () =>
                    _openRouteAndRefresh(context, RoutePaths.documents),
              ),
              const SizedBox(height: 16),
              if (state.errorMessage != null) ...[
                FormMessage(message: state.errorMessage!, isError: true),
                const SizedBox(height: 12),
              ],
              if (state.infoMessage != null) ...[
                FormMessage(message: state.infoMessage!, isError: false),
                const SizedBox(height: 12),
              ],
              if (state.formAssessment != null) ...[
                _AiFormAssessmentCard(
                  assessment: state.formAssessment!,
                  isAssessing: state.isAssessing,
                  onFixProfile: () =>
                      _openRouteAndRefresh(context, RoutePaths.profile),
                  onReuploadDocuments: () =>
                      _openRouteAndRefresh(context, RoutePaths.documents),
                  onDismiss: () => context.read<BursariesBloc>().add(
                    const BursaryFormAssessmentCleared(),
                  ),
                ),
                const SizedBox(height: 16),
              ],
              Text(
                'Nationwide & Internal Schemes',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              for (final bursary in state.bursaries)
                _BursaryCard(
                  bursary: bursary,
                  state: state,
                  onAssess: () => context.read<BursariesBloc>().add(
                    BursaryFormAssessRequested(bursary),
                  ),
                  onApply: () => _confirmOneTapApply(context, bursary, state),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _AiFormAssessmentCard extends StatelessWidget {
  const _AiFormAssessmentCard({
    required this.assessment,
    required this.isAssessing,
    required this.onFixProfile,
    required this.onReuploadDocuments,
    required this.onDismiss,
  });

  final BursaryFormAssessment assessment;
  final bool isAssessing;
  final VoidCallback onFixProfile;
  final VoidCallback onReuploadDocuments;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final ready = assessment.isReadyToSubmit;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: ready ? AppColors.successSurface : const Color(0xFFFFF7E8),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: ready ? AppColors.forest : const Color(0xFFD4A017),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                ready ? Icons.verified_outlined : Icons.rule_folder_outlined,
                color: ready ? AppColors.forestDark : const Color(0xFF7A5600),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'AI Form Assessment — ${assessment.bursaryName}',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: ready
                        ? AppColors.forestDark
                        : const Color(0xFF7A5600),
                  ),
                ),
              ),
              IconButton(
                onPressed: onDismiss,
                icon: const Icon(Icons.close, size: 18),
                tooltip: 'Dismiss',
              ),
            ],
          ),
          if (isAssessing)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: LinearProgressIndicator(),
            ),
          Text(
            assessment.summary,
            style: const TextStyle(height: 1.35),
          ),
          const SizedBox(height: 6),
          Text(
            '${(assessment.confidence * 100).round()}% confidence',
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppColors.muted,
            ),
          ),
          const SizedBox(height: 10),
          for (final check in assessment.checks)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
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
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${check.ruleCode}: ${check.detail}',
                      style: const TextStyle(fontSize: 13, height: 1.35),
                    ),
                  ),
                ],
              ),
            ),
          Text(
            assessment.actionGuidance,
            style: const TextStyle(
              fontWeight: FontWeight.w600,
              height: 1.35,
            ),
          ),
          if (!ready) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (assessment.missingFields.isNotEmpty)
                  OutlinedButton.icon(
                    onPressed: onFixProfile,
                    icon: const Icon(Icons.person_outline, size: 18),
                    label: const Text('Fix profile fields'),
                  ),
                if (assessment.missingDocuments.isNotEmpty)
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.forestDark,
                    ),
                    onPressed: onReuploadDocuments,
                    icon: const Icon(Icons.upload_file, size: 18),
                    label: const Text('Re-upload documents'),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _AutoFillReadinessCard extends StatelessWidget {
  const _AutoFillReadinessCard({
    required this.state,
    required this.onOpenProfile,
    required this.onOpenDocuments,
  });

  final BursariesState state;
  final VoidCallback onOpenProfile;
  final VoidCallback onOpenDocuments;

  @override
  Widget build(BuildContext context) {
    final hasProfile = state.profile != null;
    final docCount = state.approvedDocuments.length;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.successSurface,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Auto-Fill Application Pack',
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: AppColors.forestDark,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Icon(
                hasProfile ? Icons.check_circle_outline : Icons.info_outline,
                size: 18,
                color: AppColors.forestDark,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  hasProfile
                      ? 'Profile ready: ${state.profile!.fullName} (${state.profile!.maskedIdNumber})'
                      : 'Profile not saved yet',
                  style: const TextStyle(fontSize: 13),
                ),
              ),
              TextButton(
                onPressed: onOpenProfile,
                child: Text(hasProfile ? 'Edit' : 'Complete'),
              ),
            ],
          ),
          Row(
            children: [
              Icon(
                docCount > 0 ? Icons.verified_outlined : Icons.upload_file,
                size: 18,
                color: AppColors.forestDark,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  docCount > 0
                      ? '$docCount approved certified document(s) ready to pre-attach'
                      : 'No approved certified documents yet',
                  style: const TextStyle(fontSize: 13),
                ),
              ),
              TextButton(
                onPressed: onOpenDocuments,
                child: Text(docCount > 0 ? 'Add more' : 'Upload'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BursaryCard extends StatelessWidget {
  const _BursaryCard({
    required this.bursary,
    required this.state,
    required this.onAssess,
    required this.onApply,
  });

  final BursaryProgram bursary;
  final BursariesState state;
  final VoidCallback onAssess;
  final VoidCallback onApply;

  @override
  Widget build(BuildContext context) {
    final applied = state.hasApplied(bursary.id);
    final approvedTypes = {
      for (final doc in state.approvedDocuments) doc.documentType,
    };
    final assessedReady =
        state.formAssessment?.bursaryId == bursary.id &&
        state.formAssessment?.isReadyToSubmit == true;

    return Card(
      elevation: 0,
      color: AppColors.white,
      margin: const EdgeInsets.only(bottom: 16),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AppColors.line),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    bursary.name,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 17,
                    ),
                  ),
                ),
                if (applied)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.successSurface,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Text(
                      'Applied',
                      style: TextStyle(
                        color: AppColors.forestDark,
                        fontWeight: FontWeight.w700,
                        fontSize: 12,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '${bursary.provider} • Closes ${bursary.closingDate}',
              style: const TextStyle(color: AppColors.muted, fontSize: 13),
            ),
            const SizedBox(height: 10),
            Text(bursary.summary, style: const TextStyle(height: 1.4)),
            const SizedBox(height: 8),
            Text(
              'Coverage: ${bursary.coverage}',
              style: const TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: 13,
                color: AppColors.forestDark,
              ),
            ),
            const SizedBox(height: 14),
            const Text(
              'Required Certified Documents (Auto-Attached)',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
            ),
            const SizedBox(height: 6),
            for (final docType in bursary.requiredDocuments)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  children: [
                    Icon(
                      approvedTypes.contains(docType)
                          ? Icons.check_circle_outline
                          : Icons.radio_button_unchecked,
                      size: 16,
                      color: approvedTypes.contains(docType)
                          ? AppColors.forest
                          : AppColors.muted,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        approvedTypes.contains(docType)
                            ? '${docType.label} (Pre-attached)'
                            : '${docType.label} (Upload in AI Validator)',
                        style: TextStyle(
                          fontSize: 13,
                          color: approvedTypes.contains(docType)
                              ? AppColors.ink
                              : AppColors.muted,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: applied || state.isAssessing ? null : onAssess,
              icon: const Icon(Icons.auto_awesome_outlined, size: 18),
              label: Text(
                state.isAssessing &&
                        state.formAssessment?.bursaryId == bursary.id
                    ? 'AI Assessing Form...'
                    : 'AI Assess Application Form',
              ),
            ),
            const SizedBox(height: 8),
            PrimaryButton(
              label: applied
                  ? 'Submitted — Pending Official Review'
                  : assessedReady
                  ? 'One-Tap Apply (AI Ready)'
                  : 'Assess then Apply',
              isLoading: state.isSubmitting,
              onPressed: applied ? null : onApply,
            ),
          ],
        ),
      ),
    );
  }
}
