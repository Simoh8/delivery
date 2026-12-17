import 'package:flutter/material.dart';

/// Explains why location is needed before the system permission prompt.
/// Returns true when the rider chooses to continue.
Future<bool> showLocationExplainer(BuildContext context) async {
  final ok = await showModalBottomSheet<bool>(
    context: context,
    builder: (context) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Icon(Icons.my_location, size: 40),
            const SizedBox(height: 12),
            Text('Share your location while delivering', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            const Text(
              'While you have goods with you, the store can see where you are so it can follow the '
              'delivery. Sharing stops as soon as nothing is left with you. A notification shows '
              'whenever your location is being shared.',
            ),
            const SizedBox(height: 16),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Continue')),
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Not now')),
          ],
        ),
      ),
    ),
  );
  return ok ?? false;
}
