import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:delivery/models/user_info.dart';
import 'package:delivery/services/token_storage.dart';

/// Non-secret session data (who is logged in, cached profile and jobs).
/// Tokens live in [TokenStorage].
class SessionManager {
  static const _keyUsername = 'username';
  static const _keyEmail = 'email';
  static const _keyUserInfo = 'user_info';
  static const _jobsCachePrefix = 'cached_jobs_';
  static const _metaCachePrefix = 'lifecycle_meta_';

  // Written by older app versions; removed on logout.
  static const _legacyKeys = ['sid', 'api_key', 'api_secret', 'cached_assigned_orders'];

  static Future<void> saveIdentity({required String username, required String email}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyUsername, username);
    await prefs.setString(_keyEmail, email);
  }

  static Future<String?> currentEmail() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyEmail);
  }

  /// Logged in = we know the user and still hold a refresh token.
  static Future<bool> isLoggedIn() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getString(_keyEmail) == null) return false;
    return (await TokenStorage.refreshToken()) != null;
  }

  /// Save user profile to local storage
  static Future<void> saveUserInfo(UserInfo user) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyUserInfo, jsonEncode(user.toJson()));
  }

  /// Retrieve user profile from local cache
  static Future<UserInfo?> getUser() async {
    final prefs = await SharedPreferences.getInstance();
    final userJson = prefs.getString(_keyUserInfo);
    if (userJson == null) return null;
    return UserInfo.fromJson(jsonDecode(userJson));
  }

  static Future<bool> hasUserInfo() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.containsKey(_keyUserInfo);
  }

  static Future<void> clearUserInfo() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_keyUserInfo);
  }

  /// Cache key for the current user's job list (null if nobody is logged in).
  static Future<String?> jobsCacheKey() async {
    final email = await currentEmail();
    return email == null ? null : '$_jobsCachePrefix$email';
  }

  /// Cache key for the current user's lifecycle rules (null if nobody is
  /// logged in).
  static Future<String?> lifecycleMetaKey() async {
    final email = await currentEmail();
    return email == null ? null : '$_metaCachePrefix$email';
  }

  /// Clears tokens, identity, cached profile, cached lifecycle rules and
  /// every cached job list.
  static Future<void> clearAll() async {
    await TokenStorage.clear();
    final prefs = await SharedPreferences.getInstance();
    for (final key in prefs.getKeys().toList()) {
      if (key.startsWith(_jobsCachePrefix) || key.startsWith(_metaCachePrefix)) await prefs.remove(key);
    }
    for (final key in [_keyUsername, _keyEmail, _keyUserInfo, ..._legacyKeys]) {
      await prefs.remove(key);
    }
  }
}
