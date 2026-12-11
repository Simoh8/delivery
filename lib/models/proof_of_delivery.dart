import 'package:uuid/uuid.dart';

import 'package:delivery/models/job_event.dart';
import 'package:delivery/services/api_client.dart';
import 'package:delivery/services/job_event_service.dart';
import 'package:delivery/utils/server_time.dart';

/// One delivery-code send (rider_api.request_delivery_otp). Never holds the
/// code: the server doesn't return it.
class OtpSendInfo {
  /// Masked phone number, e.g. `+2547****123`. Null when the app only knows
  /// that a code was sent earlier (otp_cooldown after a restart).
  final String? sentTo;
  final String channel;

  /// UTC.
  final DateTime? expiresAt;

  /// UTC. Resend is allowed from this moment.
  final DateTime? resendAfter;
  final int? sendsLeft;

  const OtpSendInfo({this.sentTo, this.channel = 'sms', this.expiresAt, this.resendAfter, this.sendsLeft});

  /// Parses the `message` object of a 200 response.
  factory OtpSendInfo.fromJson(Map<String, dynamic> msg) => OtpSendInfo(
        sentTo: msg['sent_to']?.toString(),
        channel: msg['channel']?.toString() ?? 'sms',
        expiresAt: parseServerTime(msg['expires_at']),
        resendAfter: parseServerTime(msg['resend_after']),
        sendsLeft: (msg['sends_left'] as num?)?.toInt(),
      );

  /// On a development server the code shows on the Delivery Job form instead.
  bool get isDeveloperConsole => channel == 'developer_console';

  OtpSendInfo withResendAfter(DateTime? resendAfter) => OtpSendInfo(
        sentTo: sentTo,
        channel: channel,
        expiresAt: expiresAt,
        resendAfter: resendAfter ?? this.resendAfter,
        sendsLeft: sendsLeft,
      );
}

/// One tap of "Confirm delivery" (delivery_ops_api.submit_proof_of_delivery).
///
/// Built once per tap; Retry resends the same instance, so the backend sees
/// the same client_event_id. The code lives here only in memory for that
/// retry and is never logged: [toString] hides it.
class PodSubmission {
  final String deliveryJob;
  final String clientEventId;
  final String deviceTime;
  final String outcome;
  final String recipientName;
  final String? recipientPhone;
  final String? notes;
  final String? otp;
  final double? lat;
  final double? lng;

  const PodSubmission._({
    required this.deliveryJob,
    required this.clientEventId,
    required this.deviceTime,
    required this.outcome,
    required this.recipientName,
    this.recipientPhone,
    this.notes,
    this.otp,
    this.lat,
    this.lng,
  });

  factory PodSubmission.create({
    required String deliveryJob,
    required String outcome,
    required String recipientName,
    String? recipientPhone,
    String? notes,
    String? otp,
    DateTime? tappedAt,
    double? lat,
    double? lng,
  }) =>
      PodSubmission._(
        deliveryJob: deliveryJob,
        clientEventId: const Uuid().v4(),
        deviceTime: formatDeviceTime(tappedAt ?? DateTime.now()),
        outcome: outcome,
        recipientName: recipientName,
        recipientPhone: recipientPhone,
        notes: notes,
        otp: otp,
        lat: lat,
        lng: lng,
      );

  Map<String, dynamic> toJson() => {
        'delivery_job': deliveryJob,
        'client_event_id': clientEventId,
        'device_time': deviceTime,
        'outcome': outcome,
        'recipient_name': recipientName,
        if (recipientPhone != null && recipientPhone!.isNotEmpty) 'recipient_phone': recipientPhone,
        if (notes != null && notes!.isNotEmpty) 'notes': notes,
        if (otp != null && otp!.isNotEmpty) 'otp': otp,
        if (lat != null) 'lat': lat,
        if (lng != null) 'lng': lng,
      };

  @override
  String toString() => 'PodSubmission($deliveryJob, $outcome, $clientEventId, otp: ${otp == null ? 'none' : '******'})';
}

/// A successful submit_proof_of_delivery (or a replay of one).
class PodResult {
  final String? status;

  /// `OTP`, `Dispatcher override` or `Not required`.
  final String? verificationMethod;
  final bool duplicate;

  const PodResult({this.status, this.verificationMethod, this.duplicate = false});

  /// From a 2xx body. An unreadable body throws an [ApiException] without a
  /// status, which counts as a network problem: resending is safe.
  factory PodResult.fromResponse(Map<String, dynamic> body) {
    final msg = body['message'];
    if (msg is Map && msg['ok'] == true) {
      final job = msg['job'];
      return PodResult(
        status: (job is Map ? job['status'] : msg['job_status'])?.toString(),
        verificationMethod: msg['verification_method']?.toString(),
        duplicate: msg['duplicate'] == true,
      );
    }
    throw ApiException('Unexpected response — try again');
  }
}

enum CompletionErrorKind {
  /// Wrong code; [CompletionError.attemptsLeft] says how many tries remain.
  otpInvalid,

  /// Expired, locked or never sent: a new code is needed.
  otpNeedsNewCode,

  /// A code was sent less than a minute ago.
  cooldown,

  /// No code can be sent (no phone, SMS down or failing, send limit): the
  /// dispatcher has to allow completion without one.
  needsDispatcher,

  /// The job needs a code after all.
  otpRequired,
  network,
  conflict,
  forbidden,
  notFound,
  invalid,
  sessionExpired,
}

/// A failed request in the completion flow, classified by the contract's
/// `error` code (then by HTTP status).
class CompletionError {
  final CompletionErrorKind kind;
  final String message;
  final String? code;
  final int? attemptsLeft;

  /// UTC, from otp_cooldown.
  final DateTime? resendAfter;

  /// The job's current status, from 409 bodies that include `job`.
  final String? jobStatus;

  const CompletionError(
    this.kind,
    this.message, {
    this.code,
    this.attemptsLeft,
    this.resendAfter,
    this.jobStatus,
  });

  factory CompletionError.fromError(Object error) {
    if (error is SessionExpiredException) {
      return CompletionError(CompletionErrorKind.sessionExpired, error.message);
    }
    if (error is! ApiException) {
      return const CompletionError(CompletionErrorKind.network, JobEventResult.noConnection);
    }

    final d = error.details;
    final job = d?['job'];
    final jobStatus = job is Map ? job['status']?.toString() : null;
    final attemptsLeft = (d?['attempts_left'] as num?)?.toInt();
    CompletionError of(CompletionErrorKind kind, [String? message]) => CompletionError(
          kind,
          message ?? error.message,
          code: error.code,
          attemptsLeft: attemptsLeft,
          resendAfter: parseServerTime(d?['resend_after']),
          jobStatus: jobStatus,
        );

    switch (error.code) {
      case 'otp_invalid':
        return of(CompletionErrorKind.otpInvalid);
      case 'otp_expired':
      case 'otp_locked':
      case 'otp_not_requested':
        return of(CompletionErrorKind.otpNeedsNewCode);
      case 'otp_cooldown':
        return of(CompletionErrorKind.cooldown);
      case 'otp_send_limit':
      case 'no_customer_phone':
      case 'sms_unavailable':
      case 'sms_failed':
        return of(CompletionErrorKind.needsDispatcher);
      case 'otp_required':
        return of(CompletionErrorKind.otpRequired);
      case 'invalid_transition':
      case 'event_id_conflict':
        return of(CompletionErrorKind.conflict);
      case 'forbidden':
        return of(CompletionErrorKind.forbidden, JobEventResult.notAssigned);
      case 'not_found':
        return of(CompletionErrorKind.notFound);
      case 'validation_error':
        return of(CompletionErrorKind.invalid);
    }
    switch (error.statusCode) {
      case 409:
        return of(CompletionErrorKind.conflict);
      case 403:
        return of(CompletionErrorKind.forbidden, JobEventResult.notAssigned);
      case 404:
        return of(CompletionErrorKind.notFound);
      case 422:
        return of(CompletionErrorKind.invalid);
    }
    // 401 "session renewed", 5xx, unreadable bodies: resending is safe.
    return of(CompletionErrorKind.network);
  }
}
