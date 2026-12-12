import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import 'package:delivery/services/routing_service.dart';

void main() {
  test('without GOOGLE_MAPS_KEY there is no route line and no request', () async {
    expect(RouteService.isConfigured, isFalse, reason: 'tests run without --dart-define');
    final points = await RouteService.getDetailedRoutePolyline(
      origin: const LatLng(-1.28, 36.81),
      destination: const LatLng(-1.30, 36.82),
    );
    expect(points, isEmpty);
  });
}
