import 'package:uuid/uuid.dart';

/// One rider tap on a lifecycle action (rider_api.submit_job_event).
///
/// Built once per tap. A retry resends the same instance, so the backend
/// sees the same client_event_id (and device time and location) and applies
/// the action only once.
class JobEvent {
  final String deliveryJob;
  final String action;
  final String clientEventId;

  /// When the rider tapped, ISO-8601 with a UTC offset.
  final String deviceTime;
  final double? lat;
  final double? lng;
  final String? reason;
  final String? notes;

  const JobEvent._({
    required this.deliveryJob,
    required this.action,
    required this.clientEventId,
    required this.deviceTime,
    this.lat,
    this.lng,
    this.reason,
    this.notes,
  });

  /// A new event with a fresh UUID v4. [tappedAt] defaults to now.
  factory JobEvent.create({
    required String deliveryJob,
    required String action,
    DateTime? tappedAt,
    double? lat,
    double? lng,
    String? reason,
    String? notes,
  }) =>
      JobEvent._(
        deliveryJob: deliveryJob,
        action: action,
        clientEventId: const Uuid().v4(),
        deviceTime: formatDeviceTime(tappedAt ?? DateTime.now()),
        lat: lat,
        lng: lng,
        reason: reason,
        notes: notes,
      );

  /// Request body; optional fields are left out when empty.
  Map<String, dynamic> toJson() => {
        'delivery_job': deliveryJob,
        'action': action,
        'client_event_id': clientEventId,
        'device_time': deviceTime,
        if (lat != null) 'lat': lat,
        if (lng != null) 'lng': lng,
        if (reason != null && reason!.isNotEmpty) 'reason': reason,
        if (notes != null && notes!.isNotEmpty) 'notes': notes,
      };
}

/// ISO-8601 with the UTC offset, e.g. `2026-12-04T10:00:00+03:00`
/// (`Z` for UTC). Dart's toIso8601String() omits the offset for local times.
String formatDeviceTime(DateTime t) {
  String two(int n) => n.toString().padLeft(2, '0');
  final base = '${t.year.toString().padLeft(4, '0')}-${two(t.month)}-${two(t.day)}'
      'T${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
  if (t.isUtc) return '${base}Z';
  final offset = t.timeZoneOffset;
  final sign = offset.isNegative ? '-' : '+';
  final abs = offset.abs();
  return '$base$sign${two(abs.inHours)}:${two(abs.inMinutes % 60)}';
}
