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

  /// Rules for completing a delivery (proof of delivery).
  final CompletionRules completion;

  const LifecycleMeta({
    required this.allowedActions,
    required this.terminalStatuses,
    required this.podOutcomes,
    required this.failureReasons,
    this.completion = const CompletionRules(),
  });

  /// Parses the `data` object of the response.
  factory LifecycleMeta.fromJson(Map<String, dynamic> data) {
    final podOutcomes = _listMap(data['pod_outcomes']);
    return LifecycleMeta(
      allowedActions: _listMap(data['allowed_actions']),
      terminalStatuses: _list(data['terminal_statuses']).toSet(),
      podOutcomes: podOutcomes,
      failureReasons: _list(data['failure_reasons']),
      completion: CompletionRules.fromJson(data['completion'], podOutcomes),
    );
  }

  static List<String> _list(dynamic v) => v is List ? v.map((e) => e.toString()).toList() : const [];

  static Map<String, List<String>> _listMap(dynamic v) =>
      v is Map ? {for (final e in v.entries) e.key.toString(): _list(e.value)} : const {};
}

/// `completion` from get_lifecycle_meta. Whether a job needs a code comes
/// from the job's own `otp_required`, not from here.
class CompletionRules {
  static const delivered = 'Delivered';
  static const partiallyDelivered = 'Partially Delivered';

  /// Statuses a delivery can be completed from (Arrived).
  final List<String> from;

  /// Outcomes the rider can choose.
  final List<String> outcomes;
  final int otpLength;

  const CompletionRules({
    this.from = const ['Arrived'],
    this.outcomes = const [delivered, partiallyDelivered],
    this.otpLength = 6,
  });

  /// Falls back to `pod_outcomes` for caches written before `completion`
  /// existed.
  factory CompletionRules.fromJson(dynamic v, Map<String, List<String>> podOutcomes) {
    final c = v is Map ? v : const {};
    // The backend's value wins, even when empty; fall back only if missing.
    final fallbackFrom = podOutcomes.isNotEmpty ? podOutcomes.keys.toList() : const ['Arrived'];
    final fallbackOutcomes = podOutcomes.values.expand((o) => o).toSet().toList();
    return CompletionRules(
      from: c.containsKey('from') ? LifecycleMeta._list(c['from']) : fallbackFrom,
      outcomes: c.containsKey('outcomes')
          ? LifecycleMeta._list(c['outcomes'])
          : (fallbackOutcomes.isNotEmpty ? fallbackOutcomes : const [delivered, partiallyDelivered]),
      otpLength: (c['otp_length'] as num?)?.toInt() ?? 6,
    );
  }
}
