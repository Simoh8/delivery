import 'dart:math' as math;

/// One position fix from the phone.
class LocationFix {
  final double lat;
  final double lng;

  /// Metres (radius of 68% confidence).
  final double accuracy;

  /// Metres per second; negative or zero when unknown.
  final double speedMps;
  final DateTime time;

  const LocationFix({
    required this.lat,
    required this.lng,
    required this.accuracy,
    this.speedMps = -1,
    required this.time,
  });

  /// km/h as update_location expects, or null when the phone didn't know.
  double? get speedKmh => speedMps > 0 ? speedMps * 3.6 : null;
}

/// Decides which fixes are worth sending: every ~30 s or ~50 m, whichever
/// comes first; never fixes worse than 100 m; every 2 minutes while the rider
/// is standing still.
class PointThrottle {
  static const interval = Duration(seconds: 30);
  static const stationaryInterval = Duration(minutes: 2);

  /// Moving this far triggers a point before [interval] is up...
  static const moveMetres = 50.0;

  /// ...but never more often than this.
  static const minGap = Duration(seconds: 10);
  static const maxAccuracyMetres = 100.0;

  /// The last few fixes all within this of the last point means standing still.
  static const stillMetres = 20.0;
  static const stillFixes = 3;

  LocationFix? _last;
  int _stillCount = 0;

  bool get stationary => _stillCount >= stillFixes;

  /// True if [fix] should be sent (and is then remembered as the last point).
  bool accept(LocationFix fix) {
    if (fix.accuracy > maxAccuracyMetres) return false;
    final last = _last;
    if (last == null) return _take(fix);

    final moved = distanceMetres(last.lat, last.lng, fix.lat, fix.lng);
    final elapsed = fix.time.difference(last.time);
    _stillCount = moved < stillMetres ? _stillCount + 1 : 0;

    if (moved >= moveMetres && elapsed >= minGap) return _take(fix);
    if (elapsed >= (stationary ? stationaryInterval : interval)) return _take(fix);
    return false;
  }

  void reset() {
    _last = null;
    _stillCount = 0;
  }

  bool _take(LocationFix fix) {
    _last = fix;
    return true;
  }

  /// Great-circle distance in metres.
  static double distanceMetres(double lat1, double lng1, double lat2, double lng2) {
    const r = 6371000.0;
    double rad(double d) => d * math.pi / 180;
    final dLat = rad(lat2 - lat1), dLng = rad(lng2 - lng1);
    final a = math.pow(math.sin(dLat / 2), 2) +
        math.cos(rad(lat1)) * math.cos(rad(lat2)) * math.pow(math.sin(dLng / 2), 2);
    return 2 * r * math.asin(math.sqrt(a));
  }
}
