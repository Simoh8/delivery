import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:delivery/constants/app_constants.dart';
import 'package:delivery/constants/job_status.dart';
import 'package:delivery/models/order.dart';
import 'package:delivery/services/order_service.dart';

void main() {
  group('OrderItemModel.fromDeliveryJob', () {
    final row = <String, dynamic>{
      'name': 'DJ-2026-00002',
      'customer': 'CUST-A',
      'customer_name': 'Retail Test Customer A',
      'customer_address': 'Retail Test Customer A-Shipping',
      'address_display': 'Street 1, Nairobi, Kenya',
      'customer_phone': '+254700000001',
      'status': 'Assigned',
      'scheduled_date': '2026-12-03',
      'scheduled_time': '9:30:00',
      'latitude': 0.0,
      'longitude': 0.0,
      'grand_total': 1000,
      'estimated_distance': 3.5,
      'delivery_note': 'MAT-DN-2026-00004',
      'creation': '2026-12-03 08:00:00.123456',
      'items': [
        {'item_code': 'X', 'item_name': 'Retail Test Item', 'qty': 2, 'rate': 500},
      ],
    };

    test('maps job fields to the UI model', () {
      final m = OrderItemModel.fromDeliveryJob(row);
      expect(m.id, 'DJ-2026-00002');
      expect(m.customerName, 'Retail Test Customer A');
      expect(m.customerPhone, '+254700000001');
      expect(m.deliveryAddress, 'Street 1, Nairobi, Kenya');
      expect(m.amount, 1000);
      expect(m.itemCount, 1);
      expect(m.status, 'Assigned');
      expect(m.orderTime, DateTime(2026, 12, 3, 9, 30));
    });

    test('estimated_distance (km) displays as km', () {
      final m = OrderItemModel.fromDeliveryJob(row);
      expect(m.distance, 3500);
      expect(m.distanceString, startsWith('3.5'));
    });

    test('the job becomes one stop keyed by its Delivery Note', () {
      final stop = OrderItemModel.fromDeliveryJob(row).items.single;
      expect(stop.id, 'MAT-DN-2026-00004');
      expect(stop.noteItems.single.itemName, 'Retail Test Item');
      expect(stop.noteItems.single.qty, 2);
      expect(stop.latitude, isNull, reason: '0,0 means no coordinates');
    });

    test('falls back to customer and address name when display fields are empty', () {
      final m = OrderItemModel.fromDeliveryJob({
        ...row,
        'customer_name': null,
        'address_display': '',
        'customer_phone': null,
        'scheduled_date': null,
        'items': null,
      });
      expect(m.customerName, 'CUST-A');
      expect(m.deliveryAddress, 'Retail Test Customer A-Shipping');
      expect(m.customerPhone, '');
      expect(m.itemCount, 0);
      expect(m.orderTime, DateTime(2026, 12, 3, 8, 0, 0, 123, 456));
    });
  });

  group('JobStatus', () {
    test('known statuses keep their backend names as labels', () {
      for (final entry in JobStatus.styles.entries) {
        expect(JobStatus.of(entry.key).label, entry.key);
      }
    });

    test('unknown statuses are shown as-is in a neutral colour', () {
      final s = JobStatus.of('Some Future Status');
      expect(s.label, 'Some Future Status');
      expect(s.color, Colors.blueGrey);
    });

    test('summary helpers', () {
      expect(JobStatus.isDone('Delivered'), isTrue);
      expect(JobStatus.isDone('Partially Delivered'), isTrue);
      expect(JobStatus.isDone('Returned'), isFalse);
      expect(JobStatus.isPending('Assigned'), isTrue);
      expect(JobStatus.isPending('Out for Delivery'), isFalse);
    });
  });

  group('lifecycle fields', () {
    final base = <String, dynamic>{'name': 'DJ-1', 'status': 'Out for Delivery', 'creation': '2026-12-04 08:00:00'};

    test('allowed_actions is parsed, and missing means none', () {
      expect(OrderItemModel.fromDeliveryJob({...base, 'allowed_actions': ['arrive', 'fail']}).allowedActions,
          ['arrive', 'fail']);
      expect(OrderItemModel.fromDeliveryJob(base).allowedActions, isEmpty);
    });

    test('otp_required is parsed, defaults to false and survives status changes', () {
      final m = OrderItemModel.fromDeliveryJob({...base, 'otp_required': true});
      expect(m.otpRequired, isTrue);
      expect(m.copyWithStatus('Arrived').otpRequired, isTrue);
      expect(m.copyWithOtpRequired(false).otpRequired, isFalse);
      expect(m.copyWithOtpRequired(false).status, m.status);
      expect(OrderItemModel.fromDeliveryJob(base).otpRequired, isFalse);
    });

    test('copyWithStatus changes only the status and drops stale allowed_actions', () {
      final m = OrderItemModel.fromDeliveryJob({...base, 'allowed_actions': ['arrive', 'fail']});
      final arrived = m.copyWithStatus('Arrived');
      expect(arrived.status, 'Arrived');
      expect(arrived.id, m.id);
      expect(arrived.items, m.items);
      expect(arrived.allowedActions, isEmpty);
    });
  });

  test('sortForRider: active jobs first (earliest first), then the rest newest first', () {
    OrderItemModel job(String id, String status, int day) => OrderItemModel.fromDeliveryJob(
        {'name': id, 'status': status, 'scheduled_date': '2026-12-${day.toString().padLeft(2, '0')}'});

    final sorted = OrderService.sortForRider([
      job('delivered-old', 'Delivered', 1),
      job('assigned', 'Assigned', 2),
      job('returned-new', 'Returned', 9),
      job('accepted', 'Accepted', 3),
      job('failed', 'Failed', 4),
      job('arrived', 'Arrived', 5),
      job('ofd-late', 'Out for Delivery', 8),
      job('ofd-early', 'Out for Delivery', 6),
    ]);
    expect(sorted.map((j) => j.id), [
      'ofd-early', 'ofd-late', 'arrived', 'failed', 'accepted', 'assigned', 'returned-new', 'delivered-old',
    ]);
  });

  test('pending returns: rank with Failed, and count undelivered units', () {
    OrderItemModel job(String id, String status, {String? ret, double left = 0}) => OrderItemModel.fromDeliveryJob({
          'name': id,
          'status': status,
          'return_status': ret,
          'scheduled_date': '2026-12-10',
          'items': [
            {'name': '$id-r', 'item_name': 'X', 'qty': 5.0, 'undelivered_qty': left},
          ],
        });
    final jobs = [
      job('delivered', 'Delivered'),
      job('partial-returned', 'Partially Delivered', ret: 'Returned'),
      job('partial-pending', 'Partially Delivered', ret: 'Pending', left: 2),
      job('assigned', 'Assigned'),
    ];
    expect(OrderService.sortForRider(jobs).map((j) => j.id).take(2), ['partial-pending', 'assigned']);
    final r = OrderService.pendingReturns(jobs);
    expect(r.jobs.map((j) => j.id), ['partial-pending']);
    expect(r.units, 2);
  });

  test('AppConstants.uri joins paths without double slashes', () {
    expect(AppConstants.uri('/api/method/x').path, '/api/method/x');
    expect(AppConstants.uri('api/method/x').path, '/api/method/x');
    expect(AppConstants.uri('/api/method/x', {'limit': '100'}).query, 'limit=100');
  });
}
