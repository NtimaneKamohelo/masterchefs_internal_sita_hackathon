import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:grantsandbenfits/core/error/result.dart';
import 'package:grantsandbenfits/features/bursaries/domain/usecases/assess_bursary_form.dart';
import 'package:grantsandbenfits/features/bursaries/domain/usecases/bursary_use_cases.dart';
import 'package:grantsandbenfits/features/bursaries/presentation/bloc/bursaries_event.dart';
import 'package:grantsandbenfits/features/bursaries/presentation/bloc/bursaries_state.dart';

class BursariesBloc extends Bloc<BursariesEvent, BursariesState> {
  BursariesBloc({
    required LoadBursariesDashboard loadDashboard,
    required SubmitBursaryApplication submitApplication,
    required AssessBursaryForm assessBursaryForm,
  }) : _loadDashboard = loadDashboard,
       _submitApplication = submitApplication,
       _assessBursaryForm = assessBursaryForm,
       super(const BursariesState()) {
    on<BursariesLoadRequested>(_onLoad);
    on<BursaryFormAssessRequested>(_onAssess);
    on<BursaryApplyRequested>(_onApply);
    on<BursaryFormAssessmentCleared>(_onClearAssessment);
  }

  final LoadBursariesDashboard _loadDashboard;
  final SubmitBursaryApplication _submitApplication;
  final AssessBursaryForm _assessBursaryForm;

  Future<void> _onLoad(
    BursariesLoadRequested event,
    Emitter<BursariesState> emit,
  ) async {
    emit(
      state.copyWith(
        isLoading: true,
        clearError: true,
        clearInfo: true,
        clearAssessment: true,
      ),
    );
    final result = await _loadDashboard(event.userId);
    if (isClosed) return;
    switch (result) {
      case Ok(:final value):
        emit(
          state.copyWith(
            isLoading: false,
            bursaries: value.bursaries,
            applications: value.applications,
            approvedDocuments: value.approvedDocuments,
            profile: value.profile,
          ),
        );
      case Err(:final failure):
        emit(state.copyWith(isLoading: false, errorMessage: failure.message));
    }
  }

  Future<void> _onAssess(
    BursaryFormAssessRequested event,
    Emitter<BursariesState> emit,
  ) async {
    emit(
      state.copyWith(
        isAssessing: true,
        clearError: true,
        clearInfo: true,
        clearAssessment: true,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 350));
    if (isClosed) return;
    final assessment = _assessBursaryForm(
      bursary: event.bursary,
      profile: state.profile,
      approvedDocuments: state.approvedDocuments,
    );
    emit(
      state.copyWith(
        isAssessing: false,
        formAssessment: assessment,
        infoMessage: assessment.summary,
      ),
    );
  }

  void _onClearAssessment(
    BursaryFormAssessmentCleared event,
    Emitter<BursariesState> emit,
  ) {
    emit(state.copyWith(clearAssessment: true, clearInfo: true));
  }

  Future<void> _onApply(
    BursaryApplyRequested event,
    Emitter<BursariesState> emit,
  ) async {
    final assessment = _assessBursaryForm(
      bursary: event.bursary,
      profile: state.profile,
      approvedDocuments: state.approvedDocuments,
    );
    if (!assessment.isReadyToSubmit) {
      emit(
        state.copyWith(
          formAssessment: assessment,
          errorMessage: assessment.actionGuidance,
          clearInfo: true,
        ),
      );
      return;
    }

    emit(state.copyWith(isSubmitting: true, clearError: true, clearInfo: true));
    final result = await _submitApplication(
      bursary: event.bursary,
      profile: state.profile,
      approvedDocuments: state.approvedDocuments,
    );
    if (isClosed) return;
    switch (result) {
      case Ok(:final value):
        final updated = [
          value,
          ...state.applications.where((a) => a.bursaryId != value.bursaryId),
        ];
        emit(
          state.copyWith(
            isSubmitting: false,
            applications: updated,
            clearAssessment: true,
            infoMessage:
                'Application for ${value.bursaryName} submitted with ${value.attachedDocumentNames.length} pre-attached certified document(s). Pending official review.',
          ),
        );
      case Err(:final failure):
        emit(state.copyWith(isSubmitting: false, errorMessage: failure.message));
    }
  }
}
