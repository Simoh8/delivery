import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:delivery/models/job_event.dart';
import 'package:delivery/models/order.dart';
import 'package:delivery/models/proof_of_delivery.dart';
import 'package:delivery/services/api_client.dart';
import 'package:delivery/services/completion_service.dart';
import 'package:delivery/services/job_event_service.dart';
import 'package:delivery/services/outbox.dart';
import 'package:delivery/services/outbox_store.dart';
import 'package:delivery/state/completion_controller.dart';

class FakeTimer implements Timer {
  @override
  void cancel() {}
  @override
  bool get isActive => false;
  @override
  int get tick => 0;
}

const ok = JobEventResult(JobEventOutcome.success, status: 'Accepted');
const offline = JobEventResult(JobEventOutcome.network, message: JobEventResult.noConnection);
const conflict = JobEventResult(JobEventOutcome.conflict, message: "Can't arrive a delivery that is Assigned");

JobEvent event(String job, String action, {String? reason}) =>
    JobEvent.create(deliveryJob: job, action: action, reason: reason, lat: -1.28, lng: 36.81);

void main() {
  sqfliteFfiInit();
  late SqfliteOutboxStore store;
  late List<Map<String, dynamic>> sent;
  late List<JobEventResult> answers;
  late List<Duration> scheduled;
  late String? user;
  late int jobRefreshes;

  Outbox make() => Outbox(
        store: store,
        send: (body) async {
          sent.add(body);
          return answers.isEmpty ? ok : answers.removeAt(0);
        },
        currentUser: () async => user,
        schedule: (delay, _) {
          scheduled.add(delay);
          return FakeTimer();
        },
      )..onJobsChanged = () => jobRefreshes++;

  setUp(() async {
    store = SqfliteOutboxStore(factory: databaseFactoryFfiNoIsolate, path: inMemoryDatabasePath);
    await store.clear();
    sent = [];
    answers = [];
    scheduled = [];
    user = 'rider.a@example.com';
    jobRefreshes = 0;
  });

  group('store', () {
    test('keeps rows in order, per user, with a schema version', () async {
      await store.add(kind: 'action', user: 'a', job: 'DJ-1', payload: {'action': 'start'});
      await store.add(kind: 'action', user: 'b', job: 'DJ-9', payload: {'action': 'accept'});
      await store.add(kind: 'action', user: 'a', job: 'DJ-1', payload: {'action': 'arrive'});
      final mine = await store.pending('a');
      expect(mine.map((i) => i.action), ['start', 'arrive']);
      await store.bumpAttempts(mine.first.id);
      expect((await store.pending('a')).first.attempts, 1);
      await store.remove(mine.first.id);
      expect((await store.pending('a')).map((i) => i.action), ['arrive']);

      final db = await databaseFactoryFfiNoIsolate.openDatabase(inMemoryDatabasePath);
      final columns = (await db.rawQuery('PRAGMA table_info(outbox)')).map((c) => c['name']);
      expect(columns, containsAll(['kind', 'schema', 'user', 'job', 'payload', 'created_at', 'attempts']));
      expect(await db.getVersion(), SqfliteOutboxStore.dbVersion);

      await store.clear();
      expect(await store.pending('b'), isEmpty);
    });
  });

  group('submitAction', () {
    test('online: sent once, nothing queued', () async {
      final o = make();
      final r = await o.submitAction(event('DJ-1', 'accept'));
      expect(r.outcome, JobEventOutcome.success);
      expect(sent, hasLength(1));
      expect(sent.single.containsKey('replayed'), isFalse);
      expect(o.pendingCount, 0);
    });

    test('offline: queued with its client_event_id, "Pending sync", backoff scheduled', () async {
      answers.add(offline);
      final o = make();
      final e = event('DJ-1', 'start');
      final r = await o.submitAction(e);
      expect(r.outcome, JobEventOutcome.queued);
      expect(r.message, Outbox.savedMessage);
      expect(o.isPending('DJ-1'), isTrue);
      expect(o.offline, isTrue);
      expect(o.pending.single.payload['client_event_id'], e.clientEventId);
      expect(o.pending.single.payload['device_time'], e.deviceTime);
      expect(scheduled, [const Duration(seconds: 15)]);
    });

    test('a later action for a job with queued ones is queued too, to keep the order', () async {
      answers.add(offline);
      final o = make();
      await o.submitAction(event('DJ-1', 'start'));
      final r = await o.submitAction(event('DJ-1', 'arrive'));
      expect(r.outcome, JobEventOutcome.queued);
      expect(sent, hasLength(1), reason: 'arrive was not sent ahead of start');
      expect(o.pending.map((i) => i.action), ['start', 'arrive']);
    });

    test('JobEventService.submit goes through the outbox', () async {
      answers.add(offline);
      Outbox.instance = make();
      final r = await JobEventService.submit(event('DJ-1', 'accept'));
      expect(r.outcome, JobEventOutcome.queued);
      expect(Outbox.instance.pendingCount, 1);
    });
  });

  group('sync', () {
    test('replays in order with the same client_event_id and tap time, marked replayed', () async {
      answers.add(offline);
      final o = make();
      final start = event('DJ-1', 'start');
      final arrive = event('DJ-1', 'arrive');
      await o.submitAction(start);
      await o.submitAction(arrive);
      sent.clear();

      await o.sync();
      expect(sent.map((b) => b['action']), ['start', 'arrive']);
      expect(sent.map((b) => b['client_event_id']), [start.clientEventId, arrive.clientEventId]);
      expect(sent.first['device_time'], start.deviceTime);
      expect(sent.every((b) => b['replayed'] == 1), isTrue);
      expect(o.pendingCount, 0);
      expect(o.offline, isFalse);
      expect(jobRefreshes, 1);
    });

    test('a replay the server already applied (duplicate) counts as sent', () async {
      answers.add(offline);
      final o = make();
      await o.submitAction(event('DJ-1', 'accept'));
      answers.add(const JobEventResult(JobEventOutcome.success, duplicate: true));
      await o.sync();
      expect(o.pendingCount, 0);
    });

    test('still offline: stops at the first failure, keeps the rest, backs off 15/30/60/120 s', () async {
      answers.add(offline);
      final o = make();
      await o.submitAction(event('DJ-1', 'start'));
      answers.add(offline);
      await o.submitAction(event('DJ-2', 'accept')); // DJ-2 isn't pending yet, so it's tried and fails too
      answers.addAll([offline, offline, offline, offline]);
      await o.sync();
      await o.sync();
      await o.sync();
      expect(o.pendingCount, 2);
      expect((await store.pending(user!)).first.attempts, 3);
      expect(scheduled, [
        const Duration(seconds: 15),
        const Duration(seconds: 30),
        const Duration(seconds: 60),
        const Duration(minutes: 2),
        const Duration(minutes: 2),
      ]);
      expect(jobRefreshes, 0);
    });

    for (final refused in [
      conflict,
      const JobEventResult(JobEventOutcome.forbidden, message: JobEventResult.notAssigned),
      const JobEventResult(JobEventOutcome.notFound, message: 'Delivery Job DJ-1 not found'),
      const JobEventResult(JobEventOutcome.invalid, message: 'A reason is required'),
    ]) {
      test('${refused.outcome.name}: drops it and the later actions for that job, reports, refreshes', () async {
        answers.add(offline);
        final o = make();
        await o.submitAction(event('DJ-1', 'start'));
        await o.submitAction(event('DJ-1', 'arrive'));
        answers.addAll([offline]);
        await o.submitAction(event('DJ-2', 'accept'));
        sent.clear();

        answers.addAll([refused, ok]);
        await o.sync();
        expect(sent.map((b) => '${b['delivery_job']} ${b['action']}'), ['DJ-1 start', 'DJ-2 accept']);
        expect(o.pendingCount, 0);
        expect(o.problems.map((p) => p.action), ['start', 'arrive']);
        expect(o.problems.first.label, 'Start delivery for DJ-1 wasn\'t saved: ${refused.message}');
        expect(o.problems.last.message, Outbox.earlierFailed);
        expect(jobRefreshes, 1);
        o.dismissProblems();
        expect(o.problems, isEmpty);
      });
    }

    test('an expired session stops the sync and keeps the queue', () async {
      answers.add(offline);
      final o = make();
      await o.submitAction(event('DJ-1', 'start'));
      answers.add(const JobEventResult(JobEventOutcome.sessionExpired, message: 'expired'));
      await o.sync();
      expect(o.pendingCount, 1);
      expect(o.problems, isEmpty);
    });

    test("another rider's rows are never sent", () async {
      await store.add(kind: 'action', user: 'someone.else', job: 'DJ-9', payload: {'action': 'accept'});
      final o = make();
      await o.load();
      await o.sync();
      expect(sent, isEmpty);
      expect(o.pendingCount, 0);
    });

    test('a successful request elsewhere (kick) sends the queue', () async {
      answers.add(offline);
      final o = make();
      await o.submitAction(event('DJ-1', 'accept'));
      o.kick();
      await pumpEventQueue();
      expect(o.pendingCount, 0);
      expect(o.offline, isFalse);
    });
  });

  test('logout/login: clearAll forgets everything', () async {
    answers.add(offline);
    final o = make();
    await o.submitAction(event('DJ-1', 'start'));
    await o.clearAll();
    expect(o.pendingCount, 0);
    expect(await store.pending(user!), isEmpty);
    expect(o.offline, isFalse);
  });

  group('privacy', () {
    test('only job-event fields are stored; Complete delivery is never queued', () async {
      answers.addAll([offline, offline]);
      final o = make();
      await o.submitAction(event('DJ-1', 'fail', reason: 'Other'));
      final payload = o.pending.single.payload;
      expect(payload.keys.toSet().difference(Outbox.allowedFields), isEmpty);
      final r = await o.submitAction(event('DJ-2', 'complete'));
      expect(r.outcome, JobEventOutcome.network, reason: 'not queued');
      expect(o.pendingCount, 1);
    });

    test('nothing from Complete delivery (code, photos, signature) ever reaches the outbox', () async {
      Outbox.instance = make();
      const code = '864213';
      final c = CompletionController(
        job: OrderItemModel.fromDeliveryJob({'name': 'DJ-1', 'status': 'Arrived', 'otp_required': true}),
        requestOtp: (_, __) async => OtpSendInfo(sentTo: '+2547****123', expiresAt: DateTime.now().add(const Duration(minutes: 10))),
        submit: (_) async => throw TimeoutException('offline'),
        reloadJob: (_) async => null,
        readPosition: () async => null,
        memory: OtpSendMemory(),
      )..updateForm(recipientName: 'Jane');
      await c.proceed();
      await c.submitCode(code);
      expect(c.canRetry, isTrue);
      expect(await store.pending(user!), isEmpty);
      c.dispose();
    });
  });

  group('overlay', () {
    OrderItemModel job(String id, String status) => OrderItemModel.fromDeliveryJob({'name': id, 'status': status});
    OutboxItem item(String job, String action) => OutboxItem(
          id: 0,
          kind: 'action',
          user: 'u',
          job: job,
          payload: {'action': action},
          createdAt: DateTime(2026),
        );

    test('applies queued actions as Pending sync, hides rejected jobs', () {
      final jobs = [job('a', 'Accepted'), job('b', 'Assigned'), job('c', 'Assigned'), job('d', 'Partially Delivered')];
      final result = Outbox.overlay(
        jobs,
        [item('a', 'start'), item('a', 'arrive'), item('b', 'reject'), item('d', 'return_items')],
        Outbox.fallbackResults,
      );
      expect(result.map((j) => j.id), ['a', 'c', 'd']);
      expect(result[0].status, 'Arrived');
      expect(result[0].pendingSync, isTrue);
      expect(result[1].pendingSync, isFalse);
      expect(result[2].status, 'Partially Delivered');
      expect(result[2].returnStatus, 'Returned');
    });

    test("uses the lifecycle rules' action results when cached", () {
      final r = Outbox.overlay([job('a', 'Assigned')], [item('a', 'accept')], {'accept': 'Accepted (server)'});
      expect(r.single.status, 'Accepted (server)');
      expect(Outbox.expectedStatus('arrive', null), 'Arrived');
    });
  });

  test('ApiException from a replay maps to a refusal (sanity check of the real sender)', () {
    expect(
      JobEventResult.fromError(ApiException('x', statusCode: 409, code: 'invalid_transition')).outcome,
      JobEventOutcome.conflict,
    );
  });
}
