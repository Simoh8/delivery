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
    'Pending': JobStatusStyle('Pending', Colors.orange, Icons.pending),
    'Dispatched': JobStatusStyle('Dispatched', Colors.indigo, Icons.assignment_ind),
    'Accepted': JobStatusStyle('Accepted', Colors.deepPurple, Icons.thumb_up),
    'En Route': JobStatusStyle('En Route', Colors.blue, Icons.delivery_dining),
    'Arrived': JobStatusStyle('Arrived', Colors.cyan, Icons.place),
    'In Progress': JobStatusStyle('In Progress', Colors.teal, Icons.hourglass_top),
    'Completed': JobStatusStyle('Completed', Colors.green, Icons.check_circle),
    'Failed': JobStatusStyle('Failed', Colors.red, Icons.error),
    'Cancelled': JobStatusStyle('Cancelled', Colors.grey, Icons.cancel),
  };

  static const Set<String> _done = {'Completed'};
  static const Set<String> _waiting = {'Pending', 'Dispatched', 'Accepted'};

  /// Style for [status]. Unknown statuses are shown as-is in grey.
  static JobStatusStyle of(String status) =>
      styles[status] ?? JobStatusStyle(status.isEmpty ? 'Unknown' : status, Colors.blueGrey, Icons.help_outline);

  static bool isDone(String status) => _done.contains(status);

  /// Assigned but not yet on the road.
  static bool isPending(String status) => _waiting.contains(status);
}
