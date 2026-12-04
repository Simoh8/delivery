import 'package:flutter/foundation.dart';

import 'package:delivery/models/availability.dart';
import 'package:delivery/services/api_client.dart';
import 'package:delivery/services/availability_service.dart';

typedef AvailabilityFetcher = Future<RiderAvailability> Function();
typedef AvailabilitySetter = Future<RiderAvailability> Function(AvailabilityStatus status);

/// State behind the home screen's availability selector.
///
/// A change shows straight away while it saves; the server's answer then
/// wins. If the backend refuses (e.g. off duty mid-delivery) or the request
/// fails, the selector reverts and [takeMessage] returns what to show.
class AvailabilityController extends ChangeNotifier {
  AvailabilityController({AvailabilityFetcher? fetch, AvailabilitySetter? set})
      : _fetch = fetch ?? AvailabilityService.fetch,
        _set = set ?? AvailabilityService.set;

  static const noConnection = 'No connection — try again';

  final AvailabilityFetcher _fetch;
  final AvailabilitySetter _set;

  RiderAvailability? _current;
  AvailabilityStatus? _pending;
  bool _loading = false;
  String? _loadError;
  String? _message;
  bool _disposed = false;

  /// Last availability confirmed by the server (null until loaded).
  RiderAvailability? get current => _current;

  /// What the selector shows: the status being saved, else the server's.
  AvailabilityStatus? get shown => _pending ?? _current?.status;

  bool get loading => _loading;
  bool get saving => _pending != null;
  bool get isBusy => _current?.status == AvailabilityStatus.busy;
  String? get loadError => _loadError;

  /// Busy is read-only, and only one change is saved at a time.
  bool get canChange => _current != null && !isBusy && !saving && !_loading;

  /// A one-off message for a SnackBar; cleared once read.
  String? takeMessage() {
    final m = _message;
    _message = null;
    return m;
  }

  Future<void> load() async {
    if (_loading || saving) return;
    _loading = true;
    _loadError = null;
    _notify();
    try {
      _current = await _fetch();
    } catch (e) {
      _loadError = _errorText(e);
    } finally {
      _loading = false;
      _notify();
    }
  }

  Future<void> select(AvailabilityStatus status) async {
    if (!canChange || status == AvailabilityStatus.busy || status == _current!.status) return;
    _pending = status;
    _notify();
    try {
      _current = await _set(status);
    } catch (e) {
      _message = _errorText(e);
    } finally {
      _pending = null;
      _notify();
    }
  }

  /// Backend refusals carry a message safe to show; anything else is a
  /// network failure.
  static String _errorText(Object e) => e is ApiException ? e.message : noConnection;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
