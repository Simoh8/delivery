import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:delivery/constants/app_constants.dart';
import 'package:delivery/models/lifecycle_meta.dart';
import 'package:delivery/services/api_client.dart';
import 'package:delivery/services/session_manager.dart';

/// Fetches and caches get_lifecycle_meta per rider. Refreshed after login
/// and on app start; cleared on logout with the rest of the session.
class LifecycleMetaService {
  LifecycleMetaService._();

  static String? _memoryKey;
  static LifecycleMeta? _memory;

  /// The cached rules for the logged-in rider, or null if never fetched.
  static Future<LifecycleMeta?> cached() async {
    final key = await SessionManager.lifecycleMetaKey();
    if (key == null) return null;
    if (_memoryKey == key && _memory != null) return _memory;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(key);
    if (raw == null) return null;
    try {
      return _remember(key, LifecycleMeta.fromJson(jsonDecode(raw) as Map<String, dynamic>));
    } catch (_) {
      return null;
    }
  }

  /// Fetches the rules and caches them. Returns null on any failure; callers
  /// fall back to the cache or to each job's allowed_actions.
  static Future<LifecycleMeta?> refresh() async {
    try {
      final key = await SessionManager.lifecycleMetaKey();
      if (key == null) return null;
      final body = await ApiClient.rider(() => ApiClient.get(AppConstants.lifecycleMetaEndpoint));
      final msg = body['message'];
      if (msg is! Map || msg['ok'] != true || msg['data'] is! Map) return null;
      final data = Map<String, dynamic>.from(msg['data'] as Map);
      final meta = LifecycleMeta.fromJson(data);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, jsonEncode(data));
      return _remember(key, meta);
    } catch (_) {
      return null;
    }
  }

  /// Cached rules, fetching them if there are none yet.
  static Future<LifecycleMeta?> get() async => await cached() ?? await refresh();

  static LifecycleMeta _remember(String key, LifecycleMeta meta) {
    _memoryKey = key;
    return _memory = meta;
  }
}
