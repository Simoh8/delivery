import 'package:delivery/constants/app_constants.dart';
import 'package:delivery/models/job_event.dart';
import 'package:delivery/services/api_client.dart';
import 'package:delivery/services/outbox.dart';

enum JobEventOutcome {
  /// Applied (or already applied: a replay of the same client_event_id).
  success,

  /// 409: not allowed in the job's current status, or the event id was
  /// reused. [JobEventResult.status] holds the job's real status.
  conflict,

  /// 403: the job is no longer this rider's.
  forbidden,

  /// 404: the job doesn't exist.
  notFound,

  /// 422: a missing or invalid reason, notes or parameter.
  invalid,

  /// No answer (timeout, no connection) or a temporary server problem:
  /// safe to resend the same event.
  network,

  /// The session couldn't be renewed; the app is already going to login.
  sessionExpired,

  /// Offline: saved in the outbox, sent when a connection is back.
  queued,
}

class JobEventResult {
  static const noConnection = 'No connection — try again';
  static const notAssigned = 'This delivery is no longer assigned to you';

  final JobEventOutcome outcome;

  /// Text to show the rider (empty on success).
  final String message;

  /// The job's status from the response (success and conflict).
  final String? status;

  /// True when the backend had already applied this client_event_id.
  final bool duplicate;

  /// The job's return_status from the response (e.g. `Returned`).
  final String? returnStatus;

  const JobEventResult(
    this.outcome, {
    this.message = '',
    this.status,
    this.duplicate = false,
    this.returnStatus,
  });

  /// From a 2xx response body.
  factory JobEventResult.fromResponse(Map<String, dynamic> body) {
    final msg = body['message'];
    if (msg is Map && msg['ok'] == true && msg['job'] is Map) {
      final job = msg['job'] as Map;
      return JobEventResult(
        JobEventOutcome.success,
        status: job['status']?.toString(),
        duplicate: msg['duplicate'] == true,
        returnStatus: job['return_status']?.toString(),
      );
    }
    // Unreadable success body: the action may have applied, and resending the
    // same event is safe, so let the rider retry.
    return const JobEventResult(JobEventOutcome.network, message: 'Unexpected response — try again');
  }

  /// From an error. Branches on the contract's `error` code first, then on
  /// the HTTP status.
  factory JobEventResult.fromError(Object error) {
    if (error is SessionExpiredException) {
      return JobEventResult(JobEventOutcome.sessionExpired, message: error.message);
    }
    if (error is! ApiException) {
      return const JobEventResult(JobEventOutcome.network, message: noConnection);
    }
    final job = error.details?['job'];
    final status = job is Map ? job['status']?.toString() : null;

    switch (error.code) {
      case 'invalid_transition':
      case 'event_id_conflict':
        return JobEventResult(JobEventOutcome.conflict, message: error.message, status: status);
      case 'forbidden':
        return const JobEventResult(JobEventOutcome.forbidden, message: notAssigned);
      case 'not_found':
        return JobEventResult(JobEventOutcome.notFound, message: error.message);
      case 'validation_error':
        return JobEventResult(JobEventOutcome.invalid, message: error.message);
    }
    switch (error.statusCode) {
      case 409:
        return JobEventResult(JobEventOutcome.conflict, message: error.message, status: status);
      case 403:
        return const JobEventResult(JobEventOutcome.forbidden, message: notAssigned);
      case 404:
        return JobEventResult(JobEventOutcome.notFound, message: error.message);
      case 422:
        return JobEventResult(JobEventOutcome.invalid, message: error.message);
    }
    // 401 "session renewed", 5xx and the like: resend the same event.
    return JobEventResult(JobEventOutcome.network, message: error.message);
  }
}

class JobEventService {
  JobEventService._();

  /// Sends [event], or queues it in the [Outbox] when offline. Never throws.
  static Future<JobEventResult> submit(JobEvent event) => Outbox.instance.submitAction(event);

  /// Sends a submit_job_event body once (used by the outbox).
  static Future<JobEventResult> send(Map<String, dynamic> body) async {
    try {
      final response = await ApiClient.rider(() => ApiClient.post(AppConstants.submitJobEventEndpoint, body));
      return JobEventResult.fromResponse(response);
    } catch (e) {
      return JobEventResult.fromError(e);
    }
  }
}
