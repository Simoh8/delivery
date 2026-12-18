import 'package:delivery/constants/app_constants.dart';
import 'package:delivery/services/api_client.dart';
import 'package:delivery/services/completion_service.dart';
import 'package:delivery/services/lifecycle_meta_service.dart';
import 'package:delivery/services/outbox.dart';
import 'package:delivery/services/session_manager.dart';
import 'package:delivery/services/token_storage.dart';
import 'package:delivery/services/tracking_service.dart';

class AuthService {
  AuthService._();

  /// Logs in with JWT and checks the account is a rider.
  ///
  /// Throws [ApiException] with a user-facing message on failure. A
  /// non-rider account is logged straight back out (its refresh token is
  /// revoked) and refused.
  static Future<void> login(String usr, String password) async {
    OtpSendMemory.shared.clear();
    await TrackingService.instance.reset();
    await Outbox.instance.clearAll();
    await SessionManager.clearAll();

    final body = await ApiClient.postPublic(AppConstants.loginEndpoint, {
      'usr': usr,
      'passwd': password,
      'use_jwt': 1,
      'device_info': 'Delivery rider app',
    });
    final msg = body['message'];
    if (msg is! Map || msg['success_key'] != 1 || msg['data'] is! Map) {
      throw ApiException((msg is Map ? msg['message'] : null)?.toString() ?? 'Login failed.');
    }
    final data = msg['data'] as Map;
    await TokenStorage.save(
      accessToken: data['access_token'] as String,
      refreshToken: data['refresh_token'] as String,
      expiresInSeconds: (data['expires_in'] as num?)?.toInt() ?? 900,
    );

    try {
      final profile = await ApiClient.get(AppConstants.myProfileEndpoint);
      final p = profile['message'];
      if (p is! Map || p['success_key'] != 1) {
        throw ApiException("This account isn't set up as a rider.", statusCode: 403);
      }
    } on ApiException catch (e) {
      await logout();
      if (e.statusCode == 403) {
        throw ApiException("This account isn't set up as a rider.", statusCode: 403);
      }
      rethrow;
    } catch (_) {
      await logout();
      rethrow;
    }

    await SessionManager.saveIdentity(
      username: (data['username'] ?? usr).toString(),
      email: (data['email'] ?? usr).toString(),
    );

    // Best effort: a failure here doesn't block login (job detail falls back
    // to each job's allowed_actions and fetches the rules again later).
    await LifecycleMetaService.refresh();
  }

  /// Revokes the refresh token on the server (best effort), then clears
  /// tokens, the cached user and cached deliveries.
  static Future<void> logout() async {
    final refreshToken = await TokenStorage.refreshToken();
    if (refreshToken != null) {
      try {
        await ApiClient.postPublic(AppConstants.logoutEndpoint, {'refresh_token_str': refreshToken});
      } catch (_) {
        // Offline or server error: still clear everything locally.
      }
    }
    OtpSendMemory.shared.clear();
    await TrackingService.instance.reset();
    await Outbox.instance.clearAll();
    await SessionManager.clearAll();
  }
}
