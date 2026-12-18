import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:delivery/constants/job_actions.dart';
import 'package:delivery/models/job_event.dart';
import 'package:delivery/models/order.dart';
import 'package:delivery/services/job_event_service.dart';
import 'package:delivery/services/outbox_store.dart';
import 'package:delivery/services/session_manager.dart';

typedef ActionSender = Future<JobEventResult> Function(Map<String, dynamic> body);
typedef RetryScheduler = Timer Function(Duration delay, void Function() callback);

/// A queued action the server refused during sync, shown to the rider.
class SyncProblem {
  final String job;
  final String action;
  final String message;

  const SyncProblem(this.job, this.action, this.message);

  String get label => '${JobActions.styles[action]?.label ?? action} for $job wasn\'t saved: $message';
}

/// Job actions taken while offline, sent in order once a request gets
/// through.
///
/// Only submit_job_event bodies are queued: never the delivery code, photos,
/// signatures or anything from Complete delivery, which stay online-only.
/// Location points are not queued yet (see BACKLOG).
class Outbox extends ChangeNotifier {
  Outbox({
    OutboxStore? store,
    ActionSender? send,
    Future<String?> Function()? currentUser,
    RetryScheduler? schedule,
  })  : _store = store ?? SqfliteOutboxStore(),
        _send = send ?? JobEventService.send,
        _currentUser = currentUser ?? SessionManager.currentEmail,
        _schedule = schedule ?? Timer.new;

  static Outbox instance = Outbox();

  /// The only fields a queued action may contain.
  static const allowedFields = {
    'delivery_job', 'action', 'client_event_id', 'device_time', 'lat', 'lng', 'reason', 'notes',
  };

  /// Backoff while offline; the last step repeats.
  static const backoff = [Duration(seconds: 15), Duration(seconds: 30), Duration(seconds: 60), Duration(minutes: 2)];

  static const savedMessage = 'Saved — will sync when online';
  static const earlierFailed = 'an earlier action for this delivery wasn\'t saved';

  /// Expected status after each action when the lifecycle rules aren't cached
  /// (contract §15).
  static const fallbackResults = {
    'accept': 'Accepted',
    'reject': 'Pending Dispatch',
    'start': 'Out for Delivery',
    'arrive': 'Arrived',
    'fail': 'Failed',
    'return': 'Returned',
  };

  final OutboxStore _store;
  final ActionSender _send;
  final Future<String?> Function() _currentUser;
  final RetryScheduler _schedule;

  /// Called after sync changed something on the server, to refresh jobs.
  VoidCallback? onJobsChanged;

  List<OutboxItem> _pending = const [];
  final List<SyncProblem> _problems = [];
  bool _syncing = false;
  bool _offline = false;
  Future<void>? _running;
  Timer? _retry;
  int _backoffStep = 0;

  List<OutboxItem> get pending => _pending;
  int get pendingCount => _pending.length;
  List<SyncProblem> get problems => List.unmodifiable(_problems);
  bool get syncing => _syncing;

  /// The last send failed for lack of a connection.
  bool get offline => _offline;

  bool isPending(String job) => _pending.any((i) => i.job == job);

  /// Loads what's queued (app start) and tries to send it.
  Future<void> load() async {
    await _reload();
    if (_pending.isNotEmpty) unawaited(sync());
  }

  /// Sends a job action now, or queues it when offline (or when earlier
  /// actions for the same job are still queued, to keep the order).
  Future<JobEventResult> submitAction(JobEvent event) async {
    if (isPending(event.deliveryJob)) {
      return await _enqueue(event) ? _queued() : const JobEventResult(JobEventOutcome.network, message: JobEventResult.noConnection);
    }
    final result = await _send(event.toJson());
    if (result.outcome == JobEventOutcome.network) {
      if (await _enqueue(event)) {
        _wentOffline();
        notifyListeners();
        return _queued();
      }
      return result; // couldn't store it: the screen offers Retry
    }
    _cameOnline();
    if (_pending.isNotEmpty) unawaited(sync());
    return result;
  }

  /// A request got through elsewhere: we're online, so send what's queued.
  void kick() {
    _cameOnline();
    if (_pending.isNotEmpty) unawaited(sync());
  }

  /// Sends queued actions oldest first, each with its original
  /// client_event_id and tap time, marked `replayed`. Stops at the first
  /// network error. A refused action (409/403/404/422) is dropped together
  /// with the later ones for that job, and reported.
  Future<void> sync() => _running ??= _sync().whenComplete(() => _running = null);

  Future<void> _sync() async {
    final user = await _currentUser();
    if (user == null) return;
    _syncing = true;
    notifyListeners();
    var changed = false;
    try {
      final items = await _store.pending(user);
      final failedJobs = <String>{};
      queue:
      for (final item in items) {
        if (failedJobs.contains(item.job)) {
          await _store.remove(item.id);
          _problems.add(SyncProblem(item.job, item.action, earlierFailed));
          continue;
        }
        final result = await _send({...item.payload, 'replayed': 1});
        switch (result.outcome) {
          case JobEventOutcome.success:
            await _store.remove(item.id);
            _cameOnline();
            changed = true;
          case JobEventOutcome.network:
            await _store.bumpAttempts(item.id);
            _wentOffline();
            break queue;
          case JobEventOutcome.sessionExpired:
            break queue; // kept; cleared at the next login
          case JobEventOutcome.conflict:
          case JobEventOutcome.forbidden:
          case JobEventOutcome.notFound:
          case JobEventOutcome.invalid:
          case JobEventOutcome.queued:
            await _store.remove(item.id);
            failedJobs.add(item.job);
            _problems.add(SyncProblem(item.job, item.action, result.message));
            changed = true;
        }
      }
    } finally {
      _syncing = false;
      await _reload();
      notifyListeners();
    }
    if (changed) onJobsChanged?.call();
  }

  void dismissProblems() {
    _problems.clear();
    notifyListeners();
  }

  /// Logout and login: forget everything queued.
  Future<void> clearAll() async {
    _retry?.cancel();
    _retry = null;
    await _store.clear();
    _pending = const [];
    _problems.clear();
    _offline = false;
    _backoffStep = 0;
    notifyListeners();
  }

  /// [jobs] as they will be once the queue is sent: queued actions applied
  /// (with [OrderItemModel.pendingSync]), rejected jobs left out.
  List<OrderItemModel> applyPending(List<OrderItemModel> jobs, {Map<String, String>? actionResults}) =>
      overlay(jobs, _pending, actionResults ?? fallbackResults);

  static List<OrderItemModel> overlay(
    List<OrderItemModel> jobs,
    List<OutboxItem> pending,
    Map<String, String> actionResults,
  ) {
    if (pending.isEmpty) return jobs;
    final result = <OrderItemModel>[];
    for (final job in jobs) {
      final actions = pending.where((i) => i.job == job.id && i.kind == 'action').map((i) => i.action).toList();
      if (actions.isEmpty) {
        result.add(job);
        continue;
      }
      if (actions.contains(JobActions.reject)) continue;
      var j = job;
      for (final a in actions) {
        j = j.withPendingAction(
          status: actionResults[a] ?? fallbackResults[a],
          returnStatus: a == JobActions.returnItems ? 'Returned' : null,
        );
      }
      result.add(j);
    }
    return result;
  }

  static String? expectedStatus(String action, Map<String, String>? actionResults) =>
      (actionResults ?? const {})[action] ?? fallbackResults[action];

  Future<bool> _enqueue(JobEvent event) async {
    final user = await _currentUser();
    if (user == null) return false;
    final body = event.toJson();
    // Belt and braces: nothing but a job-event body is ever stored.
    body.removeWhere((key, _) => !allowedFields.contains(key));
    if (!JobActions.styles.containsKey(event.action) || event.action == JobActions.complete) return false;
    try {
      await _store.add(kind: 'action', user: user, job: event.deliveryJob, payload: body);
      await _reload();
      return true;
    } catch (_) {
      return false;
    }
  }

  JobEventResult _queued() {
    notifyListeners();
    return const JobEventResult(JobEventOutcome.queued, message: savedMessage);
  }

  void _wentOffline() {
    _offline = true;
    _retry?.cancel();
    final delay = backoff[_backoffStep.clamp(0, backoff.length - 1)];
    if (_backoffStep < backoff.length - 1) _backoffStep++;
    _retry = _schedule(delay, () {
      _retry = null;
      unawaited(sync());
    });
  }

  void _cameOnline() {
    _offline = false;
    _backoffStep = 0;
    _retry?.cancel();
    _retry = null;
  }

  Future<void> _reload() async {
    final user = await _currentUser();
    try {
      _pending = user == null ? const [] : await _store.pending(user);
    } catch (_) {
      _pending = const [];
    }
  }
}
