import 'package:delivery/services/api_client.dart';

/// Kept for existing callers (profile page). New code should use [ApiClient].
class ApiService {
  static Future<Map<String, dynamic>> get(String endpoint) => ApiClient.get(endpoint);

  /// Authenticated POST. Never retried automatically.
  static Future<Map<String, dynamic>> post(String endpoint, Map<String, dynamic> body) =>
      ApiClient.post(endpoint, body);
}
