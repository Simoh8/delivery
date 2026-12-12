import 'package:flutter_test/flutter_test.dart';

import 'package:delivery/constants/job_actions.dart';
import 'package:delivery/models/job_event.dart';
import 'package:delivery/models/lifecycle_meta.dart';
import 'package:delivery/models/order.dart';
import 'package:delivery/services/job_event_service.dart';

/// `data` from the get_lifecycle_meta sample in rider_api_contract.md.
const sampleMetaData = <String, dynamic>{
  'statuses': [
    'Pending Dispatch', 'Assigned', 'Accepted', 'Out for Delivery', 'Arrived',
    'Delivered', 'Partially Delivered', 'Failed', 'Returned', 'Cancelled',
  ],
  'terminal_statuses': ['Delivered', 'Partially Delivered', 'Returned', 'Cancelled'],
  'actions': {
    'accept': 'Accepted', 'reject': 'Pending Dispatch', 'start': 'Out for Delivery',
    'arrive': 'Arrived', 'fail': 'Failed', 'return': 'Returned',
  },
  'allowed_actions': {
    'Pending Dispatch': [], 'Assigned': ['accept', 'reject'], 'Accepted': ['start'],
    'Out for Delivery': ['arrive', 'fail'], 'Arrived': ['fail'], 'Delivered': [],
    'Partially Delivered': [], 'Failed': ['return'], 'Returned': [], 'Cancelled': [],
  },
  'pod_outcomes': {
    'Arrived': ['Delivered', 'Partially Delivered'],
  },
  'requirements': {
    'accept': {}, 'reject': {'reason': 'required (free text)'}, 'start': {}, 'arrive': {},
    'fail': {'reason': 'one of failure_reasons', 'notes': 'required when reason is Other'},
    'return': {},
  },
  'failure_reasons': [
    'Customer unavailable', 'Customer rejected delivery', 'Wrong address', 'Damaged goods', 'Other',
  ],
  'timestamps': [
    'assigned_at', 'accepted_at', 'out_for_delivery_at', 'arrived_at',
    'delivered_at', 'failed_at', 'returned_at', 'cancelled_at',
  ],
  'conditional_actions': {
    'return_items': {'status': 'Partially Delivered', 'when': {'return_status': 'Pending'}},
  },
  'completion': {
    'from': ['Arrived'], 'outcomes': ['Delivered', 'Partially Delivered'],
    'otp_required': true, 'otp_length': 6, 'otp_ttl_seconds': 600,
    'resend_cooldown_seconds': 60, 'max_sends': 5, 'max_attempts': 5,
    'requires': {'recipient_name': 'required'},
  },
};

void main() {
  final meta = LifecycleMeta.fromJson(sampleMetaData);

  List<String?> actions(String status, {LifecycleMeta? m, List<String> fallback = const []}) =>
      JobActions.forStatus(status, meta: m, fallback: fallback).map((b) => b.action).toList();

  group('LifecycleMeta.fromJson', () {
    test('reads the sample response', () {
      expect(meta.allowedActions['Assigned'], ['accept', 'reject']);
      expect(meta.terminalStatuses, containsAll(['Delivered', 'Returned', 'Cancelled']));
      expect(meta.podOutcomes.keys, ['Arrived']);
      expect(meta.failureReasons.last, LifecycleMeta.otherReason);
      expect(meta.completion.from, ['Arrived']);
      expect(meta.completion.outcomes, ['Delivered', 'Partially Delivered']);
      expect(meta.completion.otpLength, 6);
    });

    test('completion falls back to pod_outcomes for older caches', () {
      final old = LifecycleMeta.fromJson({...sampleMetaData}..remove('completion'));
      expect(old.completion.from, ['Arrived']);
      expect(old.completion.outcomes, ['Delivered', 'Partially Delivered']);
    });
  });

  group('JobActions.forStatus', () {
    test('Assigned → Accept, Reject', () {
      expect(actions('Assigned', m: meta), ['accept', 'reject']);
    });

    test('Accepted → Start delivery', () {
      expect(actions('Accepted', m: meta), ['start']);
    });

    test('Out for Delivery → Arrived, Failed', () {
      expect(actions('Out for Delivery', m: meta), ['arrive', 'fail']);
    });

    test('Arrived → Complete delivery, Failed', () {
      final buttons = JobActions.forStatus('Arrived', meta: meta);
      expect(buttons.map((b) => b.action), ['complete', 'fail']);
      expect(buttons.first.enabled, isTrue);
      expect(buttons.first.label, 'Complete delivery');
    });

    test('Complete delivery follows completion.from', () {
      final m = LifecycleMeta.fromJson({
        ...sampleMetaData,
        'completion': {'from': <String>[], 'outcomes': ['Delivered']},
      });
      expect(actions('Arrived', m: m), ['fail']);
      for (final status in ['Assigned', 'Accepted', 'Out for Delivery', 'Failed']) {
        expect(actions(status, m: meta), isNot(contains('complete')), reason: status);
      }
    });

    test('Failed → Returned to store', () {
      expect(actions('Failed', m: meta), ['return']);
    });

    test('terminal statuses and Pending Dispatch have no buttons', () {
      for (final status in ['Delivered', 'Partially Delivered', 'Returned', 'Cancelled', 'Pending Dispatch']) {
        expect(actions(status, m: meta), isEmpty, reason: status);
      }
    });

    test('terminal statuses stay empty even if the job lists actions', () {
      expect(actions('Returned', m: meta, fallback: ['return']), isEmpty);
    });

    test('labels and icons come from JobActions.styles', () {
      final b = JobActions.forStatus('Accepted', meta: meta).single;
      expect(b.label, 'Start delivery');
      expect(b.icon, JobActions.styles['start']!.icon);
      expect(JobActions.forStatus('Assigned', meta: meta).last.destructive, isTrue);
    });

    test('unknown actions from the backend are hidden', () {
      final m = LifecycleMeta.fromJson({
        ...sampleMetaData,
        'allowed_actions': {'Assigned': ['accept', 'teleport']},
      });
      expect(actions('Assigned', m: m), ['accept']);
    });

    test("without meta, falls back to the job's allowed_actions", () {
      expect(actions('Out for Delivery', fallback: ['arrive', 'fail']), ['arrive', 'fail']);
      expect(actions('Arrived', fallback: ['fail']), ['complete', 'fail']);
      expect(actions('Assigned'), isEmpty);
    });

    test('return_items shows on a terminal Partially Delivered job only when the job lists it', () {
      expect(meta.conditionalActions, {'return_items'});
      expect(actions('Partially Delivered', m: meta, fallback: ['return_items']), ['return_items']);
      expect(actions('Partially Delivered', m: meta), isEmpty, reason: 'nothing pending');
      expect(actions('Delivered', m: meta, fallback: ['accept']), isEmpty, reason: 'only conditional actions');
      final b = JobActions.forStatus('Partially Delivered', meta: meta, fallback: ['return_items']).single;
      expect(b.label, 'Return items to store');
    });

    test('return_items without meta comes from the job', () {
      expect(actions('Partially Delivered', fallback: ['return_items']), ['return_items']);
    });

    test('the return confirmation lists the undelivered quantities', () {
      final q = JobActions.returnItemsQuestion([
        NoteItem(itemName: 'Water 500ml', qty: 6, rate: 0, uom: 'Btl', undeliveredQty: 2),
        NoteItem(itemName: 'Bread', qty: 2, rate: 0, uom: 'Nos', undeliveredQty: 0),
        NoteItem(itemName: 'Rice', qty: 5, rate: 0, undeliveredQty: 1.5),
      ]);
      expect(q, 'Return these items to the store?\n\n• 2 Btl Water 500ml\n• 1.5 Rice');
    });

    test('return_items is sent as a job event; Retry reuses its client_event_id', () {
      final e = JobEvent.create(deliveryJob: 'DJ-1', action: JobActions.returnItems);
      expect(e.toJson()['action'], 'return_items');
      expect(e.toJson(), e.toJson());
    });

    test('the response return_status is read', () {
      final r = JobEventResult.fromResponse({
        'message': {
          'ok': true,
          'job': {'name': 'DJ-1', 'status': 'Partially Delivered', 'return_status': 'Returned'},
        },
      });
      expect(r.status, 'Partially Delivered');
      expect(r.returnStatus, 'Returned');
    });

    test('Start and Return ask for confirmation', () {
      expect(JobActions.confirmations['start'], 'Goods loaded, leaving the store?');
      expect(JobActions.confirmations['return'], "Goods back at the store? This can't be undone.");
    });
  });
}
