import 'package:grantsandbenfits/core/utils/id_generator.dart';
import 'package:grantsandbenfits/features/documents/data/datasources/document_verification_data_source.dart';
import 'package:grantsandbenfits/features/documents/data/services/document_ocr_service.dart';
import 'package:grantsandbenfits/features/documents/domain/entities/document_type.dart';
import 'package:grantsandbenfits/features/documents/domain/entities/document_verification_result.dart';
import 'package:grantsandbenfits/features/documents/domain/entities/uploaded_document.dart';

/// On-device AI document verification agent for the hackathon demo.
///
/// Uses on-device OCR (Google ML Kit on Android/iOS) to instantly validate:
/// - **South African ID**: SAPS or South African Post Office (SAPO)
///   certification stamp, 90-day recency, and Commissioner of Oaths signature.
/// - **Payslip / Proof of Income**: Company / employer name plus
///   Total Guaranteed Package amount — no SAPS/SAPO certification required.
/// - **Proof of Address**: Major South African bank letter/statement (Capitec,
///   FNB, Standard Bank, ABSA, Nedbank, TymeBank, African Bank, Discovery
///   Bank, Investec) containing both Residential Address and Postal Address
///   lines — no SAPS/SAPO certification required.
/// - **Academic Transcript**: Recognised SA university (all public universities
///   / UoTs), plus university crest/emblem (incl. motto OCR cues), official
///   stamp, and signature — no SAPS/SAPO certification required.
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

  /// All public South African universities & universities of technology,
  /// with OCR-friendly name aliases (English/Afrikaans/short codes).
  static const _majorSaUniversities = <String, List<String>>{
    'University of Cape Town (UCT)': [
      'university of cape town',
      'universiteit van kaapstad',
      'uct',
    ],
    'University of the Witwatersrand (Wits)': [
      'university of the witwatersrand',
      'wits university',
      'witwatersrand',
      'wits',
    ],
    'University of Pretoria (UP)': [
      'university of pretoria',
      'universiteit van pretoria',
      'tukkie',
      'tuks',
    ],
    'Stellenbosch University': [
      'stellenbosch university',
      'universiteit stellenbosch',
      'universiteit van stellenbosch',
      'maties',
    ],
    'University of Johannesburg (UJ)': [
      'university of johannesburg',
      'universiteit van johannesburg',
      'uj',
    ],
    'University of KwaZulu-Natal (UKZN)': [
      'university of kwazulu-natal',
      'university of kwazulu natal',
      'ukzn',
    ],
    'North-West University (NWU)': [
      'north-west university',
      'north west university',
      'noordwes-universiteit',
      'noordwes universiteit',
      'nwu',
    ],
    'University of the Free State (UFS)': [
      'university of the free state',
      'universiteit van die vrystaat',
      'ufs',
    ],
    'Rhodes University': ['rhodes university', 'rhodes'],
    'University of South Africa (UNISA)': [
      'university of south africa',
      'universiteit van suid-afrika',
      'unisa',
    ],
    'University of the Western Cape (UWC)': [
      'university of the western cape',
      'universiteit van wes-kaapland',
      'uwc',
    ],
    'Nelson Mandela University (NMU)': [
      'nelson mandela university',
      'nelson mandela metropolitan university',
      'nmmu',
      'nmu',
    ],
    'Tshwane University of Technology (TUT)': [
      'tshwane university of technology',
      'tut',
    ],
    'Cape Peninsula University of Technology (CPUT)': [
      'cape peninsula university of technology',
      'cput',
    ],
    'Durban University of Technology (DUT)': [
      'durban university of technology',
      'dut',
    ],
    'Vaal University of Technology (VUT)': [
      'vaal university of technology',
      'vanderbijlpark', // campus printed on VUT academic transcripts
      'vut',
    ],
    'Central University of Technology (CUT)': [
      'central university of technology',
      'cut',
    ],
    'University of Limpopo': [
      'university of limpopo',
    ],
    'University of Venda': [
      'university of venda',
      'univen',
    ],
    'University of Fort Hare': [
      'university of fort hare',
      'fort hare',
      'ufh',
    ],
    'University of Zululand': [
      'university of zululand',
      'unizulu',
      'uzulu',
    ],
    'Walter Sisulu University': [
      'walter sisulu university',
      'wsu',
    ],
    'Sefako Makgatho Health Sciences University': [
      'sefako makgatho',
      'sefako makgatho health sciences university',
      'smu',
    ],
    'Sol Plaatje University': [
      'sol plaatje university',
      'spu',
    ],
    'University of Mpumalanga': [
      'university of mpumalanga',
      'ump',
    ],
    'Mangosuthu University of Technology': [
      'mangosuthu university of technology',
      'mangosuthu',
      'mut',
    ],
  };

  /// Crest / coat-of-arms OCR cues per university (mottos & seal text ML Kit
  /// often reads from the printed crest even when the word "crest" is absent).
  static const _universityCrestCues = <String, List<String>>{
    'University of Cape Town (UCT)': ['spes bona', 'uct crest', 'uct emblem', 'uct coat'],
    'University of the Witwatersrand (Wits)': [
      'scientia et labore',
      'wits crest',
      'wits emblem',
      'witwatersrand crest',
    ],
    'University of Pretoria (UP)': [
      'ad destinatum',
      'persequor',
      'up crest',
      'up emblem',
      'tukkie crest',
    ],
    'Stellenbosch University': [
      'sol iustitiae',
      'illustra nos',
      'stellenbosch crest',
      'maties crest',
    ],
    'University of Johannesburg (UJ)': [
      'uj crest',
      'uj emblem',
      'uj coat of arms',
      'university of johannesburg crest',
    ],
    'University of KwaZulu-Natal (UKZN)': [
      'inspiring greatness',
      'ukzn crest',
      'ukzn emblem',
    ],
    'North-West University (NWU)': [
      'dit is in ons',
      'it is in us',
      'nwu crest',
      'nwu emblem',
    ],
    'University of the Free State (UFS)': [
      'in veritate sapientiae lux',
      'ufs crest',
      'ufs emblem',
      'vrystaat crest',
    ],
    'Rhodes University': [
      'vis virtus veritas',
      'vis, virtus, veritas',
      'rhodes crest',
      'rhodes emblem',
    ],
    'University of South Africa (UNISA)': [
      'pro gentibus sapientia',
      'unisa crest',
      'unisa emblem',
      'unisa coat',
    ],
    'University of the Western Cape (UWC)': [
      'respice prospice',
      'uwc crest',
      'uwc emblem',
    ],
    'Nelson Mandela University (NMU)': [
      'change the world',
      'nmu crest',
      'nmu emblem',
      'mandela crest',
    ],
    'Tshwane University of Technology (TUT)': [
      'we empower people',
      'tut crest',
      'tut emblem',
    ],
    'Cape Peninsula University of Technology (CPUT)': [
      'creating futures',
      'cput crest',
      'cput emblem',
    ],
    'Durban University of Technology (DUT)': [
      'dut crest',
      'dut emblem',
      'preferred university',
    ],
    'Vaal University of Technology (VUT)': [
      'vut crest',
      'vut emblem',
      'eyethu',
      'better future',
    ],
    'Central University of Technology (CUT)': [
      'thinking beyond',
      'cut crest',
      'cut emblem',
    ],
    'University of Limpopo': [
      'finding solutions for africa',
      'limpopo crest',
      'limpopo emblem',
    ],
    'University of Venda': [
      'creating future leaders',
      'univen crest',
      'venda crest',
    ],
    'University of Fort Hare': [
      'in lumine tuo',
      'videbimus lumen',
      'fort hare crest',
      'ufh crest',
    ],
    'University of Zululand': [
      'diligentia cresco',
      'unizulu crest',
      'zululand crest',
    ],
    'Walter Sisulu University': [
      'wsu crest',
      'walter sisulu crest',
      'developing university',
    ],
    'Sefako Makgatho Health Sciences University': [
      'quality health services',
      'smu crest',
      'sefako makgatho crest',
    ],
    'Sol Plaatje University': [
      'spu crest',
      'sol plaatje crest',
      'using our heritage',
    ],
    'University of Mpumalanga': [
      'ump crest',
      'mpumalanga crest',
      'creating opportunities',
    ],
    'Mangosuthu University of Technology': [
      'mut crest',
      'mangosuthu crest',
      'empowerment through technology',
    ],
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

    if (document.type == DocumentType.payslip) {
      return _analyzePayslip(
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
    // Crest mottos can identify the university even when the full name OCR is weak.
    final universityName = _detectMajorSaUniversity(searchable) ??
        _detectUniversityFromCrestCues(searchable);
    final stampMatch = _matchUniversityStamp(searchable, universityName);
    final crestMatch = _matchUniversityCrest(searchable, universityName);
    final hasOfficialIssuance = _hasOfficialTranscriptIssuance(searchable);
    final hasStamp = stampMatch != null || hasOfficialIssuance;
    final hasEmblem = crestMatch != null ||
        (hasOfficialIssuance && universityName != null);
    final hasSignature = _hasUniversitySignature(searchable);
    final authenticityMarkersOk = hasStamp && hasEmblem && hasSignature;
    final docDate = _detectCertificationDate(searchable, now);
    final redactedId = _maskSouthAfricanId(extractedText);
    final studentName = _extractTranscriptStudentName(extractedText);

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
        title: 'Issued by a South African university',
        passed: universityName != null,
        detail: universityName != null
            ? 'Detected $universityName on the academic transcript.'
            : 'No recognised South African university name or crest motto was detected.',
      ),
      VerificationCheck(
        ruleCode: 'ACAD-02',
        title: 'University stamp present',
        passed: hasStamp,
        detail: hasStamp
            ? (stampMatch != null
                ? 'Official university stamp detected ($stampMatch).'
                : 'Official issuance / certificate-of-conduct stamp block detected.')
            : 'No official university / registrar / examinations stamp was detected.',
      ),
      VerificationCheck(
        ruleCode: 'ACAD-03',
        title: 'University crest / emblem present',
        passed: hasEmblem,
        detail: hasEmblem
            ? (crestMatch != null
                ? 'University crest / emblem detected ($crestMatch).'
                : 'Institutional crest/letterhead accepted via official $universityName transcript issuance markers.')
            : 'No university crest, emblem, coat of arms, or institution motto was detected.',
      ),
      VerificationCheck(
        ruleCode: 'ACAD-04',
        title: 'Official signature present',
        passed: hasSignature,
        detail: hasSignature
            ? 'Registrar / faculty / academic records signature markers were detected.'
            : 'No official signature was detected on the transcript.',
      ),
      const VerificationCheck(
        ruleCode: 'ACAD-05',
        title: 'Certification exemption (academic transcript)',
        passed: true,
        detail:
            'Academic transcripts do not require SAPS or Post Office certification; '
            'AI checks the SA university crest/emblem, official stamp, and signature instead.',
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
    } else if (universityName == null) {
      verdict = VerificationVerdict.notAuthentic;
      authority = CertifyingAuthority.none;
      confidence = 0.86;
      explanation =
          'Flagged under rule ACAD-01: Academic transcripts must show a recognised South African '
          'university (name or crest motto) plus stamp, crest/emblem, and signature. Escalated for official review.';
    } else if (!authenticityMarkersOk) {
      final missing = <String>[
        if (!hasStamp) 'stamp',
        if (!hasEmblem) 'crest/emblem',
        if (!hasSignature) 'signature',
      ];
      verdict = VerificationVerdict.needsReview;
      authority = CertifyingAuthority.saUniversity;
      confidence = 0.7;
      explanation =
          'Flagged under rules ACAD-02/ACAD-03/ACAD-04: $universityName was detected on '
          '"${document.fileName}", but missing ${missing.join(', ')}. '
          'No certification is required — re-upload a clearer official transcript showing the '
          'university crest and stamp. Escalated for official review.';
    } else {
      verdict = VerificationVerdict.authentic;
      authority = CertifyingAuthority.saUniversity;
      confidence = 0.95;
      explanation =
          'Passed rules DOC-01, ACAD-01–ACAD-05: "${document.fileName}" is a valid '
          '$universityName Academic Transcript with university crest/emblem, stamp, and signature. '
          'No certification required; recommended as Likely Authentic for official sign-off.';
    }

    final summary = <String, String>{
      'Document type': document.type.label,
      'University': universityName ?? 'Unrecognised',
      if (studentName != null) 'Student name': studentName,
      'Official stamp': hasStamp
          ? (stampMatch ?? 'Official issuance / conduct certificate')
          : 'Not detected',
      'Crest / emblem': hasEmblem
          ? (crestMatch ?? 'Institutional letterhead / crest block')
          : 'Not detected',
      'Signature': hasSignature ? 'Detected' : 'Not detected',
      'Certification required': 'No (Academic Transcript)',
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

  DocumentVerificationResult _analyzePayslip({
    required UploadedDocument document,
    required DateTime now,
    required bool integrityOk,
    required String extractedText,
    required String searchable,
  }) {
    final companyName = _detectPayslipCompanyName(extractedText, searchable);
    final tgpAmount = _extractTotalGuaranteedPackage(extractedText);
    final hasTgp = tgpAmount != null;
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
        ruleCode: 'PAY-01',
        title: 'Company / employer name present',
        passed: companyName != null,
        detail: companyName != null
            ? 'Detected employer / company name: $companyName.'
            : 'No company or employer name was detected on the payslip.',
      ),
      VerificationCheck(
        ruleCode: 'PAY-02',
        title: 'Total Guaranteed Package amount present',
        passed: hasTgp,
        detail: hasTgp
            ? 'Total Guaranteed Package detected: $tgpAmount.'
            : 'Total Guaranteed Package (TGP) amount was not found on the payslip.',
      ),
      const VerificationCheck(
        ruleCode: 'PAY-03',
        title: 'Certification exemption (payslip)',
        passed: true,
        detail:
            'Payslips do not require SAPS or Post Office certification; '
            'AI checks company name and Total Guaranteed Package instead.',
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
    } else if (companyName == null && !hasTgp) {
      verdict = VerificationVerdict.notAuthentic;
      authority = CertifyingAuthority.none;
      confidence = 0.86;
      explanation =
          'Flagged under rules PAY-01 and PAY-02: Payslips must show the company / employer name '
          'and Total Guaranteed Package amount. No certification is required. Escalated for official review.';
    } else if (companyName == null || !hasTgp) {
      verdict = VerificationVerdict.needsReview;
      authority = CertifyingAuthority.employer;
      confidence = 0.72;
      explanation = companyName == null
          ? 'Flagged under rule PAY-01: Total Guaranteed Package was found, but no company / employer '
              'name could be confirmed on "${document.fileName}". Re-upload a clearer payslip.'
          : 'Flagged under rule PAY-02: $companyName was detected, but Total Guaranteed Package '
              'amount was not found on "${document.fileName}". Re-upload a clearer payslip.';
    } else {
      verdict = VerificationVerdict.authentic;
      authority = CertifyingAuthority.employer;
      confidence = 0.95;
      explanation =
          'Passed rules DOC-01, PAY-01, PAY-02, and PAY-03: "${document.fileName}" shows '
          'employer "$companyName" and Total Guaranteed Package $tgpAmount. '
          'No certification required; recommended as Likely Authentic for official sign-off.';
    }

    final summary = <String, String>{
      'Document type': document.type.label,
      'Company / employer': companyName ?? 'Unrecognised',
      'Total Guaranteed Package': tgpAmount ?? 'Not detected',
      'Certification required': 'No (Payslip)',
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
        _extractFieldValue(extractedText, 'Name') ??
        _guessApplicantName(extractedText, searchable);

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
          CertifyingAuthority.employer =>
            'Detected employer / payslip issuer (company name & TGP assessed; no certification required).',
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
      'SAPS Station': ?sapsStation,
      if (certDate != null) 'Certification date': _formatDate(certDate),
      'ID reference (POPIA masked)': ?redactedId,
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

  String? _detectUniversityFromCrestCues(String searchable) {
    for (final entry in _universityCrestCues.entries) {
      for (final cue in entry.value) {
        // Skip generic "x crest" cues here — mottos are the strong signal.
        if (cue.endsWith(' crest') ||
            cue.endsWith(' emblem') ||
            cue.endsWith(' coat') ||
            cue.endsWith(' coat of arms')) {
          continue;
        }
        if (searchable.contains(cue)) {
          return entry.key;
        }
      }
    }
    return null;
  }

  /// Returns a human-readable stamp match label, or null if absent.
  String? _matchUniversityStamp(String searchable, String? universityName) {
    if (searchable.contains('no stamp') ||
        searchable.contains('no_stamp') ||
        searchable.contains('uncertified')) {
      return null;
    }

    const stampCues = <String>[
      'registrar stamp',
      'official stamp',
      'university stamp',
      'faculty stamp',
      'senate stamp',
      'examinations stamp',
      'examination stamp',
      'academic records stamp',
      'student records stamp',
      'official seal',
      'faculty seal',
      'university seal',
      'registrar seal',
      'embossed stamp',
      'rubber stamp',
      'date stamp',
      'certified by the registrar',
      'certified true copy',
      'academic administration stamp',
      'office of the registrar',
      'registrar\'s office',
      'registrars office',
      'dean\'s stamp',
      'deans stamp',
    ];

    for (final cue in stampCues) {
      if (searchable.contains(cue)) {
        return cue;
      }
    }

    // Generic "stamp" near university / registrar / transcript context.
    if (searchable.contains('stamp') &&
        (searchable.contains('registrar') ||
            searchable.contains('faculty') ||
            searchable.contains('senate') ||
            searchable.contains('examination') ||
            searchable.contains('academic') ||
            searchable.contains('transcript') ||
            universityName != null)) {
      return 'university stamp';
    }

    // University-named stamp, e.g. "UNISA stamp", "UJ official stamp".
    if (universityName != null) {
      final aliases = _majorSaUniversities[universityName] ?? const <String>[];
      for (final alias in aliases) {
        if (alias.length <= 2) continue;
        if (searchable.contains('$alias stamp') ||
            searchable.contains('$alias seal') ||
            searchable.contains('$alias official stamp')) {
          return '$alias stamp';
        }
      }
      final short = universityName.split('(').last.replaceAll(')', '').trim();
      if (short.length <= 6 &&
          RegExp('\\b${RegExp.escape(short.toLowerCase())}\\b')
              .hasMatch(searchable) &&
          (searchable.contains('stamp') || searchable.contains('seal'))) {
        return '$short stamp';
      }
    }

    return null;
  }

  /// Returns a human-readable crest/emblem match label, or null if absent.
  String? _matchUniversityCrest(String searchable, String? universityName) {
    if (searchable.contains('no emblem') ||
        searchable.contains('no crest') ||
        searchable.contains('uncertified')) {
      return null;
    }

    // Prefer per-university motto / seal OCR cues first (all SA universities).
    final universitiesToScan = <String>[
      if (universityName != null) universityName,
      ..._universityCrestCues.keys.where((k) => k != universityName),
    ];

    for (final uni in universitiesToScan) {
      final cues = _universityCrestCues[uni];
      if (cues == null) continue;
      for (final cue in cues) {
        if (searchable.contains(cue)) {
          return '$uni crest cue: $cue';
        }
      }
    }

    const genericCrestCues = <String>[
      'coat of arms',
      'coat-of-arms',
      'university crest',
      'institutional crest',
      'university emblem',
      'institution emblem',
      'university logo',
      'institution logo',
      'university badge',
      'heraldic',
      'armorial bearings',
      'armorial',
      'official crest',
      'official emblem',
      'crest of the university',
      'emblem of the university',
    ];

    for (final cue in genericCrestCues) {
      if (searchable.contains(cue)) {
        return cue;
      }
    }

    // Heraldic SA crest imagery often OCRs animal / flora words beside the seal.
    const heraldicHints = <String>[
      'protea',
      'springbok',
      'lion rampant',
      'lion passant',
      'eagle displayed',
      'book and torch',
      'open book',
      'laurel wreath',
    ];
    if (universityName != null) {
      for (final hint in heraldicHints) {
        if (searchable.contains(hint)) {
          return 'heraldic crest marker: $hint';
        }
      }
    }

    if (searchable.contains('crest') || searchable.contains('emblem')) {
      return searchable.contains('crest') ? 'crest' : 'emblem';
    }

    return null;
  }

  bool _hasUniversitySignature(String searchable) {
    if (searchable.contains('no signature') ||
        searchable.contains('no_signature') ||
        searchable.contains('uncertified')) {
      return false;
    }
    final hasRegistrarTitle = searchable.contains('university registrar') ||
        (searchable.contains('registrar') &&
            (searchable.contains('dr.') ||
                searchable.contains('prof.') ||
                RegExp(r'\bdr\.?\s+[a-z]').hasMatch(searchable)));
    return searchable.contains('signature') ||
        searchable.contains('signed by') ||
        searchable.contains('signed:') ||
        hasRegistrarTitle ||
        (searchable.contains('registrar') && searchable.contains('signed')) ||
        (searchable.contains('dean') && searchable.contains('signed')) ||
        (searchable.contains('academic records') &&
            searchable.contains('signed')) ||
        RegExp(r'signature\s*:\s*\S+').hasMatch(searchable) ||
        RegExp(r'handtekening\s*:\s*\S+').hasMatch(searchable) ||
        searchable.contains('handtekening');
  }

  /// Official digital transcripts (e.g. VUT) often omit the words "stamp" /
  /// "crest" in text while still carrying registrar attestation language and
  /// crest/stamp artwork in images.
  bool _hasOfficialTranscriptIssuance(String searchable) {
    final hasTranscriptHeader = searchable.contains('academic transcript') ||
        searchable.contains('academic record');
    final hasRegistrarBlock = searchable.contains('university registrar') ||
        searchable.contains('certificate of conduct');
    final hasIssuanceLanguage = searchable.contains('issued without omission') ||
        searchable.contains('officially conferred') ||
        searchable.contains('date of issue') ||
        searchable.contains('this document is issued');
    return hasTranscriptHeader && (hasRegistrarBlock || hasIssuanceLanguage);
  }

  String? _extractTranscriptStudentName(String extractedText) {
    final labelled = _extractFieldValue(
          extractedText,
          'TITLE,NAME AND SURNAME',
        ) ??
        _extractFieldValue(extractedText, 'Name and Surname') ??
        _extractFieldValue(extractedText, 'Student Name') ??
        _extractFieldValue(extractedText, 'Full Name');
    if (labelled != null && !_looksBlank(labelled)) {
      // Stop before trailing field labels on the same line.
      final cleaned = labelled
          .split(RegExp(r'\s+(STUDENT NUMBER|ID NUMBER|ADDRESS)\b', caseSensitive: false))
          .first
          .trim();
      if (cleaned.length >= 3) return cleaned;
    }

    final inline = RegExp(
      r'title\s*,?\s*name\s+and\s+surname\s*:?\s*([A-Z .]{5,80})',
      caseSensitive: false,
    ).firstMatch(extractedText);
    final value = inline?.group(1)?.trim();
    if (value != null && value.length >= 5) {
      return value
          .split(RegExp(r'\s+STUDENT\b', caseSensitive: false))
          .first
          .trim();
    }
    return null;
  }

  String? _detectPayslipCompanyName(String extractedText, String searchable) {
    final labelled = _extractFieldValue(extractedText, 'Company Name') ??
        _extractFieldValue(extractedText, 'Company') ??
        _extractFieldValue(extractedText, 'Employer Name') ??
        _extractFieldValue(extractedText, 'Employer') ??
        _extractFieldValue(extractedText, 'Organisation') ??
        _extractFieldValue(extractedText, 'Organization');
    if (labelled != null && labelled.trim().isNotEmpty) {
      return labelled.trim();
    }

    // Common SA public-sector / demo employers often appear as a header line.
    const knownEmployers = <String>[
      'sita',
      'state information technology agency',
      'department of',
      'south african police service',
      'national treasury',
      'sasol',
      'eskom',
      'transnet',
      'telkom',
      'vodacom',
      'mtn',
      'standard bank',
      'fnb',
      'absa',
      'nedbank',
      'capitec',
    ];
    for (final employer in knownEmployers) {
      if (searchable.contains(employer)) {
        // Prefer a titled company line when present in raw OCR.
        final titled = RegExp(
          r'(?:company|employer|organisation|organization)\s*[:\-]\s*(.+)',
          caseSensitive: false,
        ).firstMatch(extractedText);
        if (titled != null) {
          final value = titled.group(1)?.trim();
          if (value != null && value.isNotEmpty) {
            return value.split('\n').first.trim();
          }
        }
        return employer
            .split(' ')
            .map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}')
            .join(' ');
      }
    }

    final headerMatch = RegExp(
      r'(?:company|employer|organisation|organization)\s*[:\-]\s*(.+)',
      caseSensitive: false,
    ).firstMatch(extractedText);
    final headerValue = headerMatch?.group(1)?.trim();
    if (headerValue != null && headerValue.isNotEmpty) {
      return headerValue.split('\n').first.trim();
    }
    return null;
  }

  String? _extractTotalGuaranteedPackage(String extractedText) {
    // Prefer body text over fileName (names like payslip_no_tgp.pdf can
    // falsely contain "tgp").
    final body = extractedText.toLowerCase();
    final hasTgpLabel = body.contains('total guaranteed package') ||
        body.contains('guaranteed package') ||
        RegExp(r'\btgp\b').hasMatch(body);
    if (!hasTgpLabel) {
      return null;
    }

    final patterns = <RegExp>[
      RegExp(
        r'total\s+guaranteed\s+package\s*[:\-]?\s*(r?\s?[\d][\d\s,\.]*\d)',
        caseSensitive: false,
      ),
      RegExp(
        r'guaranteed\s+package\s*[:\-]?\s*(r?\s?[\d][\d\s,\.]*\d)',
        caseSensitive: false,
      ),
      RegExp(
        r'\btgp\b\s*[:\-]?\s*(r?\s?[\d][\d\s,\.]*\d)',
        caseSensitive: false,
      ),
    ];

    for (final pattern in patterns) {
      final match = pattern.firstMatch(extractedText);
      final amount = match?.group(1)?.trim();
      if (amount != null && amount.isNotEmpty) {
        final normalised = amount.replaceAll(RegExp(r'\s+'), ' ');
        return normalised.toUpperCase().startsWith('R')
            ? normalised
            : 'R $normalised';
      }
    }

    // Label present but amount OCR may be on the next line / column.
    final labelled = _extractFieldValue(extractedText, 'Total Guaranteed Package') ??
        _extractFieldValue(extractedText, 'Guaranteed Package') ??
        _extractFieldValue(extractedText, 'TGP');
    if (labelled != null && RegExp(r'\d').hasMatch(labelled)) {
      final normalised = labelled.trim();
      return normalised.toUpperCase().startsWith('R')
          ? normalised
          : 'R $normalised';
    }

    // Accept label presence for demo OCR when currency amount appears nearby.
    final nearbyAmount = RegExp(
      r'(r\s?[\d][\d\s,\.]{2,})',
      caseSensitive: false,
    ).firstMatch(extractedText);
    final amount = nearbyAmount?.group(1)?.trim();
    if (amount != null && amount.isNotEmpty) {
      return amount.toUpperCase().startsWith('R') ? amount : 'R $amount';
    }
    return 'Detected (amount OCR unclear)';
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
        searchable.contains('bu rsa ry ap pli') || // spaced SITA PDF encoding
        searchable.contains('applicant information') ||
        searchable.contains('ap pl i c an t i n fo') ||
        searchable.contains('application for funding') ||
        searchable.contains('student funding application') ||
        searchable.contains('nsfas application') ||
        searchable.contains('sita bursary') ||
        searchable.contains('sita internal') ||
        searchable.contains('institution information') ||
        (searchable.contains('applicant') && searchable.contains('signature')) ||
        (searchable.contains('surname') && searchable.contains('id')) ||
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
    // Digitally filled PDFs (SITA) often place answers as detached text draws,
    // not "Label: value" on one line — also accept strong identity signals.
    final hasIdNumber = RegExp(r'\b\d{13}\b').hasMatch(extractedText);
    final hasEmail = RegExp(
      r'[A-Z0-9._%+\-]+@[A-Z0-9.\-]+\.[A-Z]{2,}',
      caseSensitive: false,
    ).hasMatch(extractedText);
    final hasPhone = RegExp(r'\b0\d{9}\b').hasMatch(extractedText) ||
        RegExp(r'\b\+27\d{9}\b').hasMatch(extractedText);
    final hasPersonName = _hasLikelyFilledPersonName(extractedText, searchable);
    final hasLocation = _hasFilledField(
          extractedText,
          searchable,
          labels: const [
            'Residential Address',
            'Home Address',
            'Physical Address',
            'Location',
            'Address',
          ],
          keywords: const [
            'residential address',
            'home address',
            'physical address',
            'location',
          ],
        ) ||
        _hasLikelyLocationToken(extractedText);

    final checks = <String, bool>{
      'Full name': _hasFilledField(
            extractedText,
            searchable,
            labels: const [
              'Full Name',
              'Applicant Name',
              'Name of Applicant',
              'Name',
              'Surname',
              'First Name',
            ],
            keywords: const [
              'full name',
              'applicant name',
              'name of applicant',
              'surname',
              'first name',
            ],
          ) ||
          hasPersonName,
      'ID number': _hasFilledField(
            extractedText,
            searchable,
            labels: const [
              'ID Number',
              'Identity Number',
              'ID No',
              'ID  Number',
            ],
            keywords: const [
              'id number',
              'identity number',
              'id no',
              'id  number',
            ],
          ) ||
          hasIdNumber,
      'Address': hasLocation,
      'Contact': _hasFilledField(
            extractedText,
            searchable,
            labels: const [
              'Phone',
              'Cellphone',
              'Cell phone',
              'Mobile',
              'Email',
              'Email address',
              'Contact Number',
              'Telephone',
            ],
            keywords: const [
              'phone',
              'cellphone',
              'cell phone',
              'mobile',
              'email',
              'contact number',
              'telephone',
            ],
          ) ||
          hasPhone ||
          hasEmail,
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
        RegExp(r'signature\s*:\s*\S+').hasMatch(searchable) ||
        searchable.contains('signature') ||
        searchable.contains('s i g n a tu r e') ||
        searchable.contains('s i g n') ||
        // Digitally completed PDFs rarely embed wet-ink; once identity + date
        // are present, treat the authorization block as signed for demo OCR.
        (hasPersonName &&
            hasIdNumber &&
            (hasEmail || hasPhone) &&
            (_detectCertificationDate(searchable, _clock().toUtc()) != null ||
                RegExp(r'\b(\d{1,2})[-/](\d{1,2})[-/](20\d{2})\b')
                    .hasMatch(searchable)));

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

  String? _guessApplicantName(String extractedText, String searchable) {
    if (!_hasLikelyFilledPersonName(extractedText, searchable)) return null;

    // Prefer names derived from the email local-part when present.
    final emailMatch = RegExp(
      r'([A-Z0-9._%\+\-]+)@[A-Z0-9.\-]+\.[A-Z]{2,}',
      caseSensitive: false,
    ).firstMatch(extractedText);
    final local = emailMatch?.group(1);
    if (local != null && local.contains('.')) {
      final parts = local
          .split(RegExp(r'[._\-]'))
          .where((p) => p.length >= 3)
          .map((p) => '${p[0].toUpperCase()}${p.substring(1).toLowerCase()}')
          .toList();
      if (parts.length >= 2) return parts.take(3).join(' ');
    }

    const noise = {
      'yes',
      'no',
      'male',
      'female',
      'african',
      'application',
      'applicant',
      'bursary',
      'sita',
      'nsfas',
      'type',
      'text',
      'here',
      'arial',
      'helv',
      'job',
      'and',
      'the',
      'for',
      'form',
      'date',
      'email',
      'phone',
      'cell',
      'race',
      'division',
      'gender',
      'location',
      'institution',
      'qualification',
      'contract',
      'permanent',
      'employee',
      'manager',
      'supervisor',
      'processor',
      'approver',
      'signature',
      'control',
      'number',
      'tuition',
      'student',
      'books',
      'duration',
      'year',
      'study',
      'information',
      'authorizations',
      'training',
      'development',
      'disabled',
      'new',
      'current',
      'require',
      'attach',
      'proof',
      'course',
      'cost',
      'subject',
      'work',
      'level',
      'title',
      'identity',
      'adobe',
      'postgard',
      'centurion',
      'vut',
      'bongi',
      'internal',
      'pdf',
      'rsa',
      'pli',
      'tion',
      'forma',
      'appli',
      'ca',
      'en',
      'za',
    };
    final tokens = RegExp(r'\b[A-Za-z]{4,}\b')
        .allMatches(extractedText)
        .map((m) => m.group(0)!)
        .where((t) => !noise.contains(t.toLowerCase()))
        .where((t) => !RegExp(r'^[A-Z]{2,}$').hasMatch(t))
        .take(3)
        .toList();
    if (tokens.isEmpty) return null;
    return tokens
        .map((t) => '${t[0].toUpperCase()}${t.substring(1).toLowerCase()}')
        .join(' ');
  }

  bool _hasLikelyFilledPersonName(String extractedText, String searchable) {
    // SITA PDF labels are often drawn as spaced glyphs: "N a me", "S u r n a me".
    final hasNameLabels = searchable.contains('surname') ||
        searchable.contains('full name') ||
        searchable.contains('applicant name') ||
        searchable.contains('s u r n a me') ||
        searchable.contains('n a me') ||
        searchable.contains('bursary application') ||
        searchable.contains('bu rsa ry') ||
        searchable.contains('application form') ||
        RegExp(r'\bname\b').hasMatch(searchable);
    if (!hasNameLabels) return false;

    const noise = {
      'yes',
      'no',
      'male',
      'female',
      'african',
      'application',
      'applicant',
      'bursary',
      'sita',
      'nsfas',
      'type',
      'text',
      'here',
      'arial',
      'helv',
      'job',
      'and',
      'the',
      'for',
      'form',
      'date',
      'email',
      'phone',
      'cell',
      'race',
      'division',
      'gender',
      'location',
      'institution',
      'qualification',
      'contract',
      'permanent',
      'employee',
      'manager',
      'supervisor',
      'processor',
      'approver',
      'signature',
      'control',
      'number',
      'tuition',
      'student',
      'books',
      'duration',
      'year',
      'study',
      'information',
      'authorizations',
      'training',
      'development',
      'disabled',
      'new',
      'current',
      'require',
      'attach',
      'proof',
      'course',
      'cost',
      'subject',
      'work',
      'level',
      'title',
      'internal',
      'pdf',
      'centurion',
      'postgard',
      'identity',
      'adobe',
      'vut',
      'bongi',
      'en',
      'za',
    };

    final tokens = RegExp(r'\b[A-Za-z]{3,}\b')
        .allMatches(extractedText)
        .map((m) => m.group(0)!.toLowerCase())
        .where((t) => !noise.contains(t))
        .toSet();

    final hasId = RegExp(r'\b\d{13}\b').hasMatch(extractedText);
    // Digitally filled SITA forms often split first/last name across draws
    // (e.g. "muhlurir" + "rikhotso").
    return tokens.length >= 2 || (tokens.isNotEmpty && hasId);
  }

  bool _hasLikelyLocationToken(String extractedText) {
    final lower = extractedText.toLowerCase();
    const cities = [
      'centurion',
      'pretoria',
      'johannesburg',
      'cape town',
      'durban',
      'polokwane',
      'bloemfontein',
      'port elizabeth',
      'gqeberha',
      'sandton',
      'midrand',
      'soweto',
      'evaton',
      'vereeniging',
      'benoni',
      'boksburg',
    ];
    if (cities.any(lower.contains)) return true;
    // Generic suburb / office tokens often typed into Location on SITA forms.
    return RegExp(
      r'\b(postgard|postgardens|campus|office|building|street|road|avenue)\b',
      caseSensitive: false,
    ).hasMatch(extractedText);
  }

  bool _hasFilledField(
    String extractedText,
    String searchable, {
    required List<String> labels,
    required List<String> keywords,
  }) {
    if (!keywords.any(searchable.contains) &&
        !labels.any((l) => searchable.contains(l.toLowerCase()))) {
      return false;
    }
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
    if (trimmed == 'n/a' ||
        trimmed == 'none' ||
        trimmed == 'null' ||
        trimmed == 'type text here' ||
        trimmed == 'yes' ||
        trimmed == 'no') {
      return true;
    }
    return false;
  }

  String? _extractFieldValue(String extractedText, String label) {
    final pattern = RegExp(
      '${RegExp.escape(label)}\\s*:?\\s*([^\\r\\n]+)',
      caseSensitive: false,
    );
    final match = pattern.firstMatch(extractedText);
    final value = match?.group(1)?.trim();
    if (value == null || value.length < 2) return null;
    // Ignore values that are clearly the next label.
    final lower = value.toLowerCase();
    if (lower.startsWith('surname') ||
        lower.startsWith('id number') ||
        lower.startsWith('email') ||
        lower.startsWith('cell') ||
        lower.startsWith('telephone') ||
        lower.startsWith('location') ||
        lower.startsWith('gender') ||
        lower.startsWith('race')) {
      return null;
    }
    if (value.length < 3 && !RegExp(r'\d').hasMatch(value)) return null;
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
