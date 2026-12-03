import 'package:flutter/material.dart';
import 'package:delivery/constants/app_constants.dart';
import 'package:delivery/services/api_client.dart';

/// Delivery Note OTP close.
///
/// NOT CALLED at the moment: the OTP button is disabled until Feature D,
/// because the endpoint closes the Delivery Note (against SCOPE.md) and
/// doesn't check job ownership.
class DeliveryService {
  static Future<void> submitOtp({
    required BuildContext context,
    required String deliveryNoteName,
    required String otp,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final result = await ApiClient.post(AppConstants.closeDeliveryNote, {
        'delivery_note_name': deliveryNoteName,
        'otp_input': otp,
      });
      final msg = result['message'];
      messenger.showSnackBar(SnackBar(content: Text(msg is Map ? '${msg['message']}' : '$msg')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Error: $e')));
    }
  }
}
