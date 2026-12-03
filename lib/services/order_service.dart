import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:delivery/constants/app_constants.dart';
import 'package:delivery/models/order.dart';
import 'package:delivery/services/api_client.dart';
import 'package:delivery/services/session_manager.dart';

class OrderService {
  /// The logged-in rider's Delivery Jobs (rider_api.get_my_deliveries).
  ///
  /// On a network error, falls back to this user's cached list. Never falls
  /// back on auth errors, and never shows another user's cache.
  static Future<List<OrderItemModel>> getAssignedOrders() async {
    final cacheKey = await SessionManager.jobsCacheKey();
    if (cacheKey == null) throw SessionExpiredException();

    try {
      final body = await ApiClient.get(AppConstants.myDeliveriesEndpoint, query: {'limit': '100'});
      final msg = body['message'];
      if (msg is! Map || msg['success_key'] != 1 || msg['data'] is! List) {
        throw ApiException((msg is Map ? msg['message'] : null)?.toString() ?? 'Unexpected response.');
      }
      final jobs = (msg['data'] as List).cast<Map<String, dynamic>>();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(cacheKey, jsonEncode(jobs));
      return jobs.map(OrderItemModel.fromDeliveryJob).toList();
    } on ApiException catch (e) {
      if (e.isAuthError) rethrow;
      return _fromCache(cacheKey, e);
    } catch (e) {
      return _fromCache(cacheKey, e);
    }
  }

  static Future<List<OrderItemModel>> _fromCache(String cacheKey, Object error) async {
    final prefs = await SharedPreferences.getInstance();
    final cached = prefs.getString(cacheKey);
    if (cached == null) throw error;
    return (jsonDecode(cached) as List)
        .cast<Map<String, dynamic>>()
        .map(OrderItemModel.fromDeliveryJob)
        .toList();
  }
}
