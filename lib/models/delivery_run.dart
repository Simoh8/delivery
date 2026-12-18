import 'package:delivery/models/order.dart';
import 'package:delivery/utils/money.dart';

/// A Delivery Run from rider_api.get_my_runs: several jobs for one rider and
/// vehicle, delivered stop by stop.
class DeliveryRun {
  final String id;
  final String date;
  final String status;
  final String? vehicle;
  final String? currency;
  final int totalStops;
  final int delivered;
  final int failed;
  final int remaining;

  /// What's left to collect over the remaining stops.
  final double codTotal;

  /// Full jobs, in stop order.
  final List<OrderItemModel> stops;

  const DeliveryRun({
    required this.id,
    required this.date,
    required this.status,
    this.vehicle,
    this.currency,
    required this.totalStops,
    required this.delivered,
    required this.failed,
    required this.remaining,
    required this.codTotal,
    required this.stops,
  });

  factory DeliveryRun.fromJson(Map<String, dynamic> j) {
    final rows = (j['stops'] as List<dynamic>? ?? [])
        .whereType<Map>()
        .map((s) => OrderItemModel.fromDeliveryJob(Map<String, dynamic>.from(s)))
        .toList();
    final vehicle = (j['vehicle_plate'] ?? j['vehicle'])?.toString();
    return DeliveryRun(
      id: (j['run'] ?? j['batch_id'] ?? '').toString(),
      date: j['date']?.toString() ?? '',
      status: j['status']?.toString() ?? '',
      vehicle: vehicle == null || vehicle.isEmpty ? null : vehicle,
      currency: j['currency']?.toString(),
      totalStops: _int(j['total_stops']) ?? rows.length,
      delivered: _int(j['delivered']) ?? 0,
      failed: _int(j['failed']) ?? 0,
      remaining: _int(j['remaining']) ?? 0,
      codTotal: (j['cod_total'] as num?)?.toDouble() ?? 0,
      stops: sortStops(rows),
    );
  }

  static int? _int(dynamic v) => v is num ? v.toInt() : null;

  /// By stop_sequence (gaps are fine); stops without one go last, in the
  /// order received.
  static List<OrderItemModel> sortStops(List<OrderItemModel> stops) {
    final indexed = stops.asMap().entries.toList()
      ..sort((a, b) {
        final sa = a.value.stopSequence, sb = b.value.stopSequence;
        if (sa != null && sb != null && sa != sb) return sa.compareTo(sb);
        if (sa == null && sb != null) return 1;
        if (sa != null && sb == null) return -1;
        return a.key.compareTo(b.key);
      });
    return [for (final e in indexed) e.value];
  }

  /// In Progress first, then Assigned, then today's Completed; the server's
  /// order is kept within each group.
  static List<DeliveryRun> ordered(List<DeliveryRun> runs) {
    int rank(DeliveryRun r) => switch (r.status) {
          'In Progress' => 0,
          'Assigned' => 1,
          'Completed' => 2,
          _ => 3,
        };
    final indexed = runs.asMap().entries.toList()
      ..sort((a, b) {
        final byRank = rank(a.value).compareTo(rank(b.value));
        return byRank != 0 ? byRank : a.key.compareTo(b.key);
      });
    return [for (final e in indexed) e.value];
  }

  /// The same run with its stops transformed (e.g. queued actions applied).
  DeliveryRun withStops(List<OrderItemModel> Function(List<OrderItemModel>) f) => DeliveryRun(
        id: id,
        date: date,
        status: status,
        vehicle: vehicle,
        currency: currency,
        totalStops: totalStops,
        delivered: delivered,
        failed: failed,
        remaining: remaining,
        codTotal: codTotal,
        stops: f(stops),
      );

  String get progressLabel => '$delivered of $totalStops delivered';

  /// Finished stops (delivered or failed) as a fraction, for the progress bar.
  double get progress => totalStops <= 0 ? 0 : ((delivered + failed) / totalStops).clamp(0, 1).toDouble();

  String get codLabel => formatMoney(codTotal, currency);
}
