import 'package:grantsandbenfits/features/auth/domain/entities/app_user.dart';
import 'package:grantsandbenfits/features/auth/domain/entities/auth_session.dart';

abstract interface class AuthRemoteDataSource {
  bool get issuesOutOfBandCodes;

  Stream<AppUser?> watch();

  /// Password step only. Local mode does not open a session until MFA is confirmed.
  Future<AuthSession> signInWithEmail({
    required String email,
    required String password,
  });

  Future<AppUser> confirmMfaLogin({
    required String email,
    required String code,
  });

  Future<String?> resendMfaCode({required String email});

  Future<AuthSession> signUpWithEmail({
    required String name,
    required String email,
    required String password,
    required bool popiaConsent,
  });

  Future<AppUser> signInWithGoogle();

  Future<String?> sendPasswordReset({required String email});

  Future<void> confirmPasswordReset({
    required String email,
    required String code,
    required String newPassword,
  });

  Future<String?> sendEmailVerification();

  Future<AppUser> confirmEmailVerification({required String code});

  Future<void> signOut();
}
