import 'package:delivery/models/order.dart';

/// When to share location: only while the rider holds goods.
class TrackingRules {
  TrackingRules._();

  /// Statuses where the goods are with the rider.
  static const holdingStatuses = {'Out for Delivery', 'Arrived', 'Failed'};

  /// Statuses update_location accepts a `delivery_job` for (§13).
  static const gpsLogStatuses = {'Out for Delivery', 'Arrived'};

  /// The rider holds this job's goods: on the road, at the customer, after a
  /// failed attempt, or undelivered items after a partial delivery.
  static bool holdsGoods(OrderItemModel job) => holdingStatuses.contains(job.status) || job.hasPendingReturn;

  static bool shouldTrack(Iterable<OrderItemModel> jobs) => jobs.any(holdsGoods);

  /// The job to attach points to: an Arrived job first, else the Out for
  /// Delivery job that comes first by stop number, then scheduled time. Null
  /// when only Failed or pending-return goods are held (points then update the
  /// rider's last location only).
  static OrderItemModel? gpsJob(Iterable<OrderItemModel> jobs) {
    final arrived = jobs.where((j) => j.status == 'Arrived').toList();
    if (arrived.isNotEmpty) return _first(arrived);
    final onRoad = jobs.where((j) => j.status == 'Out for Delivery').toList();
    return onRoad.isEmpty ? null : _first(onRoad);
  }

  static OrderItemModel _first(List<OrderItemModel> jobs) {
    jobs.sort((a, b) {
      final sa = a.stopSequence, sb = b.stopSequence;
      if (sa != null && sb != null && sa != sb) return sa.compareTo(sb);
      if (sa != null && sb == null) return -1;
      if (sa == null && sb != null) return 1;
      return a.orderTime.compareTo(b.orderTime);
    });
    return jobs.first;
  }
}
