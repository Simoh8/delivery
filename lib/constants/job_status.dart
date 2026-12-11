import 'package:flutter/material.dart';

/// The single place that maps Delivery Job statuses (as the backend sends
/// them) to labels, colours and icons. Status names change in Feature D;
/// update this file only.
class JobStatusStyle {
  final String label;
  final Color color;
  final IconData icon;

  const JobStatusStyle(this.label, this.color, this.icon);
}

class JobStatus {
  JobStatus._();

  /// Known statuses, in lifecycle order (used for filter chips).
  static const Map<String, JobStatusStyle> styles = {
    'Pending Dispatch': JobStatusStyle('Pending Dispatch', Colors.blueGrey, Icons.pending),
    'Assigned': JobStatusStyle('Assigned', Colors.orange, Icons.assignment_ind),
    'Accepted': JobStatusStyle('Accepted', Colors.deepPurple, Icons.thumb_up),
    'Out for Delivery': JobStatusStyle('Out for Delivery', Colors.blue, Icons.delivery_dining),
    'Arrived': JobStatusStyle('Arrived', Colors.cyan, Icons.place),
    'Delivered': JobStatusStyle('Delivered', Colors.green, Icons.check_circle),
    'Partially Delivered': JobStatusStyle('Partially Delivered', Colors.lightGreen, Icons.rule),
    'Failed': JobStatusStyle('Failed', Colors.red, Icons.error),
    'Returned': JobStatusStyle('Returned', Colors.amber, Icons.keyboard_return),
    'Cancelled': JobStatusStyle('Cancelled', Colors.grey, Icons.cancel),
  };

  /// Jobs the rider still has to act on, in the order the job list shows
  /// them. Failed is active: the rider holds the goods until they're returned.
  static const List<String> activeOrder = ['Out for Delivery', 'Arrived', 'Failed', 'Accepted', 'Assigned'];

  static const Set<String> _done = {'Delivered', 'Partially Delivered'};
  static const Set<String> _waiting = {'Assigned', 'Accepted'};

  /// Style for [status]. Unknown statuses are shown as-is in grey.
  static JobStatusStyle of(String status) =>
      styles[status] ?? JobStatusStyle(status.isEmpty ? 'Unknown' : status, Colors.blueGrey, Icons.help_outline);

  static bool isDone(String status) => _done.contains(status);

  /// Assigned but not yet on the road.
  static bool isPending(String status) => _waiting.contains(status);
}
