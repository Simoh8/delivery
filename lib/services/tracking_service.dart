import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';

import 'package:delivery/constants/app_constants.dart';
import 'package:delivery/models/order.dart';
import 'package:delivery/services/api_client.dart';
import 'package:delivery/state/point_throttle.dart';
import 'package:delivery/state/tracking_rules.dart';

/// Why location can't be shared even though goods are held.
enum TrackingBlock { permission, permissionForever, servicesOff }

/// What the permission flow ended with.
enum TrackingPermission { granted, refused, refusedForever, servicesOff }

typedef FixStream = Stream<LocationFix> Function(String notificationText);
typedef PointSender = Future<void> Function(Map<String, dynamic> body);

/// Platform calls for the permission flow, replaceable in tests.
class LocationPermissions {
  const LocationPermissions();

  Future<bool> servicesEnabled() => Geolocator.isLocationServiceEnabled();
  Future<LocationPermission> check() => Geolocator.checkPermission();
  Future<LocationPermission> request() => Geolocator.requestPermission();

  /// Android 13+: lets the foreground-service notification show. Tracking
  /// works without it.
  Future<void> requestNotifications() async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await Permission.notification.request();
    } catch (_) {}
  }

  Future<void> openSettings() async {
    await Geolocator.openAppSettings();
  }
}

/// Shares the rider's location while they hold goods, and only then.
///
/// Fed with the rider's jobs (from the server) and with job changes after
/// actions; [TrackingRules] decide whether to track and which job the points
/// belong to. Points that can't be sent are dropped, never stored.
class TrackingService extends ChangeNotifier {
  TrackingService({
    LocationPermissions permissions = const LocationPermissions(),
    FixStream? fixes,
    PointSender? send,
  })  : _permissions = permissions,
        _fixes = fixes ?? _platformFixes,
        _send = send ?? _postPoint;

  static final instance = TrackingService();

  final LocationPermissions _permissions;
  final FixStream _fixes;
  final PointSender _send;

  /// Called when the server says a job changed (409/404), to refresh jobs.
  VoidCallback? onJobsChanged;

  final Map<String, OrderItemModel> _jobs = {};
  final _throttle = PointThrottle();
  StreamSubscription<LocationFix>? _sub;
  String? _streamText;
  TrackingBlock? _block;
  bool _sending = false;

  /// Jobs the server refused GPS logs for (403); points for them go without
  /// delivery_job.
  final Set<String> _noGpsLog = {};

  bool get shouldTrack => TrackingRules.shouldTrack(_jobs.values);
  bool get sharing => _sub != null;
  TrackingBlock? get block => shouldTrack ? _block : null;

  /// The job points are attached to (null: last location only).
  String? get gpsJobId {
    final job = TrackingRules.gpsJob(_jobs.values);
    return job == null || _noGpsLog.contains(job.id) ? null : job.id;
  }

  /// Replaces the known jobs with the server's list.
  Future<void> updateJobs(Iterable<OrderItemModel> jobs) async {
    _jobs
      ..clear()
      ..addEntries(jobs.map((j) => MapEntry(j.id, j)));
    await _apply();
  }

  /// One job changed (after an action, or a fresh reload).
  Future<void> updateJob(OrderItemModel job) async {
    _jobs[job.id] = job;
    await _apply();
  }

  /// The job left the rider's list (rejected, reassigned).
  Future<void> removeJob(String id) async {
    _jobs.remove(id);
    await _apply();
  }

  /// The permission flow, run at the first Start delivery (or from the
  /// Location-off banner). [explain] shows why location is needed and returns
  /// false if the rider backs out. Never blocks the delivery itself.
  Future<TrackingPermission> ensurePermission({required Future<bool> Function() explain}) async {
    if (!await _permissions.servicesEnabled()) return _blocked(TrackingBlock.servicesOff, TrackingPermission.servicesOff);
    var p = await _permissions.check();
    if (p == LocationPermission.deniedForever) {
      return _blocked(TrackingBlock.permissionForever, TrackingPermission.refusedForever);
    }
    if (p == LocationPermission.denied || p == LocationPermission.unableToDetermine) {
      if (!await explain()) return _blocked(TrackingBlock.permission, TrackingPermission.refused);
      p = await _permissions.request();
    }
    if (p == LocationPermission.deniedForever) {
      return _blocked(TrackingBlock.permissionForever, TrackingPermission.refusedForever);
    }
    if (p != LocationPermission.whileInUse && p != LocationPermission.always) {
      return _blocked(TrackingBlock.permission, TrackingPermission.refused);
    }
    await _permissions.requestNotifications();
    _block = null;
    await _apply();
    return TrackingPermission.granted;
  }

  Future<void> openSettings() => _permissions.openSettings();

  Future<void> openLocationSettings() async {
    await Geolocator.openLocationSettings();
  }

  /// Re-checks permission and location services (e.g. back from Settings).
  Future<void> recheck() => _apply();

  /// Stops tracking and forgets everything (logout, session expiry).
  Future<void> reset() async {
    _jobs.clear();
    _noGpsLog.clear();
    _block = null;
    await _stop();
    notifyListeners();
  }

  TrackingPermission _blocked(TrackingBlock b, TrackingPermission result) {
    _block = b;
    notifyListeners();
    return result;
  }

  /// Starts, restarts (the job in the notification changed) or stops.
  Future<void> _apply() async {
    if (!shouldTrack) {
      await _stop();
      notifyListeners();
      return;
    }
    // Never prompts here: only an already-granted permission starts tracking.
    try {
      if (!await _permissions.servicesEnabled()) {
        _block = TrackingBlock.servicesOff;
      } else {
        final p = await _permissions.check();
        if (p == LocationPermission.whileInUse || p == LocationPermission.always) {
          _block = null;
        } else {
          _block = p == LocationPermission.deniedForever ? TrackingBlock.permissionForever : TrackingBlock.permission;
        }
      }
    } catch (_) {
      _block = TrackingBlock.permission; // the platform couldn't tell: treat as not allowed
    }
    if (_block != null) {
      await _stop();
      notifyListeners();
      return;
    }
    final text = _notificationText();
    if (_sub == null || text != _streamText) {
      await _stop();
      _streamText = text;
      _sub = _fixes(text).listen(_onFix, onError: (_) {});
    }
    notifyListeners();
  }

  String _notificationText() {
    final job = gpsJobId;
    return job == null ? 'Sharing your location while you have goods' : 'Sharing your location while delivering $job';
  }

  Future<void> _stop() async {
    await _sub?.cancel();
    _sub = null;
    _streamText = null;
    _throttle.reset();
  }

  Future<void> _onFix(LocationFix fix) async {
    if (!shouldTrack || _sending || !_throttle.accept(fix)) return;
    final job = gpsJobId;
    final body = <String, dynamic>{
      'lat': fix.lat,
      'lng': fix.lng,
      'accuracy': fix.accuracy,
      if (fix.speedKmh != null) 'speed': fix.speedKmh,
      if (job != null) 'delivery_job': job,
    };
    _sending = true;
    try {
      await _send(body);
    } on ApiException catch (e) {
      if (e.statusCode == 403 && job != null) {
        _noGpsLog.add(job); // not this rider's job any more: keep sharing without it
        onJobsChanged?.call();
      } else if ((e.statusCode == 409 || e.statusCode == 404) && job != null) {
        onJobsChanged?.call(); // the job moved on; the refreshed list decides
      }
    } catch (_) {
      // Offline or timeout: the point is dropped, never stored.
    } finally {
      _sending = false;
    }
  }

  static Future<void> _postPoint(Map<String, dynamic> body) async {
    await ApiClient.rider(() => ApiClient.post(AppConstants.updateLocationEndpoint, body));
  }

  /// Fixes every ~10 s at balanced accuracy. On Android this runs in
  /// geolocator's foreground service with a persistent notification, so it
  /// carries on with the screen off.
  static Stream<LocationFix> _platformFixes(String notificationText) {
    final LocationSettings settings = defaultTargetPlatform == TargetPlatform.android
        ? AndroidSettings(
            accuracy: LocationAccuracy.medium,
            distanceFilter: 0,
            intervalDuration: const Duration(seconds: 10),
            foregroundNotificationConfig: ForegroundNotificationConfig(
              notificationTitle: 'Delivering',
              notificationText: notificationText,
              notificationChannelName: 'Location while delivering',
              enableWakeLock: true,
              setOngoing: true,
            ),
          )
        : const LocationSettings(accuracy: LocationAccuracy.medium, distanceFilter: 0);
    return Geolocator.getPositionStream(locationSettings: settings).map((p) => LocationFix(
          lat: p.latitude,
          lng: p.longitude,
          accuracy: p.accuracy,
          speedMps: p.speed,
          time: p.timestamp,
        ));
  }
}
