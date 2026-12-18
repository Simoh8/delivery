import 'package:delivery/constants/app_constants.dart';
import 'package:delivery/models/delivery_run.dart';
import 'package:delivery/models/order.dart';
import 'package:delivery/services/api_client.dart';
import 'package:delivery/services/lifecycle_meta_service.dart';
import 'package:delivery/services/outbox.dart';

class RunService {
  RunService._();

  /// The rider's Assigned and In Progress runs, plus today's Completed ones
  /// (rider_api.get_my_runs), in display order.
  static Future<List<DeliveryRun>> getMyRuns() async {
    final body = await ApiClient.rider(() => ApiClient.get(AppConstants.myRunsEndpoint));
    final msg = body['message'];
    if (msg is! Map || msg['ok'] != true || msg['data'] is! List) {
      throw ApiException('Unexpected response — try again');
    }
    final meta = await LifecycleMetaService.cached();
    return DeliveryRun.ordered([
      for (final r in msg['data'] as List)
        if (r is Map) DeliveryRun.fromJson(Map<String, dynamic>.from(r)).withStops(
              (stops) => Outbox.instance.applyPending(stops, actionResults: meta?.actionResults),
            ),
    ]);
  }

  /// Jobs that aren't a stop on any of [runs]. With no runs (not loaded, or
  /// loading failed) every job is returned, so nothing goes missing.
  static List<OrderItemModel> standaloneJobs(List<OrderItemModel> jobs, List<DeliveryRun>? runs) {
    if (runs == null) return jobs;
    final onRuns = {for (final r in runs) ...r.stops.map((s) => s.id)};
    return jobs.where((j) => !onRuns.contains(j.id)).toList();
  }
}
