import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'package:delivery/constants/app_constants.dart';
import 'package:delivery/services/session_manager.dart';
import 'package:delivery/services/token_storage.dart';

class ApiException implements Exception {
  final int? statusCode;
  final String message;

  /// The rider API's `error` code (e.g. `on_delivery`), when the body has one.
  /// Branch on this, never on [message].
  final String? code;

  /// The rider API's error body (the `message` map), holding extras such as
  /// `job` or `jobs`.
  final Map<String, dynamic>? details;

  ApiException(this.message, {this.statusCode, this.code, this.details});

  bool get isAuthError => statusCode == 401 || statusCode == 403;

  @override
  String toString() => message;
}

/// The session can't be renewed (refresh failed); the user has been logged out.
class SessionExpiredException extends ApiException {
  SessionExpiredException() : super('Your session has expired. Please log in again.', statusCode: 401);
}

/// HTTP client for the Frappe backend.
///
/// - Sends `Authorization: Bearer <access token>`.
/// - Refreshes the access token shortly before it expires, and once on a 401.
///   Only one refresh runs at a time; concurrent callers share it.
/// - Replays a GET once after a successful refresh. POSTs are never replayed
///   or retried: the caller gets an error and decides.
/// - Retries GETs (only) on timeouts and connection errors.
/// - If the refresh fails, clears the session and calls [onSessionExpired].
class ApiClient {
  ApiClient._();

  static const _timeout = Duration(seconds: 15);
  static const _uploadTimeout = Duration(seconds: 60);
  static const _getRetries = 2;
  static const _refreshMargin = Duration(seconds: 60);

  /// Set by the app to navigate to the login screen.
  static void Function()? onSessionExpired;

  static Future<bool>? _refreshing;

  // --- public API -------------------------------------------------------

  static Future<Map<String, dynamic>> get(String path, {Map<String, String>? query}) async {
    final uri = AppConstants.uri(path, query);
    var response = await _withGetRetry(() async => http.get(uri, headers: await _authHeaders()));
    if (response.statusCode == 401) {
      if (!await _refreshOnce()) throw await _expire();
      response = await _withGetRetry(() async => http.get(uri, headers: await _authHeaders()));
      if (response.statusCode == 401) throw await _expire();
    }
    return _decode(response);
  }

  static Future<Map<String, dynamic>> post(String path, Map<String, dynamic> body) async {
    final uri = AppConstants.uri(path);
    final response = await http
        .post(uri, headers: await _authHeaders(), body: jsonEncode(body))
        .timeout(_timeout);
    if (response.statusCode == 401) {
      // Renew the session so the user's next try works, but never resend.
      if (!await _refreshOnce()) throw await _expire();
      throw ApiException('Your session was renewed. Please try again.', statusCode: 401);
    }
    return _decode(response);
  }

  /// Multipart POST for file uploads, reporting upload progress (0..1). Sent
  /// once: on a 401 the session is renewed and the caller gets an error to
  /// retry, like [post].
  static Future<Map<String, dynamic>> postMultipart(
    String path, {
    required Map<String, String> fields,
    required String fileField,
    required List<int> bytes,
    required String filename,
    void Function(double progress)? onProgress,
  }) async {
    final headers = await _authHeaders()
      ..remove('Content-Type');
    final request = _ProgressMultipartRequest('POST', AppConstants.uri(path), onProgress)
      ..headers.addAll(headers)
      ..fields.addAll(fields)
      ..files.add(http.MultipartFile.fromBytes(fileField, bytes, filename: filename));
    final streamed = await request.send().timeout(_uploadTimeout);
    final response = await http.Response.fromStream(streamed).timeout(_uploadTimeout);
    if (response.statusCode == 401) {
      if (!await _refreshOnce()) throw await _expire();
      throw ApiException('Your session was renewed. Please try again.', statusCode: 401);
    }
    return _decode(response);
  }

  /// POST without a token (login, refresh, logout). Sent once, never retried.
  static Future<Map<String, dynamic>> postPublic(String path, Map<String, dynamic> body) async {
    final response = await http
        .post(AppConstants.uri(path), headers: _jsonHeaders, body: jsonEncode(body))
        .timeout(_timeout);
    return _decode(response);
  }

  /// Wraps a rider_api call. A 403 without a rider error code means the
  /// request carried no token (an app bug, per the contract), so the rider
  /// is sent back to log in.
  static Future<Map<String, dynamic>> rider(Future<Map<String, dynamic>> Function() send) async {
    try {
      return await send();
    } on ApiException catch (e) {
      if (e.statusCode == 403 && e.code == null) throw await _expire();
      rethrow;
    }
  }

  // --- tokens -------------------------------------------------------------

  static const _jsonHeaders = {
    'Content-Type': 'application/json',
    'Accept': 'application/json',
  };

  static Future<Map<String, String>> _authHeaders() async {
    final expiresAt = await TokenStorage.accessExpiresAt();
    if (expiresAt != null && DateTime.now().isAfter(expiresAt.subtract(_refreshMargin))) {
      if (!await _refreshOnce()) throw await _expire();
    }
    final token = await TokenStorage.accessToken();
    if (token == null) throw await _expire();
    return {..._jsonHeaders, 'Authorization': 'Bearer $token'};
  }

  static Future<bool> _refreshOnce() {
    return _refreshing ??= _refresh().whenComplete(() => _refreshing = null);
  }

  static Future<bool> _refresh() async {
    final refreshToken = await TokenStorage.refreshToken();
    if (refreshToken == null) return false;
    try {
      // The server rotates the refresh token, so this is sent exactly once.
      final body = await postPublic(AppConstants.refreshEndpoint, {'refresh_token_str': refreshToken});
      final msg = body['message'];
      if (msg is! Map || msg['success_key'] != 1) return false;
      final data = msg['data'] as Map;
      await TokenStorage.save(
        accessToken: data['access_token'] as String,
        refreshToken: data['refresh_token'] as String,
        expiresInSeconds: (data['expires_in'] as num?)?.toInt() ?? 900,
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<SessionExpiredException> _expire() async {
    await SessionManager.clearAll();
    onSessionExpired?.call();
    return SessionExpiredException();
  }

  // --- helpers ------------------------------------------------------------

  static Future<http.Response> _withGetRetry(Future<http.Response> Function() send) async {
    var attempt = 0;
    while (true) {
      try {
        return await send().timeout(_timeout);
      } on TimeoutException {
        if (++attempt > _getRetries) rethrow;
      } on http.ClientException {
        if (++attempt > _getRetries) rethrow;
      }
      await Future.delayed(Duration(milliseconds: 500 * attempt));
    }
  }

  static Map<String, dynamic> _decode(http.Response response) {
    Map<String, dynamic> data;
    try {
      final decoded = jsonDecode(response.body);
      data = decoded is Map<String, dynamic> ? decoded : {'message': decoded};
    } catch (_) {
      data = {};
    }
    if (response.statusCode >= 200 && response.statusCode < 300) return data;
    final msg = data['message'];
    final details = msg is Map ? Map<String, dynamic>.from(msg) : null;
    final code = details?['error'];
    throw ApiException(
      _errorMessage(data, response.statusCode),
      statusCode: response.statusCode,
      code: code is String ? code : null,
      details: details,
    );
  }

  /// Best-effort readable message from a Frappe error response.
  static String _errorMessage(Map<String, dynamic> data, int status) {
    final msg = data['message'];
    if (msg is Map && msg['message'] is String) return msg['message'] as String;
    if (msg is String && msg.isNotEmpty) return msg;
    final serverMessages = data['_server_messages'];
    if (serverMessages is String) {
      try {
        final list = jsonDecode(serverMessages) as List;
        if (list.isNotEmpty) {
          final first = jsonDecode(list.first as String);
          if (first is Map && first['message'] != null) {
            return first['message'].toString().replaceAll(RegExp(r'<[^>]*>'), '');
          }
        }
      } catch (_) {}
    }
    return 'Request failed ($status)';
  }
}

/// A multipart request that reports how much of its body has been handed to
/// the connection.
class _ProgressMultipartRequest extends http.MultipartRequest {
  _ProgressMultipartRequest(super.method, super.url, this.onProgress);

  final void Function(double progress)? onProgress;

  @override
  http.ByteStream finalize() {
    final body = super.finalize();
    final total = contentLength;
    var sent = 0;
    return http.ByteStream(body.transform(StreamTransformer.fromHandlers(
      handleData: (List<int> chunk, EventSink<List<int>> sink) {
        sent += chunk.length;
        if (total > 0) onProgress?.call(sent / total);
        sink.add(chunk);
      },
    )));
  }
}
