import 'package:flutter_test/flutter_test.dart';

import 'package:delivery/models/delivery_run.dart';
import 'package:delivery/models/order.dart';
import 'package:delivery/services/run_service.dart';
import 'package:delivery/utils/money.dart';

Map<String, dynamic> stop(String name, int? seq, {String status = 'Assigned', double cod = 0}) => {
      'name': name,
      'stop_sequence': seq,
      'delivery_batch': 'DB-1',
      'status': status,
      'customer_name': 'Customer $name',
      'cod_expected': cod,
      'allowed_actions': ['accept', 'reject'],
      'otp_required': true,
      'items': [],
    };

Map<String, dynamic> run(String id, String status, {List<Map<String, dynamic>> stops = const [], Map<String, dynamic> extra = const {}}) => {
      'run': id,
      'batch_id': id,
      'date': '2026-12-12',
      'status': status,
      'vehicle': 'KDA 123A',
      'vehicle_plate': 'KDA 123A',
      'total_stops': 5,
      'delivered': 2,
      'failed': 1,
      'remaining': 2,
      'cod_total': 2300.0,
      'stops': stops,
      ...extra,
    };

void main() {
  group('DeliveryRun', () {
    test('parses the run and its stops as full jobs', () {
      final r = DeliveryRun.fromJson(run('DB-1', 'In Progress', stops: [stop('DJ-1', 1, cod: 1150)]));
      expect(r.id, 'DB-1');
      expect(r.status, 'In Progress');
      expect(r.vehicle, 'KDA 123A');
      expect(r.stops.single.id, 'DJ-1');
      expect(r.stops.single.stopSequence, 1);
      expect(r.stops.single.deliveryBatch, 'DB-1');
      expect(r.stops.single.allowedActions, ['accept', 'reject']);
      expect(r.stops.single.codLabel, 'KES 1,150.00');
    });

    test('stops sort by stop_sequence, gaps allowed, missing ones last', () {
      final r = DeliveryRun.fromJson(run('DB-1', 'Assigned', stops: [
        stop('c', 7),
        stop('x', null),
        stop('a', 1),
        stop('b', 4),
      ]));
      expect(r.stops.map((s) => s.id), ['a', 'b', 'c', 'x']);
    });

    test('progress: label from delivered, bar from delivered + failed', () {
      final r = DeliveryRun.fromJson(run('DB-1', 'In Progress'));
      expect(r.progressLabel, '2 of 5 delivered');
      expect(r.progress, closeTo(0.6, 1e-9));
    });

    test('progress with no stops is zero, and never above one', () {
      expect(DeliveryRun.fromJson(run('DB-1', 'Assigned', extra: {'total_stops': 0, 'delivered': 0, 'failed': 0})).progress, 0);
      expect(DeliveryRun.fromJson(run('DB-1', 'Completed', extra: {'total_stops': 2, 'delivered': 3, 'failed': 0})).progress, 1);
    });

    test('runs: In Progress, then Assigned, then Completed; server order within each', () {
      final ordered = DeliveryRun.ordered([
        DeliveryRun.fromJson(run('done', 'Completed')),
        DeliveryRun.fromJson(run('a1', 'Assigned')),
        DeliveryRun.fromJson(run('p1', 'In Progress')),
        DeliveryRun.fromJson(run('a2', 'Assigned')),
      ]);
      expect(ordered.map((r) => r.id), ['p1', 'a1', 'a2', 'done']);
    });

    test('amount to collect uses the API currency, else KES', () {
      expect(DeliveryRun.fromJson(run('DB-1', 'Assigned')).codLabel, 'KES 2,300.00');
      expect(DeliveryRun.fromJson(run('DB-1', 'Assigned', extra: {'currency': 'UGX'})).codLabel, 'UGX 2,300.00');
    });
  });

  test('standalone jobs exclude run stops; without runs, every job shows', () {
    final jobs = [
      OrderItemModel.fromDeliveryJob({'name': 'DJ-1', 'status': 'Assigned'}),
      OrderItemModel.fromDeliveryJob({'name': 'DJ-2', 'status': 'Assigned'}),
    ];
    final runs = [DeliveryRun.fromJson(run('DB-1', 'Assigned', stops: [stop('DJ-1', 1)]))];
    expect(RunService.standaloneJobs(jobs, runs).map((j) => j.id), ['DJ-2']);
    expect(RunService.standaloneJobs(jobs, null).map((j) => j.id), ['DJ-1', 'DJ-2']);
    expect(RunService.standaloneJobs(jobs, const []).map((j) => j.id), ['DJ-1', 'DJ-2']);
  });

  group('money', () {
    test('thousands separators and two decimals; KES when no currency', () {
      expect(formatMoney(2300), 'KES 2,300.00');
      expect(formatMoney(1234567.5, 'KES'), 'KES 1,234,567.50');
      expect(formatMoney(0, ''), 'KES 0.00');
      expect(formatMoney(15, 'USD'), 'USD 15.00');
    });

    test('job amounts use the job currency', () {
      final j = OrderItemModel.fromDeliveryJob({'name': 'DJ-1', 'grand_total': 1150, 'currency': 'KES'});
      expect(j.formattedAmount, 'KES 1,150.00');
      expect(OrderItemModel.fromDeliveryJob({'name': 'DJ-1', 'grand_total': 5}).formattedAmount, 'KES 5.00');
    });
  });
}
