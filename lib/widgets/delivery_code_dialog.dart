import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:delivery/state/completion_controller.dart';

/// The customer-code modal. The code exists only in this text field (and in
/// the request it's sent with); it's cleared after a wrong attempt and when
/// the modal closes.
class DeliveryCodeDialog extends StatefulWidget {
  final CompletionController controller;
  final VoidCallback onCancel;

  const DeliveryCodeDialog({super.key, required this.controller, required this.onCancel});

  @override
  State<DeliveryCodeDialog> createState() => _DeliveryCodeDialogState();
}

class _DeliveryCodeDialogState extends State<DeliveryCodeDialog> with SingleTickerProviderStateMixin {
  final _code = TextEditingController();
  late final AnimationController _shake =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 450));
  Timer? _ticker;
  late int _seenWrongCodes = widget.controller.wrongCodes;

  CompletionController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    c.addListener(_onChange);
    // Countdowns for expiry and resend.
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    c.removeListener(_onChange);
    _ticker?.cancel();
    _shake.dispose();
    _code.clear();
    _code.dispose();
    super.dispose();
  }

  void _onChange() {
    if (!mounted) return;
    if (c.wrongCodes != _seenWrongCodes) {
      _seenWrongCodes = c.wrongCodes;
      _code.clear();
      _shake.forward(from: 0);
    }
    setState(() {});
  }

  static String _mmss(Duration d) =>
      '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final send = c.send;
    final length = c.rules.otpLength;
    final expiresIn = c.expiresIn;
    // The code can't be used any more (expired, locked or never sent).
    final needsNewCode = c.codeExpired || (!c.canSubmitCode && !c.isBusy);

    final lines = <Widget>[
      Text(
        send?.sentTo != null ? 'Code sent to ${send!.sentTo}' : CompletionController.alreadySent,
        style: theme.textTheme.bodyLarge,
      ),
      if (send?.isDeveloperConsole ?? false)
        Text('Test server: the code is on the Delivery Job form.', style: theme.textTheme.bodySmall),
      if (expiresIn != null)
        Text(
          c.codeExpired ? 'Code expired' : 'Code expires in ${_mmss(expiresIn)}',
          style: theme.textTheme.bodySmall?.copyWith(color: c.codeExpired ? theme.colorScheme.error : null),
        ),
      const SizedBox(height: 12),
      AnimatedBuilder(
        animation: _shake,
        builder: (context, child) => Transform.translate(
          offset: Offset(math.sin(_shake.value * math.pi * 6) * 10 * (1 - _shake.value), 0),
          child: child,
        ),
        child: TextField(
          key: const Key('delivery-code'),
          controller: _code,
          autofocus: true,
          enabled: c.canSubmitCode,
          keyboardType: TextInputType.number,
          autofillHints: const [AutofillHints.oneTimeCode],
          enableSuggestions: false,
          autocorrect: false,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(length),
          ],
          textAlign: TextAlign.center,
          style: theme.textTheme.headlineSmall?.copyWith(letterSpacing: 8),
          decoration: InputDecoration(
            hintText: '•' * length,
            border: const OutlineInputBorder(),
          ),
          onChanged: (_) => setState(() {}),
        ),
      ),
      if (c.error != null) ...[
        const SizedBox(height: 8),
        Text(c.error!, style: TextStyle(color: theme.colorScheme.error)),
      ],
      if (c.evidenceProblem != null) ...[
        const SizedBox(height: 8),
        Text(c.evidenceProblem!, key: const Key('evidence-problem'), style: theme.textTheme.bodySmall),
      ],
      if (c.attemptsLeft != null)
        Text('Attempts left: ${c.attemptsLeft}', style: theme.textTheme.bodySmall),
      if (c.canRetry)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(onPressed: c.retry, icon: const Icon(Icons.refresh), label: const Text('Retry')),
        ),
      if (needsNewCode && !c.canRetry) ...[
        const SizedBox(height: 8),
        FilledButton.tonal(
          key: const Key('send-new-code'),
          onPressed: c.canResend ? c.sendCode : null,
          child: Text(c.canResend ? 'Send a new code' : _resendLabel()),
        ),
      ],
    ];

    return AlertDialog(
      title: const Text('Customer code'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: lines),
      ),
      actions: [
        TextButton(
          key: const Key('resend'),
          onPressed: c.canResend ? c.sendCode : null,
          child: Text(c.canResend ? 'Resend code${_sendsLeft()}' : _resendLabel()),
        ),
        TextButton(onPressed: widget.onCancel, child: const Text('Cancel')),
        FilledButton(
          key: const Key('confirm-code'),
          onPressed: c.canSubmitCode && c.evidenceProblem == null && _code.text.length == length
              ? () => c.submitCode(_code.text)
              : null,
          child: c.busy == CompletionBusy.submitting || c.busy == CompletionBusy.sending
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('Confirm delivery'),
        ),
      ],
    );
  }

  String _sendsLeft() {
    final left = c.send?.sendsLeft;
    return left == null ? '' : ' ($left left)';
  }

  String _resendLabel() {
    if (c.noSendsLeft) return 'No resends left';
    if (c.isBusy) return 'Resend code';
    return 'Resend in ${_mmss(c.resendIn)}';
  }
}
