import 'package:flutter/material.dart';

import 'package:delivery/models/lifecycle_meta.dart';
import 'package:delivery/services/lifecycle_meta_service.dart';

/// Yes/no confirmation. Returns true only when the rider confirms.
Future<bool> showActionConfirmDialog(BuildContext context, String question, String confirmLabel) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      content: Text(question),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(confirmLabel)),
      ],
    ),
  );
  return ok ?? false;
}

/// Asks why the rider rejects the job. Returns the reason, or null if
/// cancelled.
Future<String?> showRejectReasonDialog(BuildContext context) =>
    showDialog<String>(context: context, builder: (_) => const _RejectReasonDialog());

class _RejectReasonDialog extends StatefulWidget {
  const _RejectReasonDialog();

  @override
  State<_RejectReasonDialog> createState() => _RejectReasonDialogState();
}

class _RejectReasonDialogState extends State<_RejectReasonDialog> {
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reason = _reason.text.trim();
    return AlertDialog(
      title: const Text('Reject delivery'),
      content: TextField(
        controller: _reason,
        autofocus: true,
        maxLines: 3,
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(labelText: 'Reason (required)', border: OutlineInputBorder()),
        onChanged: (_) => setState(() {}),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: reason.isEmpty ? null : () => Navigator.pop(context, reason),
          child: const Text('Reject'),
        ),
      ],
    );
  }
}

/// What the rider chose in the failure sheet.
class FailureReport {
  final String reason;
  final String? notes;

  const FailureReport(this.reason, this.notes);
}

/// Bottom sheet listing the backend's failure reasons. "Other" requires
/// notes. Returns null if dismissed.
Future<FailureReport?> showFailReasonSheet(BuildContext context, LifecycleMeta? meta) {
  return showModalBottomSheet<FailureReport>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _FailReasonSheet(reasons: meta?.failureReasons ?? const []),
  );
}

class _FailReasonSheet extends StatefulWidget {
  final List<String> reasons;

  const _FailReasonSheet({required this.reasons});

  @override
  State<_FailReasonSheet> createState() => _FailReasonSheetState();
}

class _FailReasonSheetState extends State<_FailReasonSheet> {
  final _notes = TextEditingController();
  late List<String> _reasons = widget.reasons;
  String? _selected;
  bool _loading = false;

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  Future<void> _reloadReasons() async {
    setState(() => _loading = true);
    final meta = await LifecycleMetaService.refresh();
    if (!mounted) return;
    setState(() {
      _loading = false;
      _reasons = meta?.failureReasons ?? const [];
    });
  }

  bool get _valid {
    if (_selected == null) return false;
    return _selected != LifecycleMeta.otherReason || _notes.text.trim().isNotEmpty;
  }

  @override
  Widget build(BuildContext context) {
    final needsNotes = _selected == LifecycleMeta.otherReason;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Why did the delivery fail?', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              if (_reasons.isEmpty)
                Row(
                  children: [
                    const Expanded(child: Text("Couldn't load failure reasons")),
                    if (_loading)
                      const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    else
                      TextButton(onPressed: _reloadReasons, child: const Text('Retry')),
                  ],
                )
              else
                for (final r in _reasons)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(r == _selected ? Icons.radio_button_checked : Icons.radio_button_unchecked),
                    title: Text(r),
                    onTap: () => setState(() => _selected = r),
                  ),
              const SizedBox(height: 8),
              TextField(
                controller: _notes,
                maxLines: 3,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: needsNotes ? 'Notes (required)' : 'Notes (optional)',
                  border: const OutlineInputBorder(),
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _valid
                    ? () => Navigator.pop(context, FailureReport(_selected!, _notes.text.trim()))
                    : null,
                child: const Text('Mark as failed'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
