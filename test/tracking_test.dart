import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';

import 'package:delivery/models/order.dart';
import 'package:delivery/services/api_client.dart';
import 'package:delivery/services/tracking_service.dart';
import 'package:delivery/state/point_throttle.dart';
import 'package:delivery/state/tracking_rules.dart';

OrderItemModel job(String id, String status, {String? ret, int? stop, String date = '2026-12-17'}) =>
    OrderItemModel.fromDeliveryJob({
      'name': id,
      'status': status,
      'return_status': ret,
      'stop_sequence': stop,
      'scheduled_date': date,
    });

final t0 = DateTime.utc(2026, 12, 17, 9);

LocationFix fix(double north, int seconds, {double accuracy = 10, double speed = -1}) => LocationFix(
      // ~1 m per 0.000009° of latitude.
      lat: -1.28 + north * 0.000009,
      lng: 36.81,
      accuracy: accuracy,
      speedMps: speed,
      time: t0.add(Duration(seconds: seconds)),
    );

class FakePermissions extends LocationPermissions {
  bool services = true;
  LocationPermission current = LocationPermission.denied;
  LocationPermission onRequest = LocationPermission.whileInUse;
  int requests = 0;
  int notificationRequests = 0;

  @override
  Future<bool> servicesEnabled() async => services;
  @override
  Future<LocationPermission> check() async => current;
  @override
  Future<LocationPermission> request() async {
    requests++;
    return current = onRequest;
  }

  @override
  Future<void> requestNotifications() async => notificationRequests++;
}

void main() {
  group('TrackingRules', () {
    test('goods are held when Out for Delivery, Arrived, Failed or a return is pending', () {
      for (final s in ['Out for Delivery', 'Arrived', 'Failed']) {
        expect(TrackingRules.holdsGoods(job('a', s)), isTrue, reason: s);
      }
      expect(TrackingRules.holdsGoods(job('a', 'Partially Delivered', ret: 'Pending')), isTrue);
      for (final s in ['Assigned', 'Accepted', 'Delivered', 'Returned', 'Cancelled', 'Pending Dispatch']) {
        expect(TrackingRules.holdsGoods(job('a', s)), isFalse, reason: s);
      }
      expect(TrackingRules.holdsGoods(job('a', 'Partially Delivered', ret: 'Returned')), isFalse);
    });

    test('track only while something is held', () {
      expect(TrackingRules.shouldTrack([job('a', 'Assigned'), job('b', 'Delivered')]), isFalse);
      expect(TrackingRules.shouldTrack([job('a', 'Assigned'), job('b', 'Failed')]), isTrue);
      expect(TrackingRules.shouldTrack([]), isFalse);
    });

    test('GPS job: Arrived first, then Out for Delivery by stop number, then date', () {
      expect(TrackingRules.gpsJob([job('o1', 'Out for Delivery', stop: 1), job('a', 'Arrived', stop: 3)])!.id, 'a');
      expect(
        TrackingRules.gpsJob([job('o3', 'Out for Delivery', stop: 3), job('o2', 'Out for Delivery', stop: 2)])!.id,
        'o2',
      );
      expect(
        TrackingRules.gpsJob([
          job('late', 'Out for Delivery', date: '2026-12-18'),
          job('early', 'Out for Delivery', date: '2026-12-16'),
        ])!.id,
        'early',
      );
    });

    test('only Failed or pending-return goods: no delivery_job (last location only)', () {
      expect(TrackingRules.gpsJob([job('f', 'Failed'), job('p', 'Partially Delivered', ret: 'Pending')]), isNull);
    });
  });

  group('PointThrottle', () {
    test('the first fix is sent; then every 30 s while not moving far', () {
      final t = PointThrottle();
      expect(t.accept(fix(0, 0)), isTrue);
      expect(t.accept(fix(25, 10)), isFalse);
      expect(t.accept(fix(30, 29)), isFalse);
      expect(t.accept(fix(30, 30)), isTrue, reason: 'moving slowly (25-30 m): the 30 s heartbeat applies');
    });

    test('moving 50 m sends early, but not more often than every 10 s', () {
      final t = PointThrottle()..accept(fix(0, 0));
      expect(t.accept(fix(60, 5)), isFalse, reason: 'too soon');
      expect(t.accept(fix(120, 10)), isTrue);
      expect(t.accept(fix(130, 20)), isFalse, reason: 'only 10 m from the last point');
    });

    test('fixes worse than 100 m are dropped', () {
      final t = PointThrottle();
      expect(t.accept(fix(0, 0, accuracy: 150)), isFalse);
      expect(t.accept(fix(0, 1, accuracy: 100)), isTrue);
      expect(t.accept(fix(500, 60, accuracy: 101)), isFalse);
    });

    test('standing still stretches the interval to 2 minutes; moving resets it', () {
      final t = PointThrottle()..accept(fix(0, 0));
      for (var s = 10; s <= 25; s += 5) {
        t.accept(fix(2, s));
      }
      expect(t.stationary, isTrue);
      expect(t.accept(fix(2, 40)), isFalse, reason: 'past 30 s but standing still');
      expect(t.accept(fix(3, 120)), isTrue);
      expect(t.accept(fix(80, 135)), isTrue, reason: 'moved 77 m');
      expect(t.stationary, isFalse);
    });

    test('speed in km/h, unknown speed left out', () {
      expect(fix(0, 0, speed: 10).speedKmh, 36);
      expect(fix(0, 0, speed: -1).speedKmh, isNull);
      expect(PointThrottle.distanceMetres(-1.28, 36.81, -1.28 + 0.009, 36.81), closeTo(1000, 5));
    });
  });

  group('TrackingService', () {
    late FakePermissions perms;
    late StreamController<LocationFix> fixes;
    late List<String> streamTexts;
    late List<Map<String, dynamic>> sent;
    late Object? sendError;

    TrackingService make() => TrackingService(
          permissions: perms,
          fixes: (text) {
            streamTexts.add(text);
            fixes = StreamController<LocationFix>();
            return fixes.stream;
          },
          send: (body) async {
            sent.add(body);
            final e = sendError;
            if (e != null) throw e;
          },
        );

    setUp(() {
      perms = FakePermissions();
      fixes = StreamController<LocationFix>();
      streamTexts = [];
      sent = [];
      sendError = null;
    });

    test('never tracks, or prompts, without goods held', () async {
      perms.current = LocationPermission.whileInUse;
      final t = make();
      await t.updateJobs([job('a', 'Assigned'), job('b', 'Delivered')]);
      expect(t.sharing, isFalse);
      expect(streamTexts, isEmpty);
      expect(perms.requests, 0);
    });

    test('starts when goods are held and permission is already granted; stops when nothing is held', () async {
      perms.current = LocationPermission.whileInUse;
      final t = make();
      await t.updateJobs([job('DJ-1', 'Out for Delivery')]);
      expect(t.sharing, isTrue);
      expect(streamTexts.single, 'Sharing your location while delivering DJ-1');
      expect(perms.requests, 0, reason: 'never prompts on its own');

      await t.updateJob(job('DJ-1', 'Delivered'));
      expect(t.sharing, isFalse);
    });

    test('sends throttled points with accuracy, speed and the delivery job', () async {
      perms.current = LocationPermission.whileInUse;
      final t = make();
      await t.updateJobs([job('DJ-1', 'Out for Delivery')]);
      fixes
        ..add(fix(0, 0, speed: 5))
        ..add(fix(1, 5))
        ..add(fix(300, 15, accuracy: 20));
      await pumpEventQueue();
      expect(sent, hasLength(2));
      expect(sent.first, {'lat': -1.28, 'lng': 36.81, 'accuracy': 10.0, 'speed': 18.0, 'delivery_job': 'DJ-1'});
      expect(sent.last.containsKey('speed'), isFalse);
    });

    test('only Failed goods: points go without delivery_job', () async {
      perms.current = LocationPermission.whileInUse;
      final t = make();
      await t.updateJobs([job('DJ-1', 'Failed')]);
      expect(streamTexts.single, 'Sharing your location while you have goods');
      fixes.add(fix(0, 0));
      await pumpEventQueue();
      expect(sent.single.containsKey('delivery_job'), isFalse);
    });

    test('the notification follows the job: arriving at another stop restarts the stream', () async {
      perms.current = LocationPermission.whileInUse;
      final t = make();
      await t.updateJobs([job('DJ-1', 'Out for Delivery', stop: 1), job('DJ-2', 'Out for Delivery', stop: 2)]);
      await t.updateJob(job('DJ-2', 'Arrived', stop: 2));
      expect(streamTexts, ['Sharing your location while delivering DJ-1', 'Sharing your location while delivering DJ-2']);
    });

    test('an offline point is dropped, not kept', () async {
      perms.current = LocationPermission.whileInUse;
      sendError = TimeoutException('t');
      final t = make();
      await t.updateJobs([job('DJ-1', 'Out for Delivery')]);
      fixes.add(fix(0, 0));
      await pumpEventQueue();
      sendError = null;
      fixes.add(fix(1, 31));
      await pumpEventQueue();
      expect(sent, hasLength(2), reason: 'the next point is new, the failed one is not resent');
      expect(sent.last['lat'], isNot(sent.first['lat']));
    });

    test('403 for the job: keep sharing without it and refresh jobs; 409 refreshes jobs', () async {
      perms.current = LocationPermission.whileInUse;
      var refreshes = 0;
      final t = make()..onJobsChanged = () => refreshes++;
      await t.updateJobs([job('DJ-1', 'Out for Delivery')]);
      sendError = ApiException('no', statusCode: 403, code: 'forbidden');
      fixes.add(fix(0, 0));
      await pumpEventQueue();
      expect(t.gpsJobId, isNull);
      expect(refreshes, 1);

      sendError = ApiException('moved on', statusCode: 409, code: 'invalid_transition');
      await t.updateJobs([job('DJ-2', 'Out for Delivery')]);
      fixes.add(fix(0, 0));
      await pumpEventQueue();
      expect(refreshes, 2);
    });

    test('reset (logout) stops and forgets everything', () async {
      perms.current = LocationPermission.whileInUse;
      final t = make();
      await t.updateJobs([job('DJ-1', 'Arrived')]);
      await t.reset();
      expect(t.sharing, isFalse);
      expect(t.shouldTrack, isFalse);
    });

    group('permission flow', () {
      test('explains, asks while-in-use, then notifications, then tracks', () async {
        final t = make();
        await t.updateJobs([job('DJ-1', 'Out for Delivery')]);
        expect(t.sharing, isFalse);
        expect(t.block, TrackingBlock.permission);

        var explained = 0;
        final r = await t.ensurePermission(explain: () async {
          explained++;
          return true;
        });
        expect(r, TrackingPermission.granted);
        expect([explained, perms.requests, perms.notificationRequests], [1, 1, 1]);
        expect(t.sharing, isTrue);
        expect(t.block, isNull);
      });

      test('"Not now" on the explanation: no system prompt, no tracking, banner', () async {
        final t = make();
        await t.updateJobs([job('DJ-1', 'Out for Delivery')]);
        expect(await t.ensurePermission(explain: () async => false), TrackingPermission.refused);
        expect(perms.requests, 0);
        expect(t.sharing, isFalse);
        expect(t.block, TrackingBlock.permission);
      });

      test('refused: no tracking, the Location-off banner shows; the delivery is not blocked', () async {
        perms.onRequest = LocationPermission.denied;
        final t = make();
        await t.updateJobs([job('DJ-1', 'Out for Delivery')]);
        expect(await t.ensurePermission(explain: () async => true), TrackingPermission.refused);
        expect(t.sharing, isFalse);
        expect(t.block, TrackingBlock.permission);
      });

      test('refused forever: no prompt, the banner opens Settings', () async {
        perms.current = LocationPermission.deniedForever;
        final t = make();
        await t.updateJobs([job('DJ-1', 'Out for Delivery')]);
        expect(await t.ensurePermission(explain: () async => true), TrackingPermission.refusedForever);
        expect(perms.requests, 0);
        expect(t.block, TrackingBlock.permissionForever);
      });

      test('location services off', () async {
        perms.services = false;
        final t = make();
        await t.updateJobs([job('DJ-1', 'Out for Delivery')]);
        expect(await t.ensurePermission(explain: () async => true), TrackingPermission.servicesOff);
        expect(t.block, TrackingBlock.servicesOff);
      });

      test('notifications refused still tracks (while-in-use is enough)', () async {
        perms.current = LocationPermission.whileInUse;
        final t = make();
        await t.updateJobs([job('DJ-1', 'Out for Delivery')]);
        expect(await t.ensurePermission(explain: () async => true), TrackingPermission.granted);
        expect(t.sharing, isTrue);
      });

      test('no banner when nothing is held', () async {
        final t = make();
        await t.updateJobs([job('DJ-1', 'Assigned')]);
        expect(t.block, isNull);
      });
    });
  });
}
