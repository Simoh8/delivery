import 'package:delivery/constants/app_constants.dart';
import 'package:delivery/models/rider_profile.dart';
import 'package:delivery/services/api_client.dart';

class RiderService {
  RiderService._();

  /// rider_api.get_my_profile.
  static Future<RiderProfile> getProfile() async {
    final body = await ApiClient.rider(() => ApiClient.get(AppConstants.myProfileEndpoint));
    final msg = body['message'];
    if (msg is! Map || msg['data'] is! Map) throw ApiException('Unexpected response — try again');
    return RiderProfile.fromJson(Map<String, dynamic>.from(msg['data'] as Map));
  }

  /// rider_api.get_my_equipment.
  static Future<List<EquipmentItem>> getEquipment() async {
    final body = await ApiClient.rider(() => ApiClient.get(AppConstants.myEquipmentEndpoint));
    final msg = body['message'];
    if (msg is! Map || msg['ok'] != true || msg['data'] is! List) {
      throw ApiException('Unexpected response — try again');
    }
    return EquipmentItem.listFrom(msg['data']);
  }

  /// The equipment list, falling back to the profile's assigned_equipment
  /// when get_my_equipment fails.
  static Future<List<EquipmentItem>> equipmentOr(RiderProfile? profile, {Future<List<EquipmentItem>> Function()? fetch}) async {
    try {
      return await (fetch ?? getEquipment)();
    } catch (_) {
      if (profile == null) rethrow;
      return profile.assignedEquipment;
    }
  }
}
