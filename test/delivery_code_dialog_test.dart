import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:delivery/models/order.dart';
import 'package:delivery/models/proof_of_delivery.dart';
import 'package:delivery/services/api_client.dart';
import 'package:delivery/services/completion_service.dart';
import 'package:delivery/state/completion_controller.dart';
import 'package:delivery/widgets/delivery_code_dialog.dart';

final t0 = DateTime.utc(2026, 12, 4, 11, 20);

void main() {
  late DateTime clock;
  late List<Object> podAnswers;

  Future<CompletionController> openFlow() async {
    final c = CompletionController(
      job: OrderItemModel.fromDeliveryJob({'name': 'DJ-1', 'status': 'Arrived', 'otp_required': true}),
      requestOtp: (_, __) async => OtpSendInfo(
        sentTo: '+2547****123',
        expiresAt: t0.add(const Duration(minutes: 10)),
        resendAfter: t0.add(const Duration(seconds: 60)),
        sendsLeft: 4,
      ),
      submit: (_) async {
        final a = podAnswers.removeAt(0);
        if (a is PodResult) return a;
        throw a;
      },
      reloadJob: (_) async => null,
      readPosition: () async => null,
      now: () => clock,
      memory: OtpSendMemory(),
    )..updateForm(recipientName: 'Jane');
    await c.proceed();
    return c;
  }

  Future<void> pumpDialog(WidgetTester tester, CompletionController c) => tester.pumpWidget(
        MaterialApp(home: Scaffold(body: DeliveryCodeDialog(controller: c, onCancel: () {}))),
      );

  setUp(() {
    clock = t0;
    podAnswers = [];
  });

  testWidgets('shows the masked number and expiry', (tester) async {
    final c = await openFlow();
    await pumpDialog(tester, c);
    expect(find.text('Code sent to +2547****123'), findsOneWidget);
    expect(find.text('Code expires in 10:00'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a wrong code clears the field and shows attempts left', (tester) async {
    podAnswers.add(ApiException(
      'That code is wrong. 3 attempts left.',
      statusCode: 422,
      code: 'otp_invalid',
      details: {'ok': false, 'error': 'otp_invalid', 'attempts_left': 3},
    ));
    final c = await openFlow();
    await pumpDialog(tester, c);

    final confirm = find.byKey(const Key('confirm-code'));
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull, reason: 'needs 6 digits');

    await tester.enterText(find.byKey(const Key('delivery-code')), '12ab3456789');
    await tester.pump();
    expect(tester.widget<TextField>(find.byKey(const Key('delivery-code'))).controller!.text, '123456',
        reason: 'digits only, 6 max');

    await tester.tap(confirm);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(tester.widget<TextField>(find.byKey(const Key('delivery-code'))).controller!.text, isEmpty);
    expect(find.text('That code is wrong. 3 attempts left.'), findsOneWidget);
    expect(find.text('Attempts left: 3'), findsOneWidget);
    expect(c.screen, CompletionScreen.code);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Resend is disabled until resend_after', (tester) async {
    final c = await openFlow();
    await pumpDialog(tester, c);

    final resend = find.byKey(const Key('resend'));
    expect(tester.widget<TextButton>(resend).onPressed, isNull);
    expect(find.text('Resend in 1:00'), findsOneWidget);

    clock = t0.add(const Duration(seconds: 61));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.widget<TextButton>(resend).onPressed, isNotNull);
    expect(find.text('Resend code (4 left)'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
