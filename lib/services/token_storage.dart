import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// JWT access/refresh tokens, kept in the platform keystore/keychain.
class TokenStorage {
  TokenStorage._();

  static const _storage = FlutterSecureStorage();
  static const _kAccess = 'access_token';
  static const _kRefresh = 'refresh_token';
  static const _kExpiresAt = 'access_expires_at';

  static Future<void> save({
    required String accessToken,
    required String refreshToken,
    required int expiresInSeconds,
  }) async {
    final expiresAt = DateTime.now().add(Duration(seconds: expiresInSeconds));
    await _storage.write(key: _kAccess, value: accessToken);
    await _storage.write(key: _kRefresh, value: refreshToken);
    await _storage.write(key: _kExpiresAt, value: expiresAt.toIso8601String());
  }

  static Future<String?> accessToken() => _storage.read(key: _kAccess);

  static Future<String?> refreshToken() => _storage.read(key: _kRefresh);

  static Future<DateTime?> accessExpiresAt() async {
    final v = await _storage.read(key: _kExpiresAt);
    return v == null ? null : DateTime.tryParse(v);
  }

  static Future<void> clear() async {
    await _storage.delete(key: _kAccess);
    await _storage.delete(key: _kRefresh);
    await _storage.delete(key: _kExpiresAt);
  }
}
