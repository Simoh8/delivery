import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:delivery/models/lifecycle_meta.dart';
import 'package:delivery/models/order.dart';
import 'package:delivery/models/proof_of_delivery.dart';
import 'package:delivery/services/api_client.dart';
import 'package:delivery/services/completion_service.dart';
import 'package:delivery/state/completion_controller.dart';
import 'package:delivery/state/pod_uploads.dart';

final t0 = DateTime.utc(2026, 12, 12, 9);

OrderItemModel job({bool otpRequired = false, List<Map<String, dynamic>>? items}) => OrderItemModel.fromDeliveryJob({
      'name': 'DJ-1',
      'status': 'Arrived',
      'otp_required': otpRequired,
      'items': items ??
          [
            {'name': 'row-a', 'item_name': 'Water 500ml', 'qty': 6.0, 'uom': 'Btl'},
            {'name': 'row-b', 'item_name': 'Bread', 'qty': 2.0, 'uom': 'Nos'},
          ],
    });

ApiException apiError(int status, String code) => ApiException(
      'backend: $code',
      statusCode: status,
      code: code,
      details: {'ok': false, 'error': code, 'message': 'backend: $code'},
    );

void main() {
  late List<PodSubmission> sent;
  late List<Object> podAnswers;
  late List<Completer<String>> uploadsInFlight;
  late List<String> otpIds;

  CompletionController flow({
    CompletionRules rules = const CompletionRules(),
    bool otpRequired = false,
    List<Map<String, dynamic>>? items,
  }) {
    final j = job(otpRequired: otpRequired, items: items);
    return CompletionController(
      job: j,
      rules: rules,
      requestOtp: (_, id) async {
        otpIds.add(id);
        return OtpSendInfo(sentTo: '+2547****123', expiresAt: t0.add(const Duration(minutes: 10)));
      },
      submit: (s) async {
        sent.add(s);
        final a = podAnswers.removeAt(0);
        if (a is PodResult) return a;
        throw a;
      },
      reloadJob: (_) async => null,
      readPosition: () async => null,
      now: () => t0,
      memory: OtpSendMemory(),
      uploads: PodUploads(
        deliveryJob: j.id,
        maxPhotos: rules.maxPhotos,
        upload: (_, kind, __, ___, ____) {
          final c = Completer<String>();
          uploadsInFlight.add(c);
          return c.future;
        },
        deleteTemp: (_) async {},
      ),
    )..updateForm(recipientName: 'Jane');
  }

  setUp(() {
    sent = [];
    podAnswers = [];
    uploadsInFlight = [];
    otpIds = [];
  });

  group('photo and signature requirements', () {
    test('rules come from completion; defaults are not required, 3 photos, 5 MB, 1600 px', () {
      const d = CompletionRules();
      expect([d.photoRequired, d.signatureRequired, d.maxPhotos, d.maxFileMb, d.photoMaxSidePx], [false, false, 3, 5, 1600]);
      final r = CompletionRules.fromJson({
        'photo_required': true, 'signature_required': true, 'max_photos': 2, 'max_file_mb': 4, 'photo_max_side_px': 1200,
      }, const {});
      expect([r.photoRequired, r.signatureRequired, r.maxPhotos, r.maxFileBytes, r.photoMaxSidePx],
          [true, true, 2, 4 * 1024 * 1024, 1200]);
    });

    test('optional evidence: confirm works with none', () {
      final c = flow();
      expect(c.evidenceProblem, isNull);
      expect(c.canConfirm, isTrue);
    });

    test('required photo and signature block confirm until uploaded', () async {
      final c = flow(rules: const CompletionRules(photoRequired: true, signatureRequired: true));
      expect(c.evidenceProblem, 'Take at least one photo of the delivered goods.');

      c.uploads.addPhoto(Uint8List(10));
      await pumpEventQueue();
      expect(c.evidenceProblem, 'Waiting for 1 upload to finish…');
      expect(c.canConfirm, isFalse);

      uploadsInFlight.single.complete('/p1.jpg');
      await pumpEventQueue();
      expect(c.evidenceProblem, 'Ask the customer to sign.');

      c.uploads.setSignature(Uint8List(10));
      await pumpEventQueue();
      uploadsInFlight.last.complete('/sig.png');
      await pumpEventQueue();
      expect(c.evidenceProblem, isNull);
      expect(c.canConfirm, isTrue);
    });

    test('a failed upload blocks confirm until retried or removed', () async {
      final c = flow();
      c.uploads.addPhoto(Uint8List(10));
      await pumpEventQueue();
      uploadsInFlight.single.completeError(TimeoutException('t'));
      await pumpEventQueue();
      expect(c.evidenceProblem, 'Retry or remove the upload that failed');
      c.uploads.remove(c.uploads.photos.single);
      expect(c.evidenceProblem, isNull);
    });

    test('Send code is not blocked by uploads; the code waits for them', () async {
      podAnswers.add(const PodResult(status: 'Delivered', verificationMethod: 'OTP'));
      final c = flow(otpRequired: true);
      c.uploads.addPhoto(Uint8List(10));
      await pumpEventQueue();

      await c.proceed();
      expect(otpIds, hasLength(1), reason: 'code sent while the photo uploads');
      expect(c.screen, CompletionScreen.code);

      await c.submitCode('123456');
      expect(sent, isEmpty, reason: 'still uploading');

      uploadsInFlight.single.complete('/p1.jpg');
      await pumpEventQueue();
      await c.submitCode('123456');
      expect(sent.single.toJson()['photo_urls'], ['/p1.jpg']);
      expect(sent.single.toJson().containsKey('signature_url'), isFalse);
      expect(c.screen, CompletionScreen.done);
    });

    test('without a code, Confirm waits for uploads', () async {
      podAnswers.add(const PodResult(status: 'Delivered'));
      final c = flow();
      c.uploads.addPhoto(Uint8List(10));
      await pumpEventQueue();
      await c.proceed();
      expect(sent, isEmpty);
      uploadsInFlight.single.complete('/p1.jpg');
      await pumpEventQueue();
      await c.proceed();
      expect(sent.single.photoUrls, ['/p1.jpg']);
    });

    for (final code in ['photo_required', 'signature_required', 'too_many_photos', 'file_invalid']) {
      test('$code from submit closes the code modal and returns to the form', () async {
        podAnswers.add(apiError(422, code));
        final c = flow(otpRequired: true);
        await c.proceed();
        await c.submitCode('123456');
        expect(c.screen, CompletionScreen.form);
        expect(c.error, 'backend: $code');
        expect(c.hasLiveCode, isTrue, reason: 'the code was not used up');
      });
    }

    test('an upload rejected as invalid_transition exits the flow', () async {
      final c = flow();
      c.uploads.addPhoto(Uint8List(10));
      await pumpEventQueue();
      uploadsInFlight.single.completeError(ApiException('Not arrived', statusCode: 409, code: 'invalid_transition',
          details: {'ok': false, 'error': 'invalid_transition', 'job': {'status': 'Out for Delivery'}}));
      await pumpEventQueue();
      expect(c.screen, CompletionScreen.exited);
      expect(c.exit, CompletionExit.conflict);
      expect(c.job.status, 'Out for Delivery');
    });
  });

  group('partial delivery items', () {
    test('quantities start full and stay within 0..qty', () {
      final c = flow()..updateForm(outcome: 'Partially Delivered', notes: 'short');
      expect(c.deliveredQty('row-a'), 6);
      c.setDelivered('row-a', 9);
      expect(c.deliveredQty('row-a'), 6);
      c.setDelivered('row-a', -1);
      expect(c.deliveredQty('row-a'), 0);
      c.setDelivered('unknown', 1);
      expect(c.deliveredQty('unknown'), 0);
    });

    test('everything or nothing delivered is not a partial delivery', () {
      final c = flow()..updateForm(outcome: 'Partially Delivered', notes: 'short');
      expect(c.itemsProblem, 'Everything was delivered — choose Delivered');
      expect(c.formValid, isFalse);
      c
        ..setDelivered('row-a', 0)
        ..setDelivered('row-b', 0);
      expect(c.itemsProblem, 'Nothing was delivered — fail the delivery instead');
      c.setDelivered('row-b', 1);
      expect(c.itemsProblem, isNull);
      expect(c.formValid, isTrue);
    });

    test('notes stay required for a partial delivery', () {
      final c = flow()
        ..updateForm(outcome: 'Partially Delivered')
        ..setDelivered('row-a', 4);
      expect(c.formValid, isFalse);
      c.updateForm(notes: '2 bottles broken');
      expect(c.formValid, isTrue);
    });

    test('a job without items cannot be partially delivered', () {
      final c = flow(items: [])..updateForm(outcome: 'Partially Delivered', notes: 'x');
      expect(c.hasItems, isFalse);
      expect(c.itemsProblem, 'This delivery has no items');
    });

    test('Partially Delivered sends every item once; the summary shows what is left', () async {
      podAnswers.add(const PodResult(status: 'Partially Delivered'));
      final c = flow()
        ..updateForm(outcome: 'Partially Delivered', notes: '2 broken')
        ..setDelivered('row-a', 4);
      expect(c.itemsLeft.single, (name: 'Water 500ml', uom: 'Btl', left: 2.0));
      await c.proceed();
      expect(sent.single.toJson()['items'], [
        {'item': 'row-a', 'delivered_qty': 4.0},
        {'item': 'row-b', 'delivered_qty': 2.0},
      ]);
      expect(c.doneTitle, 'Partially delivered ✓');
    });

    test('Delivered sends no items', () async {
      podAnswers.add(const PodResult(status: 'Delivered'));
      final c = flow()..setDelivered('row-a', 1);
      await c.proceed();
      expect(sent.single.toJson().containsKey('items'), isFalse);
    });

    for (final code in ['items_required', 'items_invalid', 'not_partial']) {
      test('$code returns to the form with the message', () async {
        podAnswers.add(apiError(422, code));
        final c = flow()
          ..updateForm(outcome: 'Partially Delivered', notes: 'x')
          ..setDelivered('row-a', 1);
        await c.proceed();
        expect(c.screen, CompletionScreen.form);
        expect(c.errorKind, CompletionErrorKind.items);
        expect(c.error, 'backend: $code');
      });
    }
  });

  test('job lines carry row, unit and quantities', () {
    final j = OrderItemModel.fromDeliveryJob({
      'name': 'DJ-1',
      'status': 'Partially Delivered',
      'return_status': 'Pending',
      'items': [
        {'name': 'row-a', 'item_name': 'Water', 'qty': 6.0, 'uom': 'Btl', 'delivered_qty': 4.0, 'undelivered_qty': 2.0},
      ],
    });
    final l = j.lines.single;
    expect([l.row, l.uom, l.deliveredQty, l.undeliveredQty], ['row-a', 'Btl', 4.0, 2.0]);
    expect(j.hasPendingReturn, isTrue);
    expect(j.copyWithReturnStatus('Returned').hasPendingReturn, isFalse);
    expect(formatQty(2.0), '2');
    expect(formatQty(2.5), '2.5');
  });
}
