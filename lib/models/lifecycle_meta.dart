/// The backend's lifecycle rules (rider_api.get_lifecycle_meta). The app
/// drives its action buttons from these instead of hard-coding them.
class LifecycleMeta {
  /// The failure reason that needs notes.
  static const otherReason = 'Other';

  /// Status → rider actions allowed in that status.
  final Map<String, List<String>> allowedActions;
  final Set<String> terminalStatuses;

  /// Status → outcomes reached only through proof of delivery.
  final Map<String, List<String>> podOutcomes;
  final List<String> failureReasons;

  const LifecycleMeta({
    required this.allowedActions,
    required this.terminalStatuses,
    required this.podOutcomes,
    required this.failureReasons,
  });

  /// Parses the `data` object of the response.
  factory LifecycleMeta.fromJson(Map<String, dynamic> data) => LifecycleMeta(
        allowedActions: _listMap(data['allowed_actions']),
        terminalStatuses: _list(data['terminal_statuses']).toSet(),
        podOutcomes: _listMap(data['pod_outcomes']),
        failureReasons: _list(data['failure_reasons']),
      );

  static List<String> _list(dynamic v) => v is List ? v.map((e) => e.toString()).toList() : const [];

  static Map<String, List<String>> _listMap(dynamic v) =>
      v is Map ? {for (final e in v.entries) e.key.toString(): _list(e.value)} : const {};
}
