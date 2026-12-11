import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:delivery/models/proof_of_delivery.dart';
import 'package:delivery/services/api_client.dart';
import 'package:delivery/services/completion_service.dart';
import 'package:delivery/services/job_event_service.dart';
import 'package:delivery/utils/server_time.dart';

ApiException apiError(int status, String code, [Map<String, dynamic> extra = const {}]) => ApiException(
      'backend: $code',
      statusCode: status,
      code: code,
      details: {'ok': false, 'error': code, 'message': 'backend: $code', ...extra},
    );

void main() {
  group('PodSubmission', () {
    test('body has the required fields and leaves empty optionals out', () {
      final body = PodSubmission.create(
        deliveryJob: 'DJ-1',
        outcome: 'Delivered',
        recipientName: 'Jane',
        recipientPhone: '',
        notes: '',
        tappedAt: DateTime(2026, 12, 4, 14, 24, 31),
      ).toJson();
      expect(body.keys, unorderedEquals(['delivery_job', 'client_event_id', 'device_time', 'outcome', 'recipient_name']));
      expect(body['device_time'], matches(RegExp(r'^2026-12-04T14:24:31([+-]\d\d:\d\d|Z)$')));
    });

    test('includes the code, phone, notes and location when given', () {
      final body = PodSubmission.create(
        deliveryJob: 'DJ-1',
        outcome: 'Partially Delivered',
        recipientName: 'Jane',
        recipientPhone: '0700',
        notes: 'short',
        otp: '123456',
        lat: -1.2,
        lng: 36.8,
      ).toJson();
      expect(body['otp'], '123456');
      expect(body['recipient_phone'], '0700');
      expect(body['notes'], 'short');
      expect(body['lat'], -1.2);
    });

    test('each submission gets its own UUID v4', () {
      PodSubmission make() => PodSubmission.create(deliveryJob: 'DJ-1', outcome: 'Delivered', recipientName: 'J');
      final a = make(), b = make();
      expect(a.clientEventId, matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')));
      expect(a.clientEventId, isNot(b.clientEventId));
    });

    test('toString never shows the code', () {
      final s = PodSubmission.create(deliveryJob: 'DJ-1', outcome: 'Delivered', recipientName: 'J', otp: '987654');
      expect(s.toString(), isNot(contains('987654')));
      expect(s.toString(), contains('******'));
    });
  });

  test('parseServerTime reads Nairobi time as UTC+3', () {
    expect(parseServerTime('2026-12-04 14:32:10.123456'), DateTime.utc(2026, 12, 4, 11, 32, 10, 123, 456));
    expect(parseServerTime('2026-12-04 14:32:10'), DateTime.utc(2026, 12, 4, 11, 32, 10));
    expect(parseServerTime(null), isNull);
    expect(parseServerTime(''), isNull);
    expect(parseServerTime('nope'), isNull);
  });

  test('OtpSendInfo reads the request_delivery_otp body', () {
    final info = OtpSendInfo.fromJson({
      'success_key': 1, 'ok': true, 'sent_to': '+2547****123', 'channel': 'sms',
      'expires_at': '2026-12-04 14:32:10.123456', 'resend_after': '2026-12-04 14:23:10.123456',
      'sends_left': 4, 'duplicate': false,
    });
    expect(info.sentTo, '+2547****123');
    expect(info.expiresAt, DateTime.utc(2026, 12, 4, 11, 32, 10, 123, 456));
    expect(info.resendAfter, DateTime.utc(2026, 12, 4, 11, 23, 10, 123, 456));
    expect(info.sendsLeft, 4);
    expect(info.isDeveloperConsole, isFalse);
    expect(OtpSendInfo.fromJson({'channel': 'developer_console'}).isDeveloperConsole, isTrue);
  });

  group('PodResult', () {
    test('reads the job status and verification method', () {
      final r = PodResult.fromResponse({
        'message': {
          'success_key': 1, 'ok': true, 'job': {'name': 'DJ-1', 'status': 'Delivered'},
          'event_id': 'DE-1', 'duplicate': true, 'pod': 'POD-1',
          'verification_method': 'Dispatcher override', 'job_status': 'Delivered',
        },
      });
      expect(r.status, 'Delivered');
      expect(r.verificationMethod, 'Dispatcher override');
      expect(r.duplicate, isTrue);
    });

    test('an unreadable body is a retryable error', () {
      expect(() => PodResult.fromResponse({'message': 'x'}), throwsA(isA<ApiException>()));
      expect(
        CompletionError.fromError(ApiException('Unexpected response — try again')).kind,
        CompletionErrorKind.network,
      );
    });
  });

  group('CompletionError.fromError', () {
    CompletionErrorKind kind(Object e) => CompletionError.fromError(e).kind;

    test('maps every contract code', () {
      const expected = {
        'otp_invalid': CompletionErrorKind.otpInvalid,
        'otp_expired': CompletionErrorKind.otpNeedsNewCode,
        'otp_locked': CompletionErrorKind.otpNeedsNewCode,
        'otp_not_requested': CompletionErrorKind.otpNeedsNewCode,
        'otp_cooldown': CompletionErrorKind.cooldown,
        'otp_send_limit': CompletionErrorKind.needsDispatcher,
        'no_customer_phone': CompletionErrorKind.needsDispatcher,
        'sms_unavailable': CompletionErrorKind.needsDispatcher,
        'sms_failed': CompletionErrorKind.needsDispatcher,
        'otp_required': CompletionErrorKind.otpRequired,
        'invalid_transition': CompletionErrorKind.conflict,
        'event_id_conflict': CompletionErrorKind.conflict,
        'forbidden': CompletionErrorKind.forbidden,
        'not_found': CompletionErrorKind.notFound,
        'validation_error': CompletionErrorKind.invalid,
      };
      expected.forEach((code, k) => expect(kind(apiError(409, code)), k, reason: code));
    });

    test('carries attempts_left, resend_after and the job status', () {
      expect(CompletionError.fromError(apiError(422, 'otp_invalid', {'attempts_left': 2})).attemptsLeft, 2);
      expect(
        CompletionError.fromError(apiError(409, 'otp_cooldown', {'resend_after': '2026-12-04 14:23:10'})).resendAfter,
        DateTime.utc(2026, 12, 4, 11, 23, 10),
      );
      expect(
        CompletionError.fromError(apiError(409, 'invalid_transition', {
          'job': {'name': 'DJ-1', 'status': 'Out for Delivery'},
        })).jobStatus,
        'Out for Delivery',
      );
    });

    test('forbidden says the job is no longer assigned', () {
      expect(CompletionError.fromError(apiError(403, 'forbidden')).message, JobEventResult.notAssigned);
    });

    test('falls back to the HTTP status for unknown codes', () {
      expect(kind(ApiException('x', statusCode: 409, code: 'deprecated')), CompletionErrorKind.conflict);
      expect(kind(ApiException('x', statusCode: 403)), CompletionErrorKind.forbidden);
      expect(kind(ApiException('x', statusCode: 404)), CompletionErrorKind.notFound);
      expect(kind(ApiException('x', statusCode: 422)), CompletionErrorKind.invalid);
    });

    test('timeouts, connection errors, 401 renewals and 5xx are retryable', () {
      expect(CompletionError.fromError(TimeoutException('t')).message, JobEventResult.noConnection);
      expect(kind(Exception('socket')), CompletionErrorKind.network);
      expect(kind(ApiException('renewed', statusCode: 401)), CompletionErrorKind.network);
      expect(kind(ApiException('boom', statusCode: 502)), CompletionErrorKind.network);
      expect(kind(SessionExpiredException()), CompletionErrorKind.sessionExpired);
    });
  });

  test('OtpSendMemory keeps only unexpired sends', () {
    final m = OtpSendMemory();
    final now = DateTime.utc(2026, 12, 4, 11, 0);
    m.remember('DJ-1', OtpSendInfo(expiresAt: now.add(const Duration(minutes: 10))));
    expect(m.current('DJ-1', now), isNotNull);
    expect(m.current('DJ-1', now.add(const Duration(minutes: 10))), isNull);
    m.forget('DJ-1');
    expect(m.current('DJ-1', now), isNull);
  });
}
