import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import 'package:delivery/models/lifecycle_meta.dart';
import 'package:delivery/models/order.dart';
import 'package:delivery/models/proof_of_delivery.dart';
import 'package:delivery/services/completion_service.dart';
import 'package:delivery/services/job_event_service.dart';
import 'package:delivery/services/location_service.dart';
import 'package:delivery/state/pod_uploads.dart';

typedef OtpRequester = Future<OtpSendInfo> Function(String deliveryJob, String clientEventId);
typedef PodSubmitter = Future<PodResult> Function(PodSubmission submission);
typedef JobReloader = Future<OrderItemModel?> Function(String deliveryJob);
typedef PositionReader = Future<({double lat, double lng})?> Function();

/// What the completion flow is showing.
enum CompletionScreen {
  /// Outcome and recipient details.
  form,

  /// The customer-code modal.
  code,

  /// No code can be sent; the dispatcher has to allow it.
  dispatcher,

  /// Completed.
  done,

  /// Left the flow (job changed, no longer the rider's, or logged out).
  exited,
}

enum CompletionBusy { none, sending, submitting, checking }

enum CompletionExit { conflict, gone, sessionExpired }

/// State for completing an Arrived job: outcome and recipient, then (when the
/// job needs it) the customer's code, then submit_proof_of_delivery.
///
/// The code itself is never kept here: the modal's text field holds it, and a
/// submission keeps it in memory only so Retry can resend the same request.
class CompletionController extends ChangeNotifier {
  CompletionController({
    required OrderItemModel job,
    this.rules = const CompletionRules(),
    OtpRequester? requestOtp,
    PodSubmitter? submit,
    JobReloader? reloadJob,
    PositionReader? readPosition,
    DateTime Function()? now,
    OtpSendMemory? memory,
    PodUploads? uploads,
  })  : _job = job,
        _requestOtp = requestOtp ?? CompletionService.requestOtp,
        _submitPod = submit ?? CompletionService.submit,
        _reloadJob = reloadJob ?? CompletionService.reloadJob,
        _readPosition = readPosition ?? _quickPosition,
        now = now ?? DateTime.now,
        _memory = memory ?? OtpSendMemory.shared,
        uploads = uploads ??
            PodUploads(deliveryJob: job.id, maxPhotos: rules.maxPhotos, maxBytes: rules.maxFileBytes),
        outcome = rules.outcomes.isNotEmpty ? rules.outcomes.first : CompletionRules.delivered {
    for (final line in job.lines) {
      _delivered[line.row] = line.qty;
    }
    this.uploads
      ..addListener(_notify)
      ..onFatal = (e) {
        _fail(e, retry: () async {});
        _notify();
      };
  }

  static const askDispatcher = 'Ask the dispatcher to confirm this delivery';
  static const notApprovedYet = 'Not approved yet — try again in a moment';
  static const alreadySent = 'A code was already sent to the customer';

  final CompletionRules rules;
  final DateTime Function() now;
  final OtpRequester _requestOtp;
  final PodSubmitter _submitPod;
  final JobReloader _reloadJob;
  final PositionReader _readPosition;
  final OtpSendMemory _memory;

  /// Photos and signature, uploaded as soon as they're added.
  final PodUploads uploads;

  OrderItemModel _job;

  /// Partial delivery: item row → quantity delivered.
  final Map<String, double> _delivered = {};

  // Form
  String outcome;
  String recipientName = '';
  String recipientPhone = '';
  String notes = '';

  CompletionScreen _screen = CompletionScreen.form;
  CompletionBusy _busy = CompletionBusy.none;
  OtpSendInfo? _send;
  bool _codeUsable = false;
  int? _attemptsLeft;
  int _wrongCodes = 0;
  String? _error;
  CompletionErrorKind? _errorKind;
  String? _dispatcherMessage;
  bool _allowedByDispatcher = false;
  Future<void> Function()? _retry;
  PodResult? _result;
  CompletionExit? _exit;
  String? _exitMessage;
  bool _disposed = false;

  OrderItemModel get job => _job;
  CompletionScreen get screen => _screen;
  CompletionBusy get busy => _busy;
  bool get isBusy => _busy != CompletionBusy.none;
  OtpSendInfo? get send => _send;
  int? get attemptsLeft => _attemptsLeft;

  /// Goes up on every wrong code, so the modal can shake and clear its input.
  int get wrongCodes => _wrongCodes;

  /// Message for the current screen (null when there's nothing to say).
  String? get error => _error;
  CompletionErrorKind? get errorKind => _errorKind;
  String? get dispatcherMessage => _dispatcherMessage;
  bool get allowedByDispatcher => _allowedByDispatcher;
  PodResult? get result => _result;
  CompletionExit? get exit => _exit;
  String? get exitMessage => _exitMessage;

  bool get isPartial => outcome == CompletionRules.partiallyDelivered;

  /// A partial delivery needs item lines to record quantities against.
  bool get hasItems => _job.lines.isNotEmpty;

  bool get formValid =>
      recipientName.trim().isNotEmpty && (!isPartial || (notes.trim().isNotEmpty && itemsProblem == null));

  // --- partial items ---------------------------------------------------------

  double deliveredQty(String row) => _delivered[row] ?? 0;

  /// Sets an item's delivered quantity, kept within 0..qty.
  void setDelivered(String row, double qty) {
    final line = _job.lines.where((l) => l.row == row).firstOrNull;
    if (line == null) return;
    _delivered[row] = qty.clamp(0, line.qty).toDouble();
    _notify();
  }

  /// Why the partial quantities can't be sent yet (null when they can).
  String? get itemsProblem {
    if (!isPartial) return null;
    final lines = _job.lines;
    if (lines.isEmpty) return 'This delivery has no items';
    if (lines.every((l) => deliveredQty(l.row) >= l.qty)) return 'Everything was delivered — choose Delivered';
    if (lines.every((l) => deliveredQty(l.row) <= 0)) return 'Nothing was delivered — fail the delivery instead';
    return null;
  }

  /// What stays with the rider, for the summary.
  List<({String name, String uom, double left})> get itemsLeft => [
        for (final l in _job.lines)
          if (l.qty - deliveredQty(l.row) > 0) (name: l.itemName, uom: l.uom, left: l.qty - deliveredQty(l.row)),
      ];

  /// `items` for a partial delivery: every job item, exactly once.
  List<Map<String, dynamic>> get itemsPayload => [
        for (final l in _job.lines) {'item': l.row, 'delivered_qty': deliveredQty(l.row)},
      ];

  // --- evidence --------------------------------------------------------------

  /// Why the delivery can't be confirmed yet because of photos or signature
  /// (null when it can).
  String? get evidenceProblem {
    final pending = uploads.pending;
    if (pending > 0) return 'Waiting for $pending upload${pending == 1 ? '' : 's'} to finish…';
    if (uploads.failed > 0) return 'Retry or remove the upload that failed';
    if (rules.photoRequired && uploads.photoUrls.isEmpty) return 'Take at least one photo of the delivered goods.';
    if (rules.signatureRequired && uploads.signatureUrl == null) return 'Ask the customer to sign.';
    return null;
  }

  /// Ready to submit (apart from the code, when one is needed).
  bool get canConfirm => formValid && evidenceProblem == null;

  /// A code sent earlier for this job that hasn't expired yet.
  bool get hasLiveCode => _memory.current(_job.id, now()) != null;

  /// Time left on the current code; null when unknown.
  Duration? get expiresIn => _until(_send?.expiresAt);

  bool get codeExpired => expiresIn == Duration.zero;

  /// Time until Resend is allowed (zero when it is).
  Duration get resendIn => _until(_send?.resendAfter) ?? Duration.zero;

  bool get noSendsLeft => _send?.sendsLeft == 0;

  bool get canResend => !isBusy && resendIn == Duration.zero && !noSendsLeft;

  /// A code can be entered and confirmed (a usable, unexpired code exists).
  bool get canSubmitCode => !isBusy && _codeUsable && !codeExpired;

  /// The last request failed for lack of a connection and can be resent.
  bool get canRetry => _retry != null && !isBusy;

  String get doneTitle =>
      _job.status == CompletionRules.partiallyDelivered ? 'Partially delivered ✓' : 'Delivered ✓';

  String? get verificationText {
    switch (_result?.verificationMethod) {
      case 'OTP':
        return 'Confirmed with the customer code';
      case 'Dispatcher override':
        return 'Allowed by dispatcher';
      case 'Not required':
        return 'No code needed';
    }
    return null;
  }

  // --- form ----------------------------------------------------------------

  void updateForm({String? outcome, String? recipientName, String? recipientPhone, String? notes}) {
    if (outcome != null) this.outcome = outcome;
    if (recipientName != null) this.recipientName = recipientName;
    if (recipientPhone != null) this.recipientPhone = recipientPhone;
    if (notes != null) this.notes = notes;
    _notify();
  }

  /// The form's main button: send (or reuse) a code when the job needs one,
  /// otherwise submit straight away.
  Future<void> proceed() async {
    if (isBusy || !formValid) return;
    if (_job.otpRequired) {
      final live = _memory.current(_job.id, now());
      if (live != null) {
        _clearError();
        _send = live;
        _codeUsable = true;
        _screen = CompletionScreen.code;
        _notify();
        return;
      }
      await sendCode();
    } else {
      if (evidenceProblem != null) return;
      await _submit(null);
    }
  }

  // --- code ----------------------------------------------------------------

  /// Sends a new code (first send, Resend, or "Send a new code").
  Future<void> sendCode() async {
    if (isBusy) return;
    await _requestCode(const Uuid().v4());
  }

  Future<void> _requestCode(String clientEventId) async {
    _busy = CompletionBusy.sending;
    _clearError();
    _notify();
    CompletionError? failure;
    try {
      final info = await _requestOtp(_job.id, clientEventId);
      _send = info;
      _memory.remember(_job.id, info);
      _codeUsable = true;
      _attemptsLeft = null;
      _screen = CompletionScreen.code;
    } catch (e) {
      failure = CompletionError.fromError(e);
    }
    _busy = CompletionBusy.none;
    if (failure != null) _fail(failure, retry: () => _requestCode(clientEventId));
    _notify();
  }

  /// Confirms with the code the customer read out. A new tap is a new attempt
  /// with a new client_event_id.
  Future<void> submitCode(String code) async {
    if (!canSubmitCode || code.length != rules.otpLength || evidenceProblem != null) return;
    await _submit(code);
  }

  /// The rider closed the code modal.
  void leaveCode() {
    if (_screen != CompletionScreen.code) return;
    _screen = CompletionScreen.form;
    _clearError();
    _notify();
  }

  // --- dispatcher override ---------------------------------------------------

  /// Reloads the job to see whether a dispatcher allowed it without a code.
  Future<void> checkAgain() async {
    if (isBusy) return;
    _busy = CompletionBusy.checking;
    _clearError();
    _notify();
    try {
      final fresh = await _reloadJob(_job.id);
      if (fresh == null) {
        _exitWith(CompletionExit.gone, JobEventResult.notAssigned);
      } else if (!rules.from.contains(fresh.status)) {
        _exitWith(CompletionExit.conflict, 'This delivery is now ${fresh.status}.', fresh.status);
      } else if (!fresh.otpRequired) {
        _job = _job.copyWithOtpRequired(false);
        _allowedByDispatcher = true;
        _screen = CompletionScreen.form;
      } else {
        _error = notApprovedYet;
      }
    } catch (e) {
      final failure = CompletionError.fromError(e);
      if (failure.kind == CompletionErrorKind.network) {
        _error = failure.message; // "Check again" is itself the retry.
      } else {
        _fail(failure, retry: checkAgain);
      }
    }
    _busy = CompletionBusy.none;
    _notify();
  }

  // --- submit --------------------------------------------------------------

  /// Resends the request that failed for lack of a connection, unchanged.
  Future<void> retry() async {
    final again = _retry;
    if (again == null || isBusy) return;
    _retry = null;
    await again();
  }

  Future<void> _submit(String? otp) async {
    if (isBusy || !formValid) return;
    final tappedAt = now();
    _busy = CompletionBusy.submitting;
    _clearError();
    _notify();
    ({double lat, double lng})? position;
    try {
      position = await _readPosition();
    } catch (_) {
      position = null;
    }
    final submission = PodSubmission.create(
      deliveryJob: _job.id,
      outcome: outcome,
      recipientName: recipientName.trim(),
      recipientPhone: recipientPhone.trim(),
      notes: notes.trim(),
      otp: otp,
      tappedAt: tappedAt,
      lat: position?.lat,
      lng: position?.lng,
      photoUrls: uploads.photoUrls,
      signatureUrl: uploads.signatureUrl,
      items: isPartial ? itemsPayload : null,
    );
    await _sendSubmission(submission);
  }

  Future<void> _sendSubmission(PodSubmission submission) async {
    _busy = CompletionBusy.submitting;
    _clearError();
    _notify();
    CompletionError? failure;
    try {
      final result = await _submitPod(submission);
      _result = result;
      _memory.forget(_job.id);
      _job = _job.copyWithStatus(result.status ?? submission.outcome);
      _screen = CompletionScreen.done;
    } catch (e) {
      failure = CompletionError.fromError(e);
    }
    _busy = CompletionBusy.none;
    if (failure != null) {
      _fail(failure, retry: () => _sendSubmission(submission));
      if (failure.kind == CompletionErrorKind.otpRequired) {
        _notify();
        await sendCode();
        return;
      }
    }
    _notify();
  }

  // --- errors --------------------------------------------------------------

  void _fail(CompletionError e, {required Future<void> Function() retry}) {
    _retry = null;
    _errorKind = e.kind;
    _error = e.message;
    switch (e.kind) {
      case CompletionErrorKind.network:
        _retry = retry;
      case CompletionErrorKind.otpInvalid:
        _attemptsLeft = e.attemptsLeft;
        _wrongCodes++;
      case CompletionErrorKind.otpNeedsNewCode:
        _attemptsLeft = e.attemptsLeft;
        _codeUsable = false;
        _memory.forget(_job.id);
        _screen = CompletionScreen.code;
      case CompletionErrorKind.cooldown:
        if (_send == null) {
          // After a restart: the earlier code is still valid.
          _send = OtpSendInfo(resendAfter: e.resendAfter);
          _codeUsable = true;
          _error = alreadySent;
        } else {
          _send = _send!.withResendAfter(e.resendAfter);
        }
        _screen = CompletionScreen.code;
      case CompletionErrorKind.needsDispatcher:
        _dispatcherMessage = e.message;
        _error = null;
        _allowedByDispatcher = false;
        _screen = CompletionScreen.dispatcher;
      case CompletionErrorKind.otpRequired:
        _job = _job.copyWithOtpRequired(true);
        _allowedByDispatcher = false;
      case CompletionErrorKind.evidence:
      case CompletionErrorKind.items:
      case CompletionErrorKind.fileRejected:
      case CompletionErrorKind.uploadLimit:
        // Checked before the code, so the code is still good: fix and confirm.
        _screen = CompletionScreen.form;
      case CompletionErrorKind.conflict:
        _exitWith(CompletionExit.conflict, e.message, e.jobStatus);
      case CompletionErrorKind.forbidden:
      case CompletionErrorKind.notFound:
        _exitWith(CompletionExit.gone, e.message);
      case CompletionErrorKind.sessionExpired:
        _exitWith(CompletionExit.sessionExpired, e.message);
      case CompletionErrorKind.invalid:
        break;
    }
  }

  void _exitWith(CompletionExit exit, String message, [String? status]) {
    _exit = exit;
    _exitMessage = message;
    if (status != null && status.isNotEmpty) _job = _job.copyWithStatus(status);
    _screen = CompletionScreen.exited;
  }

  void _clearError() {
    _error = null;
    _errorKind = null;
    _retry = null;
  }

  Duration? _until(DateTime? t) {
    if (t == null) return null;
    final d = t.difference(now());
    return d.isNegative ? Duration.zero : d;
  }

  static Future<({double lat, double lng})?> _quickPosition() async {
    final p = await LocationService.quickFix();
    return p == null ? null : (lat: p.latitude, lng: p.longitude);
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _retry = null;
    uploads
      ..removeListener(_notify)
      ..dispose();
    super.dispose();
  }
}
