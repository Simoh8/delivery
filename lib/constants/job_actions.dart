import 'package:flutter/material.dart';

import 'package:delivery/models/lifecycle_meta.dart';

/// Wording and icon for one rider action.
class JobActionStyle {
  final String label;
  final IconData icon;

  /// Shown after the backend accepts the action.
  final String done;

  /// Reject and fail are shown as secondary (outlined, red) buttons.
  final bool destructive;

  const JobActionStyle(this.label, this.icon, this.done, {this.destructive = false});
}

/// One button on the job details screen.
class JobActionButton {
  /// Backend action name; null for the disabled Deliver placeholder.
  final String? action;
  final String label;
  final IconData icon;
  final bool destructive;

  /// Small text under the button.
  final String? note;

  const JobActionButton({
    required this.action,
    required this.label,
    required this.icon,
    this.destructive = false,
    this.note,
  });

  bool get enabled => action != null;
}

/// The single place for rider action labels, icons and prompts. Which
/// actions apply in which status comes from the backend (get_lifecycle_meta);
/// see job_status.dart for the statuses themselves.
class JobActions {
  JobActions._();

  static const accept = 'accept';
  static const reject = 'reject';
  static const start = 'start';
  static const arrive = 'arrive';
  static const fail = 'fail';
  static const returnToStore = 'return';

  /// Local action: opens the completion flow (proof of delivery). Never sent
  /// to submit_job_event.
  static const complete = 'complete';

  static const Map<String, JobActionStyle> styles = {
    accept: JobActionStyle('Accept', Icons.check_circle, 'Delivery accepted'),
    reject: JobActionStyle('Reject', Icons.cancel, 'Delivery rejected', destructive: true),
    start: JobActionStyle('Start delivery', Icons.local_shipping, 'Delivery started'),
    arrive: JobActionStyle('Arrived', Icons.place, 'Marked as arrived'),
    fail: JobActionStyle('Failed', Icons.report, 'Marked as failed', destructive: true),
    returnToStore: JobActionStyle('Returned to store', Icons.keyboard_return, 'Marked as returned to store'),
    complete: JobActionStyle('Complete delivery', Icons.task_alt, 'Delivered'),
  };

  /// Actions that ask "are you sure?" first.
  static const Map<String, String> confirmations = {
    start: 'Goods loaded, leaving the store?',
    returnToStore: "Goods back at the store? This can't be undone.",
  };

  /// Buttons for a job in [status].
  ///
  /// Uses [meta] when available; otherwise [fallback], the job's own
  /// `allowed_actions` from get_my_deliveries (the same rules). Actions the
  /// app doesn't know are hidden. Statuses a delivery can be completed from
  /// (`completion.from`, i.e. Arrived) get "Complete delivery" first.
  static List<JobActionButton> forStatus(
    String status, {
    LifecycleMeta? meta,
    List<String> fallback = const [],
  }) {
    if (meta != null && meta.terminalStatuses.contains(status)) return const [];
    final allowed = meta?.allowedActions[status] ?? fallback;
    // Without meta, Arrived is the status the contract lists in completion.from.
    final canComplete = meta != null ? meta.completion.from.contains(status) : status == 'Arrived';

    return [
      if (canComplete) _button(complete),
      for (final action in allowed)
        if (styles.containsKey(action) && action != complete) _button(action),
    ];
  }

  static JobActionButton _button(String action) {
    final style = styles[action]!;
    return JobActionButton(action: action, label: style.label, icon: style.icon, destructive: style.destructive);
  }
}
