import 'package:flutter/material.dart';

import 'package:delivery/models/lifecycle_meta.dart';
import 'package:delivery/models/order.dart';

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

  /// After a partial delivery: the undelivered items are back at the store.
  static const returnItems = 'return_items';

  static const Map<String, JobActionStyle> styles = {
    accept: JobActionStyle('Accept', Icons.check_circle, 'Delivery accepted'),
    reject: JobActionStyle('Reject', Icons.cancel, 'Delivery rejected', destructive: true),
    start: JobActionStyle('Start delivery', Icons.local_shipping, 'Delivery started'),
    arrive: JobActionStyle('Arrived', Icons.place, 'Marked as arrived'),
    fail: JobActionStyle('Failed', Icons.report, 'Marked as failed', destructive: true),
    returnToStore: JobActionStyle('Returned to store', Icons.keyboard_return, 'Marked as returned to store'),
    complete: JobActionStyle('Complete delivery', Icons.task_alt, 'Delivered'),
    returnItems: JobActionStyle('Return items to store', Icons.assignment_return, 'Items returned to the store'),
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
  ///
  /// Conditional actions (`meta.conditionalActions`, e.g. return_items on a
  /// Partially Delivered job) are shown when the job's own allowed_actions
  /// list them, even on a terminal status.
  static List<JobActionButton> forStatus(
    String status, {
    LifecycleMeta? meta,
    List<String> fallback = const [],
  }) {
    final conditional = meta == null ? const <String>[] : fallback.where(meta.conditionalActions.contains);
    final terminal = meta != null && meta.terminalStatuses.contains(status);
    final allowed = terminal ? const <String>[] : (meta?.allowedActions[status] ?? fallback);
    // Without meta, Arrived is the status the contract lists in completion.from.
    final canComplete = !terminal && (meta != null ? meta.completion.from.contains(status) : status == 'Arrived');

    return [
      if (canComplete) _button(complete),
      for (final action in {...allowed, ...conditional})
        if (styles.containsKey(action) && action != complete) _button(action),
    ];
  }

  /// Confirmation for return_items, listing what's still with the rider.
  static String returnItemsQuestion(List<NoteItem> lines) {
    final left = [
      for (final l in lines)
        if (l.undeliveredQty > 0) '• ${formatQty(l.undeliveredQty)} ${l.uom} ${l.itemName}'.replaceAll('  ', ' '),
    ];
    return left.isEmpty
        ? 'Confirm the undelivered items are back at the store?'
        : 'Return these items to the store?\n\n${left.join('\n')}';
  }

  static JobActionButton _button(String action) {
    final style = styles[action]!;
    return JobActionButton(action: action, label: style.label, icon: style.icon, destructive: style.destructive);
  }
}
