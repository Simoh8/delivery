import 'package:flutter/material.dart';

import 'package:delivery/constants/job_actions.dart';

/// The lifecycle buttons at the bottom of the job details screen. While a
/// request is in flight every button is disabled and the tapped one spins.
class JobActionBar extends StatelessWidget {
  final List<JobActionButton> buttons;

  /// The action being sent, or null when idle.
  final String? busyAction;
  final void Function(String action) onPressed;

  const JobActionBar({
    super.key,
    required this.buttons,
    required this.busyAction,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    if (buttons.isEmpty) return const SizedBox.shrink();

    return Material(
      elevation: 8,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final b in buttons) ...[
                _button(context, b),
                if (b.note != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      b.note!,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                const SizedBox(height: 8),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _button(BuildContext context, JobActionButton b) {
    final action = b.action;
    final onTap = (action == null || busyAction != null) ? null : () => onPressed(action);
    final icon = action != null && action == busyAction
        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
        : Icon(b.icon);

    if (b.destructive) {
      final red = Theme.of(context).colorScheme.error;
      return OutlinedButton.icon(
        onPressed: onTap,
        icon: icon,
        label: Text(b.label),
        style: OutlinedButton.styleFrom(foregroundColor: red, side: BorderSide(color: red)),
      );
    }
    return FilledButton.icon(onPressed: onTap, icon: icon, label: Text(b.label));
  }
}
