import 'package:delivery/constants/app_constants.dart';
import 'package:delivery/models/order.dart';
import 'package:delivery/models/proof_of_delivery.dart';
import 'package:delivery/services/api_client.dart';
import 'package:delivery/services/order_service.dart';

/// Calls for completing a delivery. They throw on failure; the
/// [CompletionError] mapping decides what the rider sees.
class CompletionService {
  CompletionService._();

  /// Texts the customer a new code (rider_api.request_delivery_otp). Reuse
  /// [clientEventId] on a retry so no second SMS is sent.
  static Future<OtpSendInfo> requestOtp(String deliveryJob, String clientEventId) async {
    final body = await ApiClient.rider(() => ApiClient.post(AppConstants.requestDeliveryOtpEndpoint, {
          'delivery_job': deliveryJob,
          'client_event_id': clientEventId,
        }));
    final msg = body['message'];
    if (msg is! Map || msg['ok'] != true) throw ApiException('Unexpected response — try again');
    return OtpSendInfo.fromJson(Map<String, dynamic>.from(msg));
  }

  /// Records the proof of delivery (delivery_ops_api.submit_proof_of_delivery).
  static Future<PodResult> submit(PodSubmission submission) async {
    final body = await ApiClient.rider(
      () => ApiClient.post(AppConstants.submitProofOfDeliveryEndpoint, submission.toJson()),
    );
    return PodResult.fromResponse(body);
  }

  /// Uploads one photo or signature (rider_api.upload_pod_file) and returns
  /// its `file_url`. [kind] is `photo` or `signature`.
  static Future<String> uploadPodFile(
    String deliveryJob,
    String kind,
    List<int> bytes,
    String filename,
    void Function(double progress) onProgress,
  ) async {
    final body = await ApiClient.rider(() => ApiClient.postMultipart(
          AppConstants.uploadPodFileEndpoint,
          fields: {'delivery_job': deliveryJob, 'kind': kind},
          fileField: 'file',
          bytes: bytes,
          filename: filename,
          onProgress: onProgress,
        ));
    final msg = body['message'];
    final url = msg is Map ? msg['file_url'] : null;
    if (msg is! Map || msg['ok'] != true || url is! String || url.isEmpty) {
      throw ApiException('Unexpected response — try again');
    }
    return url;
  }

  /// The job fresh from the server, to pick up a dispatcher's override.
  static Future<OrderItemModel?> reloadJob(String deliveryJob) => OrderService.fetchJob(deliveryJob);
}

/// The last code send per job, kept in memory only so reopening the flow
/// doesn't text the customer again. Never holds the code itself. Cleared
/// on logout.
class OtpSendMemory {
  static final shared = OtpSendMemory();

  final _sends = <String, OtpSendInfo>{};

  /// The send for [deliveryJob] if its code hasn't expired at [now].
  OtpSendInfo? current(String deliveryJob, DateTime now) {
    final send = _sends[deliveryJob];
    final expiresAt = send?.expiresAt;
    if (send == null || expiresAt == null || !now.isBefore(expiresAt)) return null;
    return send;
  }

  void remember(String deliveryJob, OtpSendInfo send) => _sends[deliveryJob] = send;

  void forget(String deliveryJob) => _sends.remove(deliveryJob);

  void clear() => _sends.clear();
}
