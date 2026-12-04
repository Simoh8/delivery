import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:delivery/models/availability.dart';
import 'package:delivery/services/api_client.dart';
import 'package:delivery/state/availability_controller.dart';

RiderAvailability avail(AvailabilityStatus s, [String? job]) =>
    RiderAvailability(status: s, currentDeliveryJob: job);

Future<RiderAvailability> noSet(AvailabilityStatus _) async => throw StateError('set should not be called');

void main() {
  group('RiderAvailability.fromJson', () {
    test('maps backend statuses', () {
      expect(RiderAvailability.fromJson({'status': 'Available'}).status, AvailabilityStatus.available);
      expect(RiderAvailability.fromJson({'status': 'On Break'}).status, AvailabilityStatus.onBreak);
      expect(RiderAvailability.fromJson({'status': 'Busy'}).status, AvailabilityStatus.busy);
    });

    test('Offline, Unavailable and no record are all Off duty', () {
      expect(RiderAvailability.fromJson({'status': 'Offline'}).status, AvailabilityStatus.offDuty);
      expect(RiderAvailability.fromJson({'status': 'Unavailable'}).status, AvailabilityStatus.offDuty);
      expect(RiderAvailability.fromJson({'status': null}).status, AvailabilityStatus.offDuty);
      expect(RiderAvailability.fromJson(null).status, AvailabilityStatus.offDuty);
      expect(AvailabilityStatus.offDuty.label, 'Off duty');
      expect(AvailabilityStatus.offDuty.apiValue, 'Offline');
    });

    test('Busy is not selectable', () {
      expect(AvailabilityStatus.selectable, isNot(contains(AvailabilityStatus.busy)));
    });

    test('keeps current_delivery_job', () {
      final a = RiderAvailability.fromJson({'status': 'Busy', 'current_delivery_job': 'DJ-2026-00002'});
      expect(a.currentDeliveryJob, 'DJ-2026-00002');
      expect(RiderAvailability.fromJson({'status': 'Available', 'current_delivery_job': null}).currentDeliveryJob,
          isNull);
    });
  });

  group('AvailabilityController', () {
    test('load shows the server status', () async {
      final c = AvailabilityController(fetch: () async => avail(AvailabilityStatus.onBreak), set: noSet);
      await c.load();
      expect(c.shown, AvailabilityStatus.onBreak);
      expect(c.loading, isFalse);
      expect(c.canChange, isTrue);
    });

    test('a failed load leaves nothing selectable and offers the error', () async {
      final c = AvailabilityController(fetch: () async => throw TimeoutException('t'), set: noSet);
      await c.load();
      expect(c.current, isNull);
      expect(c.loadError, AvailabilityController.noConnection);
      expect(c.canChange, isFalse);
    });

    test('a change shows immediately, saves, then takes the server status', () async {
      final pending = Completer<RiderAvailability>();
      final c = AvailabilityController(
        fetch: () async => avail(AvailabilityStatus.offDuty),
        set: (_) => pending.future,
      );
      await c.load();

      final saving = c.select(AvailabilityStatus.available);
      expect(c.shown, AvailabilityStatus.available);
      expect(c.saving, isTrue);
      expect(c.canChange, isFalse);

      pending.complete(avail(AvailabilityStatus.available));
      await saving;
      expect(c.saving, isFalse);
      expect(c.current!.status, AvailabilityStatus.available);
      expect(c.takeMessage(), isNull);
    });

    test('409 on_delivery reverts and shows the backend message once', () async {
      const message = "Availability can't be changed while a delivery is in progress (DJ-2026-00011: Failed).";
      final c = AvailabilityController(
        fetch: () async => avail(AvailabilityStatus.available),
        set: (_) async => throw ApiException(message, statusCode: 409, code: 'on_delivery'),
      );
      await c.load();
      await c.select(AvailabilityStatus.offDuty);
      expect(c.shown, AvailabilityStatus.available);
      expect(c.saving, isFalse);
      expect(c.takeMessage(), message);
      expect(c.takeMessage(), isNull);
    });

    test('a network error reverts and says no connection', () async {
      final c = AvailabilityController(
        fetch: () async => avail(AvailabilityStatus.onBreak),
        set: (_) async => throw TimeoutException('t'),
      );
      await c.load();
      await c.select(AvailabilityStatus.available);
      expect(c.shown, AvailabilityStatus.onBreak);
      expect(c.takeMessage(), AvailabilityController.noConnection);
    });

    test('a second tap while saving is ignored', () async {
      final pending = Completer<RiderAvailability>();
      var calls = 0;
      final c = AvailabilityController(
        fetch: () async => avail(AvailabilityStatus.offDuty),
        set: (_) {
          calls++;
          return pending.future;
        },
      );
      await c.load();
      final first = c.select(AvailabilityStatus.available);
      await c.select(AvailabilityStatus.onBreak);
      expect(calls, 1);
      expect(c.shown, AvailabilityStatus.available);
      pending.complete(avail(AvailabilityStatus.available));
      await first;
    });

    test('Busy is read-only', () async {
      final c = AvailabilityController(
        fetch: () async => avail(AvailabilityStatus.busy, 'DJ-2026-00002'),
        set: noSet,
      );
      await c.load();
      expect(c.isBusy, isTrue);
      expect(c.canChange, isFalse);
      await c.select(AvailabilityStatus.available);
      expect(c.shown, AvailabilityStatus.busy);
    });

    test('choosing the current status does nothing', () async {
      final c = AvailabilityController(fetch: () async => avail(AvailabilityStatus.onBreak), set: noSet);
      await c.load();
      await c.select(AvailabilityStatus.onBreak);
      expect(c.saving, isFalse);
    });
  });
}
