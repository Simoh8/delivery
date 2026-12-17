class AppConstants {
  /// Backend origin. Override at build/run time with
  ///   `flutter run --dart-define=API_BASE_URL=http://<host>:<port>`
  static const String baseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://192.168.100.30:8010',
  );

  /// Builds a URI for [path] on the backend, whether or not either side
  /// has a slash.
  static Uri uri(String path, [Map<String, String>? query]) {
    final base = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;
    final p = path.startsWith('/') ? path : '/$path';
    final u = Uri.parse('$base$p');
    return (query == null || query.isEmpty) ? u : u.replace(queryParameters: query);
  }

  /// Absolute URL for a server-relative file path such as /files/x.png.
  static String fileUrl(String path) => uri(path).toString();

  // Auth (JWT)
  static const String loginEndpoint = '/api/method/ledgerctrl.ledgerctrl.api.login_api.user_logn';
  static const String refreshEndpoint = '/api/method/ledgerctrl.ledgerctrl.api.login_api.refresh_token';
  static const String logoutEndpoint = '/api/method/ledgerctrl.ledgerctrl.api.login_api.logout';

  // Rider
  static const String myProfileEndpoint = '/api/method/ledgerctrl.ledgerctrl.api.rider_api.get_my_profile';
  static const String myDeliveriesEndpoint = '/api/method/ledgerctrl.ledgerctrl.api.rider_api.get_my_deliveries';
  static const String myRunsEndpoint = '/api/method/ledgerctrl.ledgerctrl.api.rider_api.get_my_runs';
  static const String updateLocationEndpoint = '/api/method/ledgerctrl.ledgerctrl.api.rider_api.update_location';
  static const String myEquipmentEndpoint = '/api/method/ledgerctrl.ledgerctrl.api.rider_api.get_my_equipment';
  static const String availabilityEndpoint = '/api/method/ledgerctrl.ledgerctrl.api.rider_api.get_availability';
  static const String setAvailabilityEndpoint = '/api/method/ledgerctrl.ledgerctrl.api.rider_api.set_availability';
  static const String lifecycleMetaEndpoint = '/api/method/ledgerctrl.ledgerctrl.api.rider_api.get_lifecycle_meta';
  static const String submitJobEventEndpoint = '/api/method/ledgerctrl.ledgerctrl.api.rider_api.submit_job_event';
  static const String requestDeliveryOtpEndpoint =
      '/api/method/ledgerctrl.ledgerctrl.api.rider_api.request_delivery_otp';
  static const String uploadPodFileEndpoint = '/api/method/ledgerctrl.ledgerctrl.api.rider_api.upload_pod_file';
  static const String submitProofOfDeliveryEndpoint =
      '/api/method/ledgerctrl.ledgerctrl.api.delivery_ops_api.submit_proof_of_delivery';

  // User info
  static const String updateUserInfoEndpoint = '/api/method/ledgerctrl.ledgerctrl.api.login_api.update_user_info';
  static const String fecthUserInfoEndpoint = '/api/method/ledgerctrl.ledgerctrl.api.login_api.get_user_info';
}
