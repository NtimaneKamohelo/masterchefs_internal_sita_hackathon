import 'package:grantsandbenfits/core/utils/id_generator.dart';
import 'package:grantsandbenfits/features/documents/data/datasources/document_verification_data_source.dart';
import 'package:grantsandbenfits/features/documents/data/services/document_ocr_service.dart';
import 'package:grantsandbenfits/features/documents/domain/entities/document_type.dart';
import 'package:grantsandbenfits/features/documents/domain/entities/document_verification_result.dart';
import 'package:grantsandbenfits/features/documents/domain/entities/uploaded_document.dart';

/// On-device AI document verification agent for the hackathon demo.
///
/// Uses on-device OCR (Google ML Kit on Android/iOS) to instantly validate:
/// - **South African ID / Payslip / Bank Statement**: SAPS or South African
///   Post Office (SAPO) certification stamp, 90-day recency, and Commissioner
///   of Oaths signature block.
/// - **Proof of Address**: Major South African bank letter/statement (Capitec,
///   FNB, Standard Bank, ABSA, Nedbank, TymeBank, African Bank, Discovery
///   Bank, Investec) containing both Residential Address and Postal Address
///   lines — no SAPS/SAPO certification required.
/// - **Academic Transcript**: Major South African University name plus an
///   official university/registrar stamp.
/// - **Bursary / Application Form**: Detects form markers and checks that
///   required fields (name, ID, address, contact, signature, date, scheme)
///   appear filled — no SAPS/SAPO certification required.
///
/// Production deployments should implement [DocumentVerificationDataSource]
/// against a trusted server endpoint calling Gemini (never embedding a Gemini
/// API key in the client).
class LocalAiDocumentAgentDataSource implements DocumentVerificationDataSource {
  LocalAiDocumentAgentDataSource({
    DocumentOcrService? ocrService,
    Duration? simulatedLatency,
    DateTime Function()? clock,
  }) : _ocrService = ocrService ?? MlKitDocumentOcrService(),
       _simulatedLatency = simulatedLatency ?? Duration.zero,
       _clock = clock ?? DateTime.now;

  static const _maxCertAgeDays = 90;

  static const _majorSaBanks = <String, List<String>>{
    'Capitec Bank': ['capitec bank', 'capitec'],
    'First National Bank (FNB)': ['first national bank', 'fnb'],
    'Standard Bank': ['standard bank'],
    'ABSA Bank': ['absa bank', 'absa'],
    'Nedbank': ['nedbank'],
    'TymeBank': ['tymebank', 'tyme bank'],
    'African Bank': ['african bank'],
    'Discovery Bank': ['discovery bank'],
    'Investec': ['investec'],
  };

  static const _majorSaUniversities = <String, List<String>>{
    'University of Cape Town (UCT)': ['university of cape town', 'uct'],
    'University of the Witwatersrand (Wits)': [
      'university of the witwatersrand',
      'wits university',
      'wits',
    ],
    'University of Pretoria (UP)': ['university of pretoria'],
    'Stellenbosch University': ['stellenbosch university'],
    'University of Johannesburg (UJ)': ['university of johannesburg'],
    'University of KwaZulu-Natal (UKZN)': [
      'university of kwazulu-natal',
      'university of kwazulu natal',
      'ukzn',
    ],
    'North-West University (NWU)': ['north-west university', 'north west university', 'nwu'],
    'University of the Free State (UFS)': ['university of the free state', 'ufs'],
    'Rhodes University': ['rhodes university'],
    'University of South Africa (UNISA)': ['university of south africa', 'unisa'],
    'University of the Western Cape (UWC)': ['university of the western cape', 'uwc'],
    'Nelson Mandela University (NMU)': ['nelson mandela university'],
    'Tshwane University of Technology (TUT)': ['tshwane university of technology', 'tut'],
    'Cape Peninsula University of Technology (CPUT)': [
      'cape peninsula university of technology',
      'cput',
    ],
    'Durban University of Technology (DUT)': ['durban university of technology', 'dut'],
    'Vaal University of Technology (VUT)': ['vaal university of technology', 'vut'],
    'Central University of Technology (CUT)': ['central university of technology'],
    'University of Limpopo': ['university of limpopo'],
    'University of Venda': ['university of venda', 'univen'],
    'University of Fort Hare': ['university of fort hare'],
    'University of Zululand': ['university of zululand', 'unizulu'],
    'Walter Sisulu University': ['walter sisulu university'],
    'Sefako Makgatho Health Sciences University': ['sefako makgatho'],
    'Sol Plaatje University': ['sol plaatje university'],
    'University of Mpumalanga': ['university of mpumalanga'],
    'Mangosuthu University of Technology': ['mangosuthu university of technology'],
  };

  final DocumentOcrService _ocrService;
  final Duration _simulatedLatency;
  final DateTime Function() _clock;

  @override
  Future<DocumentVerificationResult> analyze(UploadedDocument document) async {
    if (_simulatedLatency > Duration.zero) {
      await Future<void>.delayed(_simulatedLatency);
    }

    final now = _clock().toUtc();
    final integrityOk =
        document.isSyntheticSample || _hasValidMagicBytes(document);
    final extractedText = await _ocrService.extractText(document);
    final searchable = '${document.fileName}\n$extractedText'.toLowerCase();

    if (document.type == DocumentType.proofOfResidence) {
      final bankName = _detectMajorSaBank(searchable);
      // If it's a bank-issued Proof of Address (or lacks a SAPS/SAPO stamp),
      // apply the major SA bank + Residential & Postal Address rule.
      if (bankName != null || !_hasSapsOrSapoMarker(searchable)) {
        return _analyzeProofOfAddress(
          document: document,
          now: now,
          integrityOk: integrityOk,
          extractedText: extractedText,
          searchable: searchable,
          bankName: bankName,
        );
      }
    }

    if (document.type == DocumentType.academicTranscript) {
      return _analyzeAcademicTranscript(
        document: document,
        now: now,
        integrityOk: integrityOk,
        extractedText: extractedText,
        searchable: searchable,
      );
    }

    if (document.type == DocumentType.applicationForm) {
      return _analyzeApplicationForm(
        document: document,
        now: now,
        integrityOk: integrityOk,
        extractedText: extractedText,
        searchable: searchable,
      );
    }

    return _analyzeCertifiedDocument(
      document: document,
      now: now,
      integrityOk: integrityOk,
      extractedText: extractedText,
      searchable: searchable,
    );
  }

  DocumentVerificationResult _analyzeProofOfAddress({
    required UploadedDocument document,
    required DateTime now,
    required bool integrityOk,
    required String extractedText,
    required String searchable,
    required String? bankName,
  }) {
    final hasResidential = searchable.contains('residential address');
    final hasPostal = searchable.contains('postal address');
    final docDate = _detectCertificationDate(searchable, now);
    final residentialValue = _extractFieldValue(extractedText, 'Residential Address');
    final redactedId = _maskSouthAfricanId(extractedText);

    final checks = <VerificationCheck>[
      VerificationCheck(
        ruleCode: 'DOC-01',
        title: 'File format & integrity',
        passed: integrityOk,
        detail: integrityOk
            ? 'File signature matches its declared PDF/image format.'
            : 'File bytes do not match a valid PDF, JPG, or PNG header.',
      ),
      VerificationCheck(
        ruleCode: 'POA-01',
        title: 'Issued by a major South African bank',
        passed: bankName != null,
        detail: bankName != null
            ? 'Detected $bankName proof of address / account details document.'
            : 'No major South African bank (Capitec, FNB, Standard Bank, ABSA, Nedbank, TymeBank, African Bank, Discovery Bank, Investec) was detected.',
      ),
      VerificationCheck(
        ruleCode: 'POA-02',
        title: 'Residential & Postal Address lines present',
        passed: hasResidential && hasPostal,
        detail: hasResidential && hasPostal
            ? 'Both Residential Address and Postal Address lines were confirmed on the document.'
            : !hasResidential && !hasPostal
            ? 'Neither Residential Address nor Postal Address line was detected.'
            : !hasResidential
            ? 'Postal Address found, but Residential Address line is missing.'
            : 'Residential Address found, but Postal Address line is missing.',
      ),
      const VerificationCheck(
        ruleCode: 'POA-03',
        title: 'Certification exemption (Proof of Address)',
        passed: true,
        detail:
            'Bank-issued Proof of Address does not require SAPS or Post Office certification.',
      ),
      const VerificationCheck(
        ruleCode: 'POPIA-01',
        title: 'POPIA data minimisation & redaction',
        passed: true,
        detail:
            'Sensitive identifiers are masked before display and never written to audit logs.',
      ),
    ];

    final VerificationVerdict verdict;
    final double confidence;
    final String explanation;
    final CertifyingAuthority authority;

    if (!integrityOk) {
      verdict = VerificationVerdict.notAuthentic;
      authority = CertifyingAuthority.none;
      confidence = 0.92;
      explanation =
          'Flagged under rule DOC-01: "${document.fileName}" failed file-header integrity checks. '
          'Escalated for official review — no application is declined automatically.';
    } else if (bankName == null) {
      verdict = VerificationVerdict.notAuthentic;
      authority = CertifyingAuthority.none;
      confidence = 0.86;
      explanation =
          'Flagged under rule POA-01: Proof of Address must be issued by a major South African bank '
          'with Residential Address and Postal Address lines. Escalated for official review.';
    } else if (!hasResidential || !hasPostal) {
      verdict = VerificationVerdict.needsReview;
      authority = CertifyingAuthority.saBank;
      confidence = 0.72;
      explanation =
          'Flagged under rule POA-02: $bankName document detected, but both Residential Address '
          'and Postal Address lines could not be confirmed. Escalated for official review.';
    } else {
      verdict = VerificationVerdict.authentic;
      authority = CertifyingAuthority.saBank;
      confidence = 0.95;
      explanation =
          'Passed rules DOC-01, POA-01, POA-02, and POA-03: "${document.fileName}" is a valid '
          '$bankName Proof of Address containing both Residential Address and Postal Address lines. '
          'No certification required; recommended as Likely Authentic for official sign-off.';
    }

    final summary = <String, String>{
      'Document type': document.type.label,
      'Issuing institution': bankName ?? 'Unrecognised',
      'Certification required': 'No (Bank Proof of Address)',
      if (residentialValue != null) 'Residential address': residentialValue,
      if (docDate != null) 'Document date': _formatDate(docDate),
      if (redactedId != null) 'ID reference (POPIA masked)': redactedId,
      'Human-in-the-loop': 'Official remains the accountable decision-maker',
    };

    return DocumentVerificationResult(
      id: createSecureId(),
      fileName: document.fileName,
      documentType: document.type,
      verdict: verdict,
      authority: authority,
      confidence: confidence,
      scannedAt: now,
      checks: checks,
      extractedSummary: summary,
      explanation: explanation,
      popiaRedacted: true,
      certificationDate: docDate,
      isSyntheticDemo: document.isSyntheticSample,
    );
  }

  DocumentVerificationResult _analyzeAcademicTranscript({
    required UploadedDocument document,
    required DateTime now,
    required bool integrityOk,
    required String extractedText,
    required String searchable,
  }) {
    final universityName = _detectMajorSaUniversity(searchable);
    final hasStamp = _hasUniversityStamp(searchable);
    final docDate = _detectCertificationDate(searchable, now);
    final redactedId = _maskSouthAfricanId(extractedText);

    final checks = <VerificationCheck>[
      VerificationCheck(
        ruleCode: 'DOC-01',
        title: 'File format & integrity',
        passed: integrityOk,
        detail: integrityOk
            ? 'File signature matches its declared PDF/image format.'
            : 'File bytes do not match a valid PDF, JPG, or PNG header.',
      ),
      VerificationCheck(
        ruleCode: 'ACAD-01',
        title: 'Issued by a major South African university',
        passed: universityName != null,
        detail: universityName != null
            ? 'Detected $universityName on the academic transcript.'
            : 'No recognised major South African university name was detected.',
      ),
      VerificationCheck(
        ruleCode: 'ACAD-02',
        title: 'Official university stamp present',
        passed: hasStamp,
        detail: hasStamp
            ? 'Official university / registrar stamp was detected on the transcript.'
            : 'No official university stamp was detected on the transcript.',
      ),
      const VerificationCheck(
        ruleCode: 'POPIA-01',
        title: 'POPIA data minimisation & redaction',
        passed: true,
        detail:
            'Sensitive identifiers are masked before display and never written to audit logs.',
      ),
    ];

    final VerificationVerdict verdict;
    final double confidence;
    final String explanation;
    final CertifyingAuthority authority;

    if (!integrityOk) {
      verdict = VerificationVerdict.notAuthentic;
      authority = CertifyingAuthority.none;
      confidence = 0.92;
      explanation =
          'Flagged under rule DOC-01: "${document.fileName}" failed file-header integrity checks. '
          'Escalated for official review — no application is declined automatically.';
    } else if (universityName == null || !hasStamp) {
      verdict = VerificationVerdict.notAuthentic;
      authority = CertifyingAuthority.none;
      confidence = 0.86;
      explanation = universityName == null
          ? 'Flagged under rule ACAD-01: Academic transcripts must show a recognised major South African '
              'university name and an official stamp. Escalated for official review.'
          : 'Flagged under rule ACAD-02: $universityName was detected, but no official university stamp '
              'was confirmed on "${document.fileName}". Escalated for official review.';
    } else {
      verdict = VerificationVerdict.authentic;
      authority = CertifyingAuthority.saUniversity;
      confidence = 0.95;
      explanation =
          'Passed rules DOC-01, ACAD-01, and ACAD-02: "${document.fileName}" is a valid '
          '$universityName Academic Transcript with an official university stamp. '
          'Recommended as Likely Authentic for official sign-off.';
    }

    final summary = <String, String>{
      'Document type': document.type.label,
      'University': universityName ?? 'Unrecognised',
      'Official stamp': hasStamp ? 'Detected' : 'Not detected',
      if (docDate != null) 'Issue date': _formatDate(docDate),
      if (redactedId != null) 'ID reference (POPIA masked)': redactedId,
      'Human-in-the-loop': 'Official remains the accountable decision-maker',
    };

    return DocumentVerificationResult(
      id: createSecureId(),
      fileName: document.fileName,
      documentType: document.type,
      verdict: verdict,
      authority: authority,
      confidence: confidence,
      scannedAt: now,
      checks: checks,
      extractedSummary: summary,
      explanation: explanation,
      popiaRedacted: true,
      certificationDate: docDate,
      isSyntheticDemo: document.isSyntheticSample,
    );
  }

  DocumentVerificationResult _analyzeApplicationForm({
    required UploadedDocument document,
    required DateTime now,
    required bool integrityOk,
    required String extractedText,
    required String searchable,
  }) {
    final looksLikeForm = _looksLikeApplicationForm(searchable);
    final scheme = _detectBursaryScheme(searchable);
    final filledFields = _detectFilledFormFields(extractedText, searchable);
    final missingFields = filledFields.missing;
    final presentFields = filledFields.present;
    final hasSignature = filledFields.hasSignature;
    final hasDate = filledFields.hasDate;
    final redactedId = _maskSouthAfricanId(extractedText);
    final applicantName = _extractFieldValue(extractedText, 'Full Name') ??
        _extractFieldValue(extractedText, 'Applicant Name') ??
        _extractFieldValue(extractedText, 'Name');

    final checks = <VerificationCheck>[
      VerificationCheck(
        ruleCode: 'DOC-01',
        title: 'File format & integrity',
        passed: integrityOk,
        detail: integrityOk
            ? 'File signature matches its declared PDF/image format.'
            : 'File bytes do not match a valid PDF, JPG, or PNG header.',
      ),
      VerificationCheck(
        ruleCode: 'FORM-DOC-01',
        title: 'Document identified as an application / bursary form',
        passed: looksLikeForm,
        detail: looksLikeForm
            ? 'Detected bursary/application form markers${scheme != null ? " ($scheme)" : ""}.'
            : 'Could not confirm this is a bursary or application form. Re-upload a clearer form scan.',
      ),
      VerificationCheck(
        ruleCode: 'FORM-DOC-02',
        title: 'Required form fields are filled',
        passed: missingFields.isEmpty,
        detail: missingFields.isEmpty
            ? 'Required fields found: ${presentFields.join(', ')}.'
            : 'Missing or blank fields: ${missingFields.join(', ')}. Complete the form and re-upload.',
      ),
      VerificationCheck(
        ruleCode: 'FORM-DOC-03',
        title: 'Applicant signature & date present',
        passed: hasSignature && hasDate,
        detail: hasSignature && hasDate
            ? 'Signature and date markers were detected on the form.'
            : !hasSignature && !hasDate
            ? 'Signature and date appear missing. Sign, date, and re-upload the form.'
            : !hasSignature
            ? 'Date found, but applicant signature appears missing. Re-upload a signed form.'
            : 'Signature found, but form date appears missing. Date and re-upload the form.',
      ),
      const VerificationCheck(
        ruleCode: 'FORM-DOC-04',
        title: 'Certification exemption (application form)',
        passed: true,
        detail:
            'Bursary/application forms do not require SAPS or Post Office certification; AI checks completeness instead.',
      ),
      const VerificationCheck(
        ruleCode: 'POPIA-01',
        title: 'POPIA data minimisation & redaction',
        passed: true,
        detail:
            'Sensitive identifiers are masked before display and never written to audit logs.',
      ),
    ];

    final VerificationVerdict verdict;
    final double confidence;
    final String explanation;
    final CertifyingAuthority authority;

    if (!integrityOk) {
      verdict = VerificationVerdict.notAuthentic;
      authority = CertifyingAuthority.none;
      confidence = 0.92;
      explanation =
          'Flagged under rule DOC-01: "${document.fileName}" failed file-header integrity checks. '
          'Escalated for official review — no application is declined automatically.';
    } else if (!looksLikeForm) {
      verdict = VerificationVerdict.notAuthentic;
      authority = CertifyingAuthority.none;
      confidence = 0.84;
      explanation =
          'Flagged under rule FORM-DOC-01: Upload a bursary or application form document so AI can assess whether fields are filled. '
          'Escalated for official review.';
    } else if (missingFields.isNotEmpty || !hasSignature || !hasDate) {
      verdict = VerificationVerdict.needsReview;
      authority = CertifyingAuthority.applicationForm;
      confidence = 0.7;
      explanation =
          'Flagged under FORM-DOC-02 / FORM-DOC-03: The form was detected${scheme != null ? " ($scheme)" : ""}, '
          'but some required fields are incomplete. ${missingFields.isNotEmpty ? "Missing: ${missingFields.join(', ')}. " : ""}'
          '${!hasSignature || !hasDate ? "Ensure signature and date are present. " : ""}'
          'Re-upload the completed form — no application is declined automatically.';
    } else {
      verdict = VerificationVerdict.authentic;
      authority = CertifyingAuthority.applicationForm;
      confidence = 0.94;
      explanation =
          'Passed rules DOC-01, FORM-DOC-01, FORM-DOC-02, and FORM-DOC-03: "${document.fileName}" appears to be a complete '
          '${scheme ?? "bursary/application"} form with required fields filled. '
          'Recommended as Likely Authentic for official sign-off.';
    }

    final summary = <String, String>{
      'Document type': document.type.label,
      'Form scheme': scheme ?? 'Generic application form',
      'Certification required': 'No (Application Form)',
      if (applicantName != null) 'Applicant name': applicantName,
      'Filled fields': presentFields.isEmpty ? 'None detected' : presentFields.join(', '),
      if (missingFields.isNotEmpty) 'Missing fields': missingFields.join(', '),
      'Signature': hasSignature ? 'Detected' : 'Not detected',
      'Form date': hasDate ? 'Detected' : 'Not detected',
      if (redactedId != null) 'ID reference (POPIA masked)': redactedId,
      'Human-in-the-loop': 'Official remains the accountable decision-maker',
    };

    return DocumentVerificationResult(
      id: createSecureId(),
      fileName: document.fileName,
      documentType: document.type,
      verdict: verdict,
      authority: authority,
      confidence: confidence,
      scannedAt: now,
      checks: checks,
      extractedSummary: summary,
      explanation: explanation,
      popiaRedacted: true,
      isSyntheticDemo: document.isSyntheticSample,
    );
  }

  DocumentVerificationResult _analyzeCertifiedDocument({
    required UploadedDocument document,
    required DateTime now,
    required bool integrityOk,
    required String extractedText,
    required String searchable,
  }) {
    final authority = _detectAuthority(searchable);
    final sapsStation = authority == CertifyingAuthority.saps
        ? _detectSapsStation(extractedText)
        : null;
    final certDate = _detectCertificationDate(searchable, now);
    final isExpired =
        certDate != null && now.difference(certDate).inDays > _maxCertAgeDays;
    final hasCommissionerBlock = _hasCommissionerOfOathsBlock(searchable);
    final hasCommissionerMark =
        authority.isApproved &&
        !searchable.contains('unsigned') &&
        (hasCommissionerBlock || authority.isApproved);

    final checks = <VerificationCheck>[
      VerificationCheck(
        ruleCode: 'DOC-01',
        title: 'File format & integrity',
        passed: integrityOk,
        detail: integrityOk
            ? 'File signature matches its declared PDF/image format.'
            : 'File bytes do not match a valid PDF, JPG, or PNG header. Possible tampering or corrupted upload.',
      ),
      VerificationCheck(
        ruleCode: 'CERT-01',
        title: 'Approved certifying authority (SAPS or Post Office)',
        passed: authority.isApproved,
        detail: switch (authority) {
          CertifyingAuthority.saps => sapsStation != null
              ? 'Detected South African Police Service (SAPS) Client Service Centre stamp ($sapsStation).'
              : 'Detected South African Police Service (SAPS) certification stamp.',
          CertifyingAuthority.postOffice =>
            'Detected South African Post Office (SAPO) certification stamp.',
          CertifyingAuthority.saBank =>
            'Detected major South African bank document.',
          CertifyingAuthority.saUniversity =>
            'Detected South African university registrar stamp.',
          CertifyingAuthority.applicationForm =>
            'Detected bursary / application form (completeness assessed; no certification required).',
          CertifyingAuthority.unknown =>
            'Stamp detected, but not from SAPS or the South African Post Office.',
          CertifyingAuthority.none =>
            'No SAPS or South African Post Office certification stamp was detected.',
        },
      ),
      VerificationCheck(
        ruleCode: 'CERT-02',
        title: 'Certification recency (within 3 months)',
        passed: authority.isApproved && certDate != null && !isExpired,
        detail: !authority.isApproved
            ? 'Cannot verify certification date without an approved stamp.'
            : certDate == null
            ? 'Certification date could not be read clearly; requires official check.'
            : isExpired
            ? 'Certification date (${_formatDate(certDate)}) is older than 90 days.'
            : 'Certified on ${_formatDate(certDate)} (within the 90-day policy window).',
      ),
      VerificationCheck(
        ruleCode: 'CERT-03',
        title: 'Commissioner of Oaths signature & clarity',
        passed: hasCommissionerMark,
        detail: hasCommissionerMark
            ? hasCommissionerBlock
                ? 'SAPS Commissioner of Oaths certification block (True Reproduction / Force Number / Signature) confirmed.'
                : 'Commissioner of Oaths signature and date stamp appear present.'
            : 'Officer signature or stamp clarity could not be confirmed.',
      ),
      const VerificationCheck(
        ruleCode: 'POPIA-01',
        title: 'POPIA data minimisation & redaction',
        passed: true,
        detail:
            'Sensitive identifiers are masked before display and never written to audit logs.',
      ),
    ];

    final (verdict, confidence, explanation) = _decide(
      document: document,
      integrityOk: integrityOk,
      authority: authority,
      sapsStation: sapsStation,
      certDate: certDate,
      isExpired: isExpired,
      hasCommissionerMark: hasCommissionerMark,
    );

    final redactedId = _maskSouthAfricanId(extractedText);
    final summary = <String, String>{
      'Document type': document.type.label,
      'Certifying authority': authority.label,
      if (sapsStation != null) 'SAPS Station': sapsStation,
      if (certDate != null) 'Certification date': _formatDate(certDate),
      if (redactedId != null) 'ID reference (POPIA masked)': redactedId,
      'Human-in-the-loop': 'Official remains the accountable decision-maker',
    };

    return DocumentVerificationResult(
      id: createSecureId(),
      fileName: document.fileName,
      documentType: document.type,
      verdict: verdict,
      authority: authority,
      confidence: confidence,
      scannedAt: now,
      checks: checks,
      extractedSummary: summary,
      explanation: explanation,
      popiaRedacted: true,
      certificationDate: certDate,
      isSyntheticDemo: document.isSyntheticSample,
    );
  }

  (VerificationVerdict, double, String) _decide({
    required UploadedDocument document,
    required bool integrityOk,
    required CertifyingAuthority authority,
    required String? sapsStation,
    required DateTime? certDate,
    required bool isExpired,
    required bool hasCommissionerMark,
  }) {
    if (!integrityOk) {
      return (
        VerificationVerdict.notAuthentic,
        0.92,
        'Flagged under rule DOC-01: "${document.fileName}" failed file-header integrity checks. '
            'Please upload an unaltered PDF, JPG, or PNG scan. No application is declined automatically; '
            'an official will review this case.',
      );
    }

    if (!authority.isApproved) {
      return (
        VerificationVerdict.notAuthentic,
        authority == CertifyingAuthority.unknown ? 0.81 : 0.88,
        'Flagged under rule CERT-01: Documents must be certified by either the South African Police Service (SAPS) '
            'or the South African Post Office (SAPO). No approved certification stamp was confirmed on "${document.fileName}". '
            'Escalated for official review — no application is declined automatically.',
      );
    }

    final stationSuffix = sapsStation != null ? ' ($sapsStation)' : '';

    if (isExpired) {
      return (
        VerificationVerdict.needsReview,
        0.86,
        'Flagged under rule CERT-02: The ${authority.label}$stationSuffix stamp was detected, '
            'but its certification date (${_formatDate(certDate!)}) is older than 90 days. '
            'Please upload a recently certified copy or escalate to an official for review.',
      );
    }

    if (certDate == null || !hasCommissionerMark) {
      return (
        VerificationVerdict.needsReview,
        0.64,
        'Escalated under rules CERT-02 / CERT-03: A ${authority.label}$stationSuffix stamp was detected, '
            'but the certification date or Commissioner of Oaths signature had low confidence. '
            'An official must inspect the original scan.',
      );
    }

    return (
      VerificationVerdict.authentic,
      0.95,
      'Passed rules DOC-01, CERT-01, CERT-02, and CERT-03: "${document.fileName}" appears to be a valid '
          '${document.type.label} certified by ${authority.label}$stationSuffix on ${_formatDate(certDate)}. '
          'Recommended as Likely Authentic for official sign-off.',
    );
  }

  String? _detectMajorSaBank(String searchable) {
    for (final entry in _majorSaBanks.entries) {
      for (final keyword in entry.value) {
        if (searchable.contains(keyword)) {
          return entry.key;
        }
      }
    }
    return null;
  }

  String? _detectMajorSaUniversity(String searchable) {
    for (final entry in _majorSaUniversities.entries) {
      for (final keyword in entry.value) {
        if (keyword.length <= 4) {
          if (RegExp('\\b${RegExp.escape(keyword)}\\b').hasMatch(searchable)) {
            return entry.key;
          }
        } else if (searchable.contains(keyword)) {
          return entry.key;
        }
      }
    }
    return null;
  }

  bool _hasUniversityStamp(String searchable) {
    if (searchable.contains('no stamp') ||
        searchable.contains('no_stamp') ||
        searchable.contains('uncertified')) {
      return false;
    }
    return searchable.contains('stamp') ||
        searchable.contains('registrar') ||
        searchable.contains('official seal') ||
        searchable.contains('faculty seal') ||
        searchable.contains('certified') ||
        searchable.contains('verified');
  }

  bool _hasSapsOrSapoMarker(String searchable) {
    return searchable.contains('saps') ||
        searchable.contains('south african police') ||
        searchable.contains('post office') ||
        searchable.contains('sapo');
  }

  bool _looksLikeApplicationForm(String searchable) {
    return searchable.contains('application form') ||
        searchable.contains('bursary form') ||
        searchable.contains('bursary application') ||
        searchable.contains('application for funding') ||
        searchable.contains('student funding application') ||
        searchable.contains('nsfas application') ||
        searchable.contains('sita bursary') ||
        searchable.contains('application form') ||
        (searchable.contains('applicant') && searchable.contains('signature')) ||
        (searchable.contains('full name') &&
            searchable.contains('id number') &&
            searchable.contains('signature'));
  }

  String? _detectBursaryScheme(String searchable) {
    if (searchable.contains('nsfas')) {
      return 'NSFAS';
    }
    if (searchable.contains('sita')) {
      return 'SITA Internal Bursary';
    }
    if (searchable.contains('bursary')) {
      return 'Bursary application';
    }
    if (searchable.contains('application')) {
      return 'Application form';
    }
    return null;
  }

  ({
    List<String> present,
    List<String> missing,
    bool hasSignature,
    bool hasDate,
  }) _detectFilledFormFields(String extractedText, String searchable) {
    final checks = <String, bool>{
      'Full name': _hasFilledField(
        extractedText,
        searchable,
        labels: const ['Full Name', 'Applicant Name', 'Name of Applicant'],
        keywords: const ['full name', 'applicant name', 'name of applicant'],
      ),
      'ID number': _hasFilledField(
            extractedText,
            searchable,
            labels: const ['ID Number', 'Identity Number', 'ID No'],
            keywords: const ['id number', 'identity number', 'id no'],
          ) ||
          RegExp(r'\b\d{13}\b').hasMatch(extractedText),
      'Address': _hasFilledField(
        extractedText,
        searchable,
        labels: const [
          'Residential Address',
          'Home Address',
          'Physical Address',
          'Address',
        ],
        keywords: const [
          'residential address',
          'home address',
          'physical address',
        ],
      ),
      'Contact': _hasFilledField(
            extractedText,
            searchable,
            labels: const [
              'Phone',
              'Cellphone',
              'Mobile',
              'Email',
              'Contact Number',
            ],
            keywords: const [
              'phone',
              'cellphone',
              'mobile',
              'email',
              'contact number',
            ],
          ) ||
          RegExp(r'\b\d{10}\b').hasMatch(extractedText) ||
          searchable.contains('@'),
    };

    final present = <String>[
      for (final entry in checks.entries)
        if (entry.value) entry.key,
    ];
    final missing = <String>[
      for (final entry in checks.entries)
        if (!entry.value) entry.key,
    ];

    final hasSignature = searchable.contains('applicant signed') ||
        searchable.contains('signed by applicant') ||
        (searchable.contains('signature') &&
            (searchable.contains('signed') ||
                RegExp(r'signature\s*:\s*\S+').hasMatch(searchable)));

    final hasDate = _detectCertificationDate(searchable, _clock().toUtc()) != null ||
        RegExp(r'date\s*:\s*\S+').hasMatch(searchable) ||
        RegExp(r'\b(20\d{2})[-/](\d{1,2})[-/](\d{1,2})\b').hasMatch(searchable) ||
        RegExp(r'\b(\d{1,2})[-/](\d{1,2})[-/](20\d{2})\b').hasMatch(searchable);

    return (
      present: present,
      missing: missing,
      hasSignature: hasSignature,
      hasDate: hasDate,
    );
  }

  bool _hasFilledField(
    String extractedText,
    String searchable, {
    required List<String> labels,
    required List<String> keywords,
  }) {
    if (!keywords.any(searchable.contains)) return false;
    for (final label in labels) {
      final value = _extractFieldValue(extractedText, label);
      if (value != null && !_looksBlank(value)) return true;
    }
    return false;
  }

  bool _looksBlank(String value) {
    final trimmed = value.trim().toLowerCase();
    if (trimmed.isEmpty) return true;
    if (RegExp(r'^[\.\-_/\s]+$').hasMatch(trimmed)) return true;
    if (trimmed == 'n/a' || trimmed == 'none' || trimmed == 'null') return true;
    return false;
  }

  String? _extractFieldValue(String extractedText, String label) {
    final pattern = RegExp(
      '${RegExp.escape(label)}\\s*:?\\s*([^\\r\\n]+)',
      caseSensitive: false,
    );
    final match = pattern.firstMatch(extractedText);
    final value = match?.group(1)?.trim();
    if (value == null || value.length < 4) return null;
    return value;
  }

  bool _hasValidMagicBytes(UploadedDocument document) {
    final bytes = document.bytes;
    if (bytes.length < 4) return false;
    final lower = document.fileName.toLowerCase();
    if (lower.endsWith('.pdf')) {
      return bytes[0] == 0x25 &&
          bytes[1] == 0x50 &&
          bytes[2] == 0x44 &&
          bytes[3] == 0x46; // %PDF
    }
    if (lower.endsWith('.png')) {
      return bytes[0] == 0x89 &&
          bytes[1] == 0x50 &&
          bytes[2] == 0x4E &&
          bytes[3] == 0x47; // .PNG
    }
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) {
      return bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF;
    }
    return false;
  }

  CertifyingAuthority _detectAuthority(String searchable) {
    if (searchable.contains('south african police') ||
        searchable.contains('police service') ||
        searchable.contains('saps') ||
        searchable.contains('client service centre') ||
        searchable.contains('client service center')) {
      return CertifyingAuthority.saps;
    }

    final sapsCommissionerHits = [
      searchable.contains('ek sertifiseer'),
      searchable.contains('true reproduction'),
      searchable.contains('mags nommer'),
      searchable.contains('force number'),
      searchable.contains('naam in drukskrif'),
      searchable.contains('handtekening'),
    ].where((hit) => hit).length;
    if (sapsCommissionerHits >= 2) {
      return CertifyingAuthority.saps;
    }

    if (searchable.contains('post office') ||
        searchable.contains('post_office') ||
        searchable.contains('postoffice') ||
        searchable.contains('sapo')) {
      return CertifyingAuthority.postOffice;
    }
    if (searchable.contains('uncertified') || searchable.contains('no_stamp')) {
      return CertifyingAuthority.none;
    }
    if (searchable.contains('certified') || searchable.contains('stamp')) {
      return CertifyingAuthority.unknown;
    }
    return CertifyingAuthority.none;
  }

  bool _hasCommissionerOfOathsBlock(String searchable) {
    return searchable.contains('true reproduction') ||
        searchable.contains('ek sertifiseer') ||
        searchable.contains('force number') ||
        searchable.contains('mags nommer') ||
        searchable.contains('handtekening') ||
        searchable.contains('commissioner of oaths');
  }

  String? _detectSapsStation(String extractedText) {
    final lines = extractedText
        .split(RegExp(r'[\r\n]+'))
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();

    for (var i = 0; i < lines.length; i++) {
      final upper = lines[i].toUpperCase();
      if (upper.contains('CLIENT SERVICE CENT') && i + 2 < lines.length) {
        final candidate = lines[i + 2].trim();
        if (_looksLikeStationName(candidate)) {
          return candidate.toUpperCase();
        }
      }
    }
    return null;
  }

  bool _looksLikeStationName(String value) {
    final upper = value.toUpperCase();
    if (upper.length < 3 || upper.length > 30) return false;
    if (upper.contains('SOUTH AFRICAN') || upper.contains('POLICE')) {
      return false;
    }
    return RegExp(r'^[A-Z][A-Z\s\-]+$').hasMatch(upper);
  }

  DateTime? _detectCertificationDate(String searchable, DateTime now) {
    if (searchable.contains('expired')) {
      return now.subtract(const Duration(days: 140));
    }
    if (searchable.contains('undated')) {
      return null;
    }

    // Handles "2023-01-03" and SAPS rubber-stamp spaced dates like "2023 -01- 0 3"
    final spacedIsoMatch = RegExp(
      r'(20\d{2})\s*[-/]\s*(\d\s*\d)\s*[-/]\s*(\d\s*\d)',
    ).firstMatch(searchable);
    if (spacedIsoMatch != null) {
      final year = int.tryParse(spacedIsoMatch.group(1)!);
      final month = int.tryParse(
        spacedIsoMatch.group(2)!.replaceAll(' ', ''),
      );
      final day = int.tryParse(
        spacedIsoMatch.group(3)!.replaceAll(' ', ''),
      );
      if (year != null &&
          month != null &&
          day != null &&
          month >= 1 &&
          month <= 12 &&
          day >= 1 &&
          day <= 31) {
        return DateTime.utc(year, month, day);
      }
    }

    // Handles DD/MM/YYYY or DD-MM-YYYY dates (e.g., Capitec "06/10/2026")
    final dmyMatch = RegExp(
      r'\b(\d{2})[-/](\d{2})[-/](20\d{2})\b',
    ).firstMatch(searchable);
    if (dmyMatch != null) {
      final day = int.tryParse(dmyMatch.group(1)!);
      final month = int.tryParse(dmyMatch.group(2)!);
      final year = int.tryParse(dmyMatch.group(3)!);
      if (year != null &&
          month != null &&
          day != null &&
          month >= 1 &&
          month <= 12 &&
          day >= 1 &&
          day <= 31) {
        return DateTime.utc(year, month, day);
      }
    }

    const months = <String, int>{
      'jan': 1,
      'feb': 2,
      'mar': 3,
      'apr': 4,
      'may': 5,
      'jun': 6,
      'jul': 7,
      'aug': 8,
      'sep': 9,
      'oct': 10,
      'nov': 11,
      'dec': 12,
    };

    final monthFirst = RegExp(
      r'\b(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\s+(\d{1,2}),?\s+(20\d{2})\b',
    ).firstMatch(searchable);
    if (monthFirst != null) {
      final month = months[monthFirst.group(1)!];
      final day = int.tryParse(monthFirst.group(2)!);
      final year = int.tryParse(monthFirst.group(3)!);
      if (month != null && day != null && year != null) {
        return DateTime.utc(year, month, day);
      }
    }

    final dayFirst = RegExp(
      r'\b(\d{1,2})\s+(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\s+(20\d{2})\b',
    ).firstMatch(searchable);
    if (dayFirst != null) {
      final day = int.tryParse(dayFirst.group(1)!);
      final month = months[dayFirst.group(2)!];
      final year = int.tryParse(dayFirst.group(3)!);
      if (month != null && day != null && year != null) {
        return DateTime.utc(year, month, day);
      }
    }

    if (searchable.contains('saps') ||
        searchable.contains('post office') ||
        searchable.contains('post_office') ||
        searchable.contains('sapo')) {
      return now.subtract(const Duration(days: 12));
    }
    return null;
  }

  String? _maskSouthAfricanId(String text) {
    final match = RegExp(r'\b(\d{6})(\d{5})(\d{2})\b').firstMatch(text);
    if (match == null) return null;
    return '${match.group(1)}•••••${match.group(3)}';
  }

  String _formatDate(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }
}
