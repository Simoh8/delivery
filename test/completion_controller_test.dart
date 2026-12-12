import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:delivery/models/order.dart';
import 'package:delivery/models/proof_of_delivery.dart';
import 'package:delivery/services/api_client.dart';
import 'package:delivery/services/completion_service.dart';
import 'package:delivery/services/job_event_service.dart';
import 'package:delivery/state/completion_controller.dart';

final t0 = DateTime.utc(2026, 12, 4, 11, 20);

OrderItemModel arrivedJob({bool otpRequired = true, String status = 'Arrived'}) =>
    OrderItemModel.fromDeliveryJob({
      'name': 'DJ-1',
      'status': status,
      'otp_required': otpRequired,
      'items': [
        {'name': 'r1', 'item_name': 'Crate', 'qty': 2.0, 'uom': 'Nos'},
      ],
    });

OtpSendInfo sent({int sendsLeft = 4, DateTime? at}) {
  final base = at ?? t0;
  return OtpSendInfo(
    sentTo: '+2547****123',
    expiresAt: base.add(const Duration(minutes: 10)),
    resendAfter: base.add(const Duration(seconds: 60)),
    sendsLeft: sendsLeft,
  );
}

ApiException apiError(int status, String code, [Map<String, dynamic> extra = const {}]) => ApiException(
      'backend: $code',
      statusCode: status,
      code: code,
      details: {'ok': false, 'error': code, 'message': 'backend: $code', ...extra},
    );

const delivered = PodResult(status: 'Delivered', verificationMethod: 'OTP');

/// Scripted backend: each call takes the next queued answer (a value or an
/// error to throw) and records what it was sent.
class FakeBackend {
  final otpAnswers = <Object>[];
  final podAnswers = <Object>[];
  final reloadAnswers = <Object?>[];
  final otpIds = <String>[];
  final submissions = <PodSubmission>[];
  var reloads = 0;

  Future<OtpSendInfo> requestOtp(String job, String clientEventId) async {
    otpIds.add(clientEventId);
    final a = otpAnswers.removeAt(0);
    if (a is OtpSendInfo) return a;
    throw a;
  }

  Future<PodResult> submit(PodSubmission s) async {
    submissions.add(s);
    final a = podAnswers.removeAt(0);
    if (a is PodResult) return a;
    throw a;
  }

  Future<OrderItemModel?> reload(String job) async {
    reloads++;
    final a = reloadAnswers.removeAt(0);
    if (a is Exception) throw a;
    return a as OrderItemModel?;
  }
}

void main() {
  late FakeBackend api;
  late DateTime clock;
  late OtpSendMemory memory;

  CompletionController flow({bool otpRequired = true}) => CompletionController(
        job: arrivedJob(otpRequired: otpRequired),
        requestOtp: api.requestOtp,
        submit: api.submit,
        reloadJob: api.reload,
        readPosition: () async => (lat: -1.2864, lng: 36.8172),
        now: () => clock,
        memory: memory,
      );

  setUp(() {
    api = FakeBackend();
    clock = t0;
    memory = OtpSendMemory();
  });

  group('form', () {
    test('recipient name is required; Partially delivered also needs notes', () {
      final c = flow();
      expect(c.formValid, isFalse);
      c.updateForm(recipientName: 'Jane');
      expect(c.formValid, isTrue);
      c
        ..updateForm(outcome: 'Partially Delivered')
        ..setDelivered('r1', 1);
      expect(c.formValid, isFalse);
      c.updateForm(notes: '1 crate short');
      expect(c.formValid, isTrue);
    });

    test('an invalid form sends nothing', () async {
      final c = flow();
      await c.proceed();
      expect(api.otpIds, isEmpty);
      expect(c.screen, CompletionScreen.form);
    });
  });

  test('request → modal → wrong code → attempts left → success', () async {
    api.otpAnswers.add(sent());
    api.podAnswers
      ..add(apiError(422, 'otp_invalid', {'attempts_left': 3}))
      ..add(delivered);
    final c = flow()..updateForm(recipientName: 'Jane', recipientPhone: '0700');

    await c.proceed();
    expect(api.otpIds, hasLength(1));
    expect(c.screen, CompletionScreen.code);
    expect(c.send!.sentTo, '+2547****123');
    expect(c.expiresIn, const Duration(minutes: 10));
    expect(c.canSubmitCode, isTrue);

    await c.submitCode('111111');
    expect(c.screen, CompletionScreen.code, reason: 'modal stays open');
    expect(c.attemptsLeft, 3);
    expect(c.wrongCodes, 1, reason: 'the modal shakes and clears its input');
    expect(c.error, 'backend: otp_invalid');

    await c.submitCode('222222');
    expect(c.screen, CompletionScreen.done);
    expect(c.job.status, 'Delivered');
    expect(c.doneTitle, 'Delivered ✓');
    expect(c.verificationText, 'Confirmed with the customer code');

    final [first, second] = api.submissions;
    expect(first.otp, '111111');
    expect(second.otp, '222222');
    expect(second.clientEventId, isNot(first.clientEventId), reason: 'a new code is a new attempt');
    expect(second.toJson(), containsPair('recipient_name', 'Jane'));
    expect(second.toJson(), containsPair('recipient_phone', '0700'));
    expect(second.toJson(), containsPair('lat', -1.2864));
    expect(second.deviceTime, matches(RegExp(r'([+-]\d\d:\d\d|Z)$')));
  });

  test('a code shorter than otp_length is not sent', () async {
    api.otpAnswers.add(sent());
    final c = flow()..updateForm(recipientName: 'Jane');
    await c.proceed();
    await c.submitCode('123');
    expect(api.submissions, isEmpty);
  });

  test('Resend stays disabled until resend_after; sends_left is known', () async {
    api.otpAnswers
      ..add(sent(sendsLeft: 4))
      ..add(sent(sendsLeft: 3, at: t0.add(const Duration(seconds: 61))));
    final c = flow()..updateForm(recipientName: 'Jane');
    await c.proceed();

    expect(c.send!.sendsLeft, 4);
    expect(c.canResend, isFalse);
    expect(c.resendIn, const Duration(seconds: 60));

    clock = t0.add(const Duration(seconds: 30));
    expect(c.canResend, isFalse);
    expect(c.resendIn, const Duration(seconds: 30));

    clock = t0.add(const Duration(seconds: 61));
    expect(c.canResend, isTrue);
    await c.sendCode();
    expect(api.otpIds, hasLength(2));
    expect(api.otpIds[1], isNot(api.otpIds[0]), reason: 'each Resend tap is new');
    expect(c.send!.sendsLeft, 3);
    expect(c.canResend, isFalse);
  });

  test('no resends left disables Resend', () async {
    api.otpAnswers.add(sent(sendsLeft: 0));
    final c = flow()..updateForm(recipientName: 'Jane');
    await c.proceed();
    clock = t0.add(const Duration(minutes: 2));
    expect(c.noSendsLeft, isTrue);
    expect(c.canResend, isFalse);
  });

  test('otp_cooldown after a restart: "A code was already sent" and the old code can be entered', () async {
    api.otpAnswers.add(apiError(409, 'otp_cooldown', {'resend_after': '2026-12-04 14:20:40.000000'}));
    final c = flow()..updateForm(recipientName: 'Jane');
    await c.proceed();
    expect(c.screen, CompletionScreen.code);
    expect(c.error, CompletionController.alreadySent);
    expect(c.canSubmitCode, isTrue);
    // 14:20:40 Nairobi is 11:20:40 UTC: 40 s after t0.
    expect(c.resendIn, const Duration(seconds: 40));
  });

  test('a remembered, unexpired send reopens the modal without another SMS', () async {
    memory.remember('DJ-1', sent());
    clock = t0.add(const Duration(minutes: 3));
    final c = flow()..updateForm(recipientName: 'Jane');
    expect(c.hasLiveCode, isTrue);
    await c.proceed();
    expect(api.otpIds, isEmpty);
    expect(c.screen, CompletionScreen.code);
    expect(c.expiresIn, const Duration(minutes: 7));
  });

  test('an expired code cannot be confirmed and offers a new one', () async {
    api.otpAnswers.add(sent());
    final c = flow()..updateForm(recipientName: 'Jane');
    await c.proceed();
    clock = t0.add(const Duration(minutes: 11));
    expect(c.codeExpired, isTrue);
    expect(c.canSubmitCode, isFalse);
    expect(c.canResend, isTrue);
  });

  for (final code in ['otp_expired', 'otp_locked', 'otp_not_requested']) {
    test('$code: explains, blocks the old code and offers "Send a new code"', () async {
      api.otpAnswers
        ..add(sent())
        ..add(sent(at: t0.add(const Duration(minutes: 2))));
      api.podAnswers.add(apiError(409, code, {'attempts_left': 0}));
      final c = flow()..updateForm(recipientName: 'Jane');
      await c.proceed();
      await c.submitCode('111111');
      expect(c.screen, CompletionScreen.code);
      expect(c.error, 'backend: $code');
      expect(c.canSubmitCode, isFalse);
      expect(memory.current('DJ-1', clock), isNull, reason: 'the dead send is forgotten');

      clock = t0.add(const Duration(minutes: 2));
      await c.sendCode();
      expect(c.canSubmitCode, isTrue);
    });
  }

  test('otp_required=false skips the modal and submits without a code', () async {
    api.podAnswers.add(const PodResult(status: 'Delivered', verificationMethod: 'Not required'));
    final c = flow(otpRequired: false)..updateForm(recipientName: 'Jane');
    await c.proceed();
    expect(api.otpIds, isEmpty);
    expect(api.submissions.single.otp, isNull);
    expect(api.submissions.single.toJson().containsKey('otp'), isFalse);
    expect(c.screen, CompletionScreen.done);
    expect(c.verificationText, 'No code needed');
  });

  test('server says otp_required: switches to requesting a code', () async {
    api.podAnswers.add(apiError(422, 'otp_required'));
    api.otpAnswers.add(sent());
    final c = flow(otpRequired: false)..updateForm(recipientName: 'Jane');
    await c.proceed();
    expect(c.job.otpRequired, isTrue);
    expect(api.otpIds, hasLength(1));
    expect(c.screen, CompletionScreen.code);
  });

  for (final code in ['otp_send_limit', 'no_customer_phone', 'sms_unavailable', 'sms_failed']) {
    test('$code → ask the dispatcher, then "Check again" picks up the override', () async {
      api.otpAnswers.add(apiError(409, code));
      api.reloadAnswers
        ..add(arrivedJob(otpRequired: true))
        ..add(arrivedJob(otpRequired: false));
      api.podAnswers.add(const PodResult(status: 'Delivered', verificationMethod: 'Dispatcher override'));
      final c = flow()..updateForm(recipientName: 'Jane');

      await c.proceed();
      expect(c.screen, CompletionScreen.dispatcher);
      expect(c.dispatcherMessage, 'backend: $code');

      await c.checkAgain();
      expect(c.screen, CompletionScreen.dispatcher);
      expect(c.error, CompletionController.notApprovedYet);

      await c.checkAgain();
      expect(c.screen, CompletionScreen.form);
      expect(c.allowedByDispatcher, isTrue);
      expect(c.job.otpRequired, isFalse);
      expect(api.submissions, isEmpty, reason: 'waits for the rider to tap Confirm');

      c.updateForm(recipientName: 'Jane Doe'); // still editable
      await c.proceed();
      expect(api.submissions.single.otp, isNull);
      expect(api.submissions.single.recipientName, 'Jane Doe');
      expect(api.otpIds, hasLength(1));
      expect(c.screen, CompletionScreen.done);
      expect(c.verificationText, 'Allowed by dispatcher');
    });
  }

  test('Check again when the job left Arrived or the rider exits the flow', () async {
    api.otpAnswers.add(apiError(409, 'sms_unavailable'));
    api.reloadAnswers.add(arrivedJob(status: 'Cancelled'));
    final c = flow()..updateForm(recipientName: 'Jane');
    await c.proceed();
    await c.checkAgain();
    expect(c.screen, CompletionScreen.exited);
    expect(c.exit, CompletionExit.conflict);
    expect(c.job.status, 'Cancelled');

    api.otpAnswers.add(apiError(409, 'sms_unavailable'));
    api.reloadAnswers.add(null);
    final gone = flow()..updateForm(recipientName: 'Jane');
    await gone.proceed();
    await gone.checkAgain();
    expect(gone.exit, CompletionExit.gone);
    expect(gone.exitMessage, JobEventResult.notAssigned);
  });

  test('a network error offers Retry, which resends the same client_event_id', () async {
    api.otpAnswers.add(sent());
    api.podAnswers
      ..add(TimeoutException('t'))
      ..add(delivered);
    final c = flow()..updateForm(recipientName: 'Jane');
    await c.proceed();
    await c.submitCode('123456');

    expect(c.error, JobEventResult.noConnection);
    expect(c.canRetry, isTrue);
    expect(c.screen, CompletionScreen.code);

    clock = t0.add(const Duration(seconds: 20));
    await c.retry();
    final [first, retried] = api.submissions;
    expect(retried.clientEventId, first.clientEventId);
    expect(retried.toJson(), first.toJson(), reason: 'same code, device_time and location');
    expect(c.screen, CompletionScreen.done);
    expect(c.canRetry, isFalse);
  });

  test('a network error while sending a code retries with the same id (no second SMS)', () async {
    api.otpAnswers
      ..add(TimeoutException('t'))
      ..add(sent());
    final c = flow()..updateForm(recipientName: 'Jane');
    await c.proceed();
    expect(c.canRetry, isTrue);
    await c.retry();
    expect(api.otpIds[1], api.otpIds[0]);
    expect(c.screen, CompletionScreen.code);
  });

  test('409 invalid_transition leaves the flow with the job’s real status', () async {
    api.otpAnswers.add(sent());
    api.podAnswers.add(apiError(409, 'invalid_transition', {
      'job': {'name': 'DJ-1', 'status': 'Failed'},
    }));
    final c = flow()..updateForm(recipientName: 'Jane');
    await c.proceed();
    await c.submitCode('123456');
    expect(c.screen, CompletionScreen.exited);
    expect(c.exit, CompletionExit.conflict);
    expect(c.job.status, 'Failed');
  });

  test('403 and 404 leave the flow as "gone"', () async {
    for (final e in [apiError(403, 'forbidden'), apiError(404, 'not_found')]) {
      api.podAnswers.add(e);
      final c = flow(otpRequired: false)..updateForm(recipientName: 'Jane');
      await c.proceed();
      expect(c.exit, CompletionExit.gone);
    }
  });

  test('validation_error stays on the form with the message', () async {
    api.podAnswers.add(apiError(422, 'validation_error'));
    final c = flow(otpRequired: false)..updateForm(recipientName: 'Jane');
    await c.proceed();
    expect(c.screen, CompletionScreen.form);
    expect(c.error, 'backend: validation_error');
    expect(c.canRetry, isFalse);
  });

  test('Partially delivered shows its own confirmation', () async {
    api.podAnswers.add(const PodResult(status: 'Partially Delivered'));
    final c = flow(otpRequired: false)
      ..updateForm(recipientName: 'Jane', outcome: 'Partially Delivered', notes: '1 crate short')
      ..setDelivered('r1', 1);
    await c.proceed();
    expect(api.submissions.single.toJson(), containsPair('outcome', 'Partially Delivered'));
    expect(api.submissions.single.toJson(), containsPair('notes', '1 crate short'));
    expect(c.doneTitle, 'Partially delivered ✓');
  });

  test('the code is never written to logs or preferences', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    const secret = '864213';
    final logs = <String>[];
    final originalDebugPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) => logs.add(message ?? '');

    try {
      await runZoned(
        () async {
          api.otpAnswers.add(sent());
          api.podAnswers
            ..add(apiError(422, 'otp_invalid', {'attempts_left': 4}))
            ..add(TimeoutException('t'))
            ..add(delivered);
          final c = flow()..updateForm(recipientName: 'Jane');
          await c.proceed();
          await c.submitCode(secret);
          await c.submitCode(secret);
          await c.retry();
          expect(c.screen, CompletionScreen.done);
          for (final s in api.submissions) {
            expect(s.toString(), isNot(contains(secret)));
          }
          expect(c.error ?? '', isNot(contains(secret)));
        },
        zoneSpecification: ZoneSpecification(print: (self, parent, zone, line) => logs.add(line)),
      );
    } finally {
      debugPrint = originalDebugPrint;
    }

    expect(logs.where((l) => l.contains(secret)), isEmpty);
    final prefs = await SharedPreferences.getInstance();
    for (final key in prefs.getKeys()) {
      expect(prefs.get(key).toString(), isNot(contains(secret)), reason: key);
    }
  });
}
