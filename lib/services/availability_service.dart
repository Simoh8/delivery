import 'package:delivery/constants/app_constants.dart';
import 'package:delivery/models/availability.dart';
import 'package:delivery/services/api_client.dart';

class AvailabilityService {
  AvailabilityService._();

  /// The rider's current availability (rider_api.get_availability).
  static Future<RiderAvailability> fetch() async {
    final body = await ApiClient.rider(() => ApiClient.get(AppConstants.availabilityEndpoint));
    return _parse(body);
  }

  /// Sets the rider's availability (rider_api.set_availability). Throws
  /// [ApiException] when the backend refuses, e.g. 409 `on_delivery`.
  static Future<RiderAvailability> set(AvailabilityStatus status) async {
    final body = await ApiClient.rider(
      () => ApiClient.post(AppConstants.setAvailabilityEndpoint, {'status': status.apiValue}),
    );
    return _parse(body);
  }

  static RiderAvailability _parse(Map<String, dynamic> body) {
    final msg = body['message'];
    if (msg is! Map || msg['ok'] != true || msg['data'] is! Map) {
      throw ApiException('Unexpected response from the server.');
    }
    return RiderAvailability.fromJson(Map<String, dynamic>.from(msg['data'] as Map));
  }
}
