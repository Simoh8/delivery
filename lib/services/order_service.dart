import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:delivery/constants/app_constants.dart';
import 'package:delivery/constants/job_status.dart';
import 'package:delivery/models/order.dart';
import 'package:delivery/services/api_client.dart';
import 'package:delivery/services/lifecycle_meta_service.dart';
import 'package:delivery/services/outbox.dart';
import 'package:delivery/services/session_manager.dart';
import 'package:delivery/services/tracking_service.dart';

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
      Outbox.instance.kick();
      return _track(await _withPending(jobs.map(OrderItemModel.fromDeliveryJob).toList()));
    } on ApiException catch (e) {
      if (e.isAuthError) rethrow;
      return _fromCache(cacheKey, e);
    } catch (e) {
      return _fromCache(cacheKey, e);
    }
  }

  /// One of the rider's jobs, fresh from the server (never from the cache).
  /// Null when the job is no longer in the rider's list.
  static Future<OrderItemModel?> fetchJob(String id) async {
    final body = await ApiClient.rider(
      () => ApiClient.get(AppConstants.myDeliveriesEndpoint, query: {'limit': '100'}),
    );
    final msg = body['message'];
    if (msg is! Map || msg['success_key'] != 1 || msg['data'] is! List) {
      throw ApiException('Unexpected response — try again');
    }
    for (final row in msg['data'] as List) {
      if (row is Map && row['name'] == id) {
        return OrderItemModel.fromDeliveryJob(Map<String, dynamic>.from(row));
      }
    }
    return null;
  }

  static Future<List<OrderItemModel>> _fromCache(String cacheKey, Object error) async {
    final prefs = await SharedPreferences.getInstance();
    final cached = prefs.getString(cacheKey);
    if (cached == null) throw error;
    return _track(await _withPending((jsonDecode(cached) as List)
        .cast<Map<String, dynamic>>()
        .map(OrderItemModel.fromDeliveryJob)
        .toList()));
  }

  /// Applies actions still waiting in the outbox, then sorts.
  static Future<List<OrderItemModel>> _withPending(List<OrderItemModel> jobs) async {
    final meta = await LifecycleMetaService.cached();
    return sortForRider(Outbox.instance.applyPending(jobs, actionResults: meta?.actionResults));
  }

  /// Location sharing follows the rider's jobs.
  static List<OrderItemModel> _track(List<OrderItemModel> jobs) {
    TrackingService.instance.updateJobs(jobs);
    return jobs;
  }

  /// Jobs whose undelivered items the rider still has, and how many units.
  static ({List<OrderItemModel> jobs, double units}) pendingReturns(List<OrderItemModel> jobs) {
    final pending = jobs.where((j) => j.hasPendingReturn).toList();
    final units = pending.expand((j) => j.lines).fold<double>(0, (n, l) => n + l.undeliveredQty);
    return (jobs: pending, units: units);
  }

  /// Active jobs first, in [JobStatus.activeOrder] and earliest first; then
  /// everything else, newest first.
  static List<OrderItemModel> sortForRider(List<OrderItemModel> jobs) {
    const active = JobStatus.activeOrder;
    int rank(OrderItemModel j) {
      // Undelivered items still with the rider rank like a Failed job.
      final i = active.indexOf(j.hasPendingReturn ? 'Failed' : j.status);
      return i < 0 ? active.length : i;
    }

    return [...jobs]..sort((a, b) {
        final ra = rank(a), rb = rank(b);
        if (ra != rb) return ra.compareTo(rb);
        return ra < active.length ? a.orderTime.compareTo(b.orderTime) : b.orderTime.compareTo(a.orderTime);
      });
  }
}
