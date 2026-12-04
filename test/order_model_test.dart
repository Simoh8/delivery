import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:delivery/constants/app_constants.dart';
import 'package:delivery/constants/job_status.dart';
import 'package:delivery/models/order.dart';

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

  test('AppConstants.uri joins paths without double slashes', () {
    expect(AppConstants.uri('/api/method/x').path, '/api/method/x');
    expect(AppConstants.uri('api/method/x').path, '/api/method/x');
    expect(AppConstants.uri('/api/method/x', {'limit': '100'}).query, 'limit=100');
  });
}
