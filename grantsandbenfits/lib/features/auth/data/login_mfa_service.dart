import 'dart:convert';
import 'dart:math';

import 'package:grantsandbenfits/core/security/input_validator.dart';
import 'package:grantsandbenfits/core/security/password_hasher.dart';
import 'package:grantsandbenfits/core/storage/secure_store.dart';
import 'package:grantsandbenfits/core/storage/storage_keys.dart';

/// Issues and verifies a second-factor login OTP stored on-device.
/// Used after password authentication for both local and Firebase modes.
class LoginMfaService {
  LoginMfaService({
    required SecureStore store,
    required PasswordHasher hasher,
    Random? random,
  }) : _store = store,
       _hasher = hasher,
       _random = random ?? Random.secure();

  static const _ttl = Duration(minutes: 10);

  final SecureStore _store;
  final PasswordHasher _hasher;
  final Random _random;

  Future<String> issueChallenge(String email) async {
    final normalized = InputValidator.normalizeEmail(email);
    final code = (_random.nextInt(900000) + 100000).toString();
    await _store.write(
      StorageKeys.mfaChallenge(normalized),
      jsonEncode({
        'codeHash': _hasher.hash(code),
        'expiresAt': DateTime.now().toUtc().add(_ttl).toIso8601String(),
      }),
    );
    await _store.write(StorageKeys.mfaPendingEmail, normalized);
    return code;
  }

  Future<void> verifyChallenge({
    required String email,
    required String code,
  }) async {
    final normalized = InputValidator.normalizeEmail(email);
    final key = StorageKeys.mfaChallenge(normalized);
    final raw = await _store.read(key);
    if (raw == null || raw.isEmpty) {
      throw const MfaException('That MFA code is incorrect or has expired.');
    }
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw const MfaException('That MFA code is incorrect or has expired.');
    }
    final hash = decoded['codeHash'];
    final expiresRaw = decoded['expiresAt'];
    final expires = expiresRaw is String ? DateTime.tryParse(expiresRaw) : null;
    if (hash is! String ||
        expires == null ||
        DateTime.now().toUtc().isAfter(expires.toUtc())) {
      await _store.delete(key);
      throw const MfaException('That MFA code is incorrect or has expired.');
    }
    if (!_hasher.verify(code.trim(), hash)) {
      throw const MfaException('That MFA code is incorrect or has expired.');
    }
    await _store.delete(key);
    await _store.delete(StorageKeys.mfaPendingEmail);
  }

  Future<void> clearPending() async {
    final pending = await _store.read(StorageKeys.mfaPendingEmail);
    if (pending != null && pending.isNotEmpty) {
      await _store.delete(StorageKeys.mfaChallenge(pending));
    }
    await _store.delete(StorageKeys.mfaPendingEmail);
  }
}

class MfaException implements Exception {
  const MfaException(this.message);

  final String message;

  @override
  String toString() => message;
}
