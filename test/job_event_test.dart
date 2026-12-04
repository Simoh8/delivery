import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:delivery/models/job_event.dart';
import 'package:delivery/services/api_client.dart';
import 'package:delivery/services/job_event_service.dart';

final uuidV4 = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');
final withOffset = RegExp(r'^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d([+-]\d\d:\d\d|Z)$');

void main() {
  group('JobEvent payload', () {
    test('each tap gets a new UUID v4', () {
      final a = JobEvent.create(deliveryJob: 'DJ-1', action: 'accept');
      final b = JobEvent.create(deliveryJob: 'DJ-1', action: 'accept');
      expect(a.clientEventId, matches(uuidV4));
      expect(b.clientEventId, matches(uuidV4));
      expect(a.clientEventId, isNot(b.clientEventId));
    });

    test('a retry resends the identical body (same client_event_id and device_time)', () {
      final event = JobEvent.create(deliveryJob: 'DJ-1', action: 'start', lat: -1.2864, lng: 36.8172);
      final first = event.toJson();
      final retry = event.toJson();
      expect(retry, first);
      expect(retry['client_event_id'], event.clientEventId);
    });

    test('carries the job, action, reason, notes and location', () {
      final body = JobEvent.create(
        deliveryJob: 'DJ-2026-00002',
        action: 'fail',
        lat: -1.2864,
        lng: 36.8172,
        reason: 'Other',
        notes: 'Gate locked',
      ).toJson();
      expect(body['delivery_job'], 'DJ-2026-00002');
      expect(body['action'], 'fail');
      expect(body['lat'], -1.2864);
      expect(body['lng'], 36.8172);
      expect(body['reason'], 'Other');
      expect(body['notes'], 'Gate locked');
    });

    test('leaves out location, reason and notes when absent', () {
      final body = JobEvent.create(deliveryJob: 'DJ-1', action: 'accept', notes: '').toJson();
      expect(body.keys, unorderedEquals(['delivery_job', 'action', 'client_event_id', 'device_time']));
    });

    test('device_time is the tap time with an offset', () {
      final tapped = DateTime(2026, 12, 4, 10, 0, 0);
      final body = JobEvent.create(deliveryJob: 'DJ-1', action: 'arrive', tappedAt: tapped).toJson();
      expect(body['device_time'], matches(withOffset));
      expect(body['device_time'], startsWith('2026-12-04T10:00:00'));
    });
  });

  group('formatDeviceTime', () {
    test('local times carry the device offset and parse back to the same moment', () {
      final t = DateTime(2026, 12, 4, 10, 5, 9);
      final s = formatDeviceTime(t);
      expect(s, matches(RegExp(r'[+-]\d\d:\d\d$')));
      expect(DateTime.parse(s).isAtSameMomentAs(t), isTrue);
    });

    test('UTC times end with Z', () {
      expect(formatDeviceTime(DateTime.utc(2026, 12, 4, 7, 0, 0)), '2026-12-04T07:00:00Z');
    });
  });

  group('JobEventResult', () {
    test('success reads the new status and the duplicate flag', () {
      final r = JobEventResult.fromResponse({
        'message': {
          'ok': true,
          'job': {'name': 'DJ-1', 'status': 'Accepted', 'timestamps': {}},
          'event_id': 'DE-2026-00042',
          'duplicate': true,
        },
      });
      expect(r.outcome, JobEventOutcome.success);
      expect(r.status, 'Accepted');
      expect(r.duplicate, isTrue);
    });

    test('an unreadable success body can be retried', () {
      expect(JobEventResult.fromResponse({'message': 'x'}).outcome, JobEventOutcome.network);
    });

    ApiException err(int status, String code, [Map<String, dynamic> extra = const {}]) => ApiException(
          'backend says $code',
          statusCode: status,
          code: code,
          details: {'ok': false, 'error': code, 'message': 'backend says $code', ...extra},
        );

    test('409 invalid_transition is a conflict carrying the current status', () {
      final r = JobEventResult.fromError(err(409, 'invalid_transition', {
        'job': {'name': 'DJ-1', 'status': 'Assigned'},
      }));
      expect(r.outcome, JobEventOutcome.conflict);
      expect(r.status, 'Assigned');
      expect(r.message, 'backend says invalid_transition');
    });

    test('409 event_id_conflict is a conflict', () {
      expect(JobEventResult.fromError(err(409, 'event_id_conflict')).outcome, JobEventOutcome.conflict);
    });

    test('403 forbidden says the job is no longer assigned', () {
      final r = JobEventResult.fromError(err(403, 'forbidden'));
      expect(r.outcome, JobEventOutcome.forbidden);
      expect(r.message, JobEventResult.notAssigned);
    });

    test('404 and 422 show the backend message', () {
      expect(JobEventResult.fromError(err(404, 'not_found')).outcome, JobEventOutcome.notFound);
      final invalid = JobEventResult.fromError(err(422, 'validation_error'));
      expect(invalid.outcome, JobEventOutcome.invalid);
      expect(invalid.message, 'backend says validation_error');
    });

    test('timeouts and connection errors are retryable with "No connection"', () {
      for (final e in [TimeoutException('t'), Exception('socket')]) {
        final r = JobEventResult.fromError(e);
        expect(r.outcome, JobEventOutcome.network);
        expect(r.message, JobEventResult.noConnection);
      }
    });

    test('a renewed session (401) and server errors are retryable', () {
      expect(JobEventResult.fromError(ApiException('renewed', statusCode: 401)).outcome, JobEventOutcome.network);
      expect(JobEventResult.fromError(ApiException('boom', statusCode: 502)).outcome, JobEventOutcome.network);
    });

    test('an expired session is reported as such', () {
      expect(JobEventResult.fromError(SessionExpiredException()).outcome, JobEventOutcome.sessionExpired);
    });
  });
}
