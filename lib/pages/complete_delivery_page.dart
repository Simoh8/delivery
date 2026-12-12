import 'package:flutter/material.dart';

import 'package:delivery/models/lifecycle_meta.dart';
import 'package:delivery/models/proof_of_delivery.dart';
import 'package:delivery/state/completion_controller.dart';
import 'package:delivery/widgets/delivery_code_dialog.dart';
import 'package:delivery/widgets/pod_evidence_section.dart';

/// Completing an Arrived job: outcome and recipient, then the customer's
/// code when the job needs one. The caller owns [controller] and reads the
/// outcome from it once this page closes.
class CompleteDeliveryPage extends StatefulWidget {
  final CompletionController controller;

  const CompleteDeliveryPage({super.key, required this.controller});

  @override
  State<CompleteDeliveryPage> createState() => _CompleteDeliveryPageState();
}

class _CompleteDeliveryPageState extends State<CompleteDeliveryPage> {
  late final _name = TextEditingController(text: c.recipientName);
  late final _phone = TextEditingController(text: c.recipientPhone);
  late final _notes = TextEditingController(text: c.notes);
  bool _dialogOpen = false;
  bool _leaving = false;

  CompletionController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    c.addListener(_onChange);
  }

  @override
  void dispose() {
    c.removeListener(_onChange);
    _name.dispose();
    _phone.dispose();
    _notes.dispose();
    super.dispose();
  }

  /// All navigation for the flow lives here: open or close the code modal,
  /// and leave when the job changed under us.
  void _onChange() {
    if (!mounted) return;
    if (c.screen == CompletionScreen.code && !_dialogOpen) {
      _openCodeDialog();
    } else if (c.screen != CompletionScreen.code && _dialogOpen) {
      _dialogOpen = false;
      Navigator.of(context).pop();
    }
    if (c.screen == CompletionScreen.exited && !_leaving) {
      _leaving = true;
      Navigator.of(context).pop();
    }
    setState(() {});
  }

  Future<void> _openCodeDialog() async {
    _dialogOpen = true;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => DeliveryCodeDialog(
        controller: c,
        onCancel: () => Navigator.of(dialogContext).pop(),
      ),
    );
    // Still marked open: the rider closed it (Cancel or back).
    if (_dialogOpen) {
      _dialogOpen = false;
      c.leaveCode();
    }
  }

  static String _outcomeLabel(String outcome) =>
      outcome == CompletionRules.partiallyDelivered ? 'Partially delivered' : outcome;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(c.screen == CompletionScreen.done ? 'Completed' : 'Complete delivery')),
      body: SafeArea(child: c.screen == CompletionScreen.done ? _done(context) : _form(context)),
    );
  }

  Widget _form(BuildContext context) {
    final theme = Theme.of(context);
    final editable = !c.isBusy;
    final waitingForDispatcher = c.screen == CompletionScreen.dispatcher;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(c.job.id, style: theme.textTheme.titleMedium),
        Text(c.job.customerName),
        const SizedBox(height: 16),
        if (c.rules.outcomes.length > 1)
          SegmentedButton<String>(
            showSelectedIcon: false,
            segments: [
              for (final o in c.rules.outcomes)
                ButtonSegment(
                  value: o,
                  label: Text(_outcomeLabel(o)),
                  // Quantities are recorded per item, so a job needs items.
                  enabled: o != CompletionRules.partiallyDelivered || c.hasItems,
                ),
            ],
            selected: {c.outcome},
            onSelectionChanged: editable ? (s) => c.updateForm(outcome: s.first) : null,
          ),
        if (!c.hasItems && c.rules.outcomes.contains(CompletionRules.partiallyDelivered))
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('This delivery has no items, so it can only be fully delivered.',
                style: theme.textTheme.bodySmall),
          ),
        if (c.isPartial) ...[
          const SizedBox(height: 12),
          PartialItemsSection(controller: c),
        ],
        const SizedBox(height: 16),
        TextField(
          controller: _name,
          enabled: editable,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Recipient name (required)', border: OutlineInputBorder()),
          onChanged: (v) => c.updateForm(recipientName: v),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _phone,
          enabled: editable,
          keyboardType: TextInputType.phone,
          decoration: const InputDecoration(labelText: 'Recipient phone (optional)', border: OutlineInputBorder()),
          onChanged: (v) => c.updateForm(recipientPhone: v),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _notes,
          enabled: editable,
          maxLines: 3,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(
            labelText: c.isPartial ? 'What was left? (required)' : 'Notes (optional)',
            border: const OutlineInputBorder(),
          ),
          onChanged: (v) => c.updateForm(notes: v),
        ),
        const SizedBox(height: 16),
        PodEvidenceSection(controller: c),
        const SizedBox(height: 16),
        if (c.allowedByDispatcher)
          _banner(context, Icons.verified_user, Colors.green, 'Allowed by dispatcher',
              'You can complete this delivery without a code.'),
        if (waitingForDispatcher) _dispatcherPanel(context),
        if (c.error != null && !waitingForDispatcher && c.errorKind != CompletionErrorKind.items) ...[
          Text(c.error!, style: TextStyle(color: theme.colorScheme.error)),
          if (c.canRetry)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(onPressed: c.retry, icon: const Icon(Icons.refresh), label: const Text('Retry')),
            ),
          const SizedBox(height: 8),
        ],
        if (!waitingForDispatcher && !c.job.otpRequired && c.formValid && c.evidenceProblem != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(c.evidenceProblem!, style: theme.textTheme.bodySmall),
          ),
        if (!waitingForDispatcher)
          FilledButton(
            key: const Key('complete-main'),
            // Sending the code isn't blocked by uploads: they finish while the
            // customer reads it out. Confirming without a code needs them done.
            onPressed: !c.isBusy && (c.job.otpRequired ? c.formValid : c.canConfirm) ? c.proceed : null,
            child: c.isBusy
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : Text(_mainLabel()),
          ),
      ],
    );
  }

  String _mainLabel() {
    if (!c.job.otpRequired) return 'Confirm delivery';
    return c.hasLiveCode ? 'Enter customer code' : 'Send code to customer';
  }

  Widget _dispatcherPanel(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      color: Colors.amber.shade50,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (c.dispatcherMessage != null) Text(c.dispatcherMessage!),
            const SizedBox(height: 4),
            Text(CompletionController.askDispatcher, style: theme.textTheme.titleSmall),
            if (c.error != null) ...[
              const SizedBox(height: 4),
              Text(c.error!, style: theme.textTheme.bodySmall),
            ],
            const SizedBox(height: 8),
            FilledButton.icon(
              key: const Key('check-again'),
              onPressed: c.isBusy ? null : c.checkAgain,
              icon: c.busy == CompletionBusy.checking
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.refresh),
              label: const Text('Check again'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _banner(BuildContext context, IconData icon, Color color, String title, String text) {
    return Card(
      color: color.withValues(alpha: 0.1),
      child: ListTile(
        leading: Icon(icon, color: color),
        title: Text(title),
        subtitle: Text(text),
      ),
    );
  }

  Widget _done(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.check_circle, color: Colors.green, size: 96),
            const SizedBox(height: 16),
            Text(c.doneTitle, style: theme.textTheme.headlineSmall),
            const SizedBox(height: 8),
            Text('Received by ${c.recipientName.trim()}'),
            if (c.verificationText != null) Text(c.verificationText!, style: theme.textTheme.bodySmall),
            if (c.job.status == CompletionRules.partiallyDelivered) ...[
              const SizedBox(height: 12),
              const Text('Bring the undelivered items back to the store, then tap "Return items to store".',
                  textAlign: TextAlign.center),
            ],
            const SizedBox(height: 24),
            FilledButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Done')),
          ],
        ),
      ),
    );
  }
}
