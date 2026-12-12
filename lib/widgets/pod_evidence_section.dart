import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import 'package:delivery/models/proof_of_delivery.dart';
import 'package:delivery/state/completion_controller.dart';
import 'package:delivery/state/pod_uploads.dart';
import 'package:delivery/widgets/signature_pad.dart';

/// Photos and the customer's signature for Complete delivery. Each image
/// uploads as soon as it's added.
class PodEvidenceSection extends StatefulWidget {
  final CompletionController controller;

  const PodEvidenceSection({super.key, required this.controller});

  @override
  State<PodEvidenceSection> createState() => _PodEvidenceSectionState();
}

class _PodEvidenceSectionState extends State<PodEvidenceSection> {
  final _picker = ImagePicker();
  bool _cameraUnavailable = false;

  CompletionController get c => widget.controller;
  PodUploads get uploads => c.uploads;

  Future<void> _pick(ImageSource source) async {
    final side = c.rules.photoMaxSidePx.toDouble();
    try {
      // Resized and re-encoded as JPEG on the phone before upload.
      final file = await _picker.pickImage(source: source, maxWidth: side, maxHeight: side, imageQuality: 80);
      if (file == null) return;
      uploads.addPhoto(await file.readAsBytes(), tempPath: file.path);
    } on PlatformException {
      if (source == ImageSource.camera && mounted) {
        setState(() => _cameraUnavailable = true);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Camera unavailable — choose a photo from the gallery')),
        );
      }
    }
  }

  Future<void> _sign() async {
    final png = await showSignaturePad(context);
    if (png != null) uploads.setSignature(png);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rules = c.rules;
    final busy = c.isBusy;
    final signature = uploads.signature;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Photos ${rules.photoRequired ? '(required)' : '(optional)'}', style: theme.textTheme.titleSmall),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final u in uploads.photos) _thumb(context, u),
            if (uploads.canAddPhoto)
              OutlinedButton.icon(
                key: const Key('take-photo'),
                onPressed: busy ? null : () => _pick(ImageSource.camera),
                icon: const Icon(Icons.photo_camera),
                label: const Text('Take photo'),
              ),
            if (uploads.canAddPhoto && _cameraUnavailable)
              TextButton.icon(
                onPressed: busy ? null : () => _pick(ImageSource.gallery),
                icon: const Icon(Icons.photo_library),
                label: const Text('Choose from gallery'),
              ),
          ],
        ),
        if (uploads.limitReached)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('Upload limit reached: use the photos already uploaded.', style: theme.textTheme.bodySmall),
          ),
        const SizedBox(height: 16),
        Text('Customer signature ${rules.signatureRequired ? '(required)' : '(optional)'}',
            style: theme.textTheme.titleSmall),
        const SizedBox(height: 8),
        Row(
          children: [
            if (signature != null) ...[_thumb(context, signature, wide: true), const SizedBox(width: 8)],
            OutlinedButton.icon(
              key: const Key('sign'),
              onPressed: busy || uploads.limitReached ? null : _sign,
              icon: const Icon(Icons.draw),
              label: Text(signature == null ? 'Get signature' : 'Sign again'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _thumb(BuildContext context, PodUpload u, {bool wide = false}) {
    final theme = Theme.of(context);
    final size = Size(wide ? 120 : 84, 84);
    final failed = u.status == UploadStatus.failed;

    Widget overlay;
    switch (u.status) {
      case UploadStatus.waiting:
      case UploadStatus.uploading:
        overlay = SizedBox(
          width: 32,
          height: 32,
          child: CircularProgressIndicator(
            value: u.status == UploadStatus.uploading && u.progress > 0 ? u.progress : null,
            strokeWidth: 3,
          ),
        );
      case UploadStatus.uploaded:
        overlay = const Align(
          alignment: Alignment.bottomLeft,
          child: Padding(padding: EdgeInsets.all(4), child: Icon(Icons.check_circle, color: Colors.green)),
        );
      case UploadStatus.failed:
        overlay = u.canRetry
            ? IconButton.filled(
                tooltip: 'Retry',
                onPressed: () => uploads.retry(u),
                icon: const Icon(Icons.refresh),
              )
            : Icon(Icons.error, color: theme.colorScheme.error);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox.fromSize(
          size: size,
          child: Stack(
            fit: StackFit.expand,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: ColoredBox(color: Colors.white, child: Image.memory(u.bytes, fit: BoxFit.cover)),
              ),
              if (failed) ColoredBox(color: theme.colorScheme.error.withValues(alpha: 0.25)),
              Center(child: overlay),
              Align(
                alignment: Alignment.topRight,
                child: InkWell(
                  onTap: c.isBusy ? null : () => uploads.remove(u),
                  child: const CircleAvatar(radius: 11, child: Icon(Icons.close, size: 14)),
                ),
              ),
            ],
          ),
        ),
        if (failed && u.error != null)
          SizedBox(
            width: size.width,
            child: Text(u.error!, maxLines: 3, style: TextStyle(fontSize: 11, color: theme.colorScheme.error)),
          ),
      ],
    );
  }
}

/// Quantity delivered for each item of a partial delivery.
class PartialItemsSection extends StatelessWidget {
  final CompletionController controller;

  const PartialItemsSection({super.key, required this.controller});

  static String _qty(double q) => q == q.roundToDouble() ? q.toInt().toString() : q.toString();

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final theme = Theme.of(context);
    final editable = !c.isBusy;
    final left = c.itemsLeft;
    final itemsError = c.errorKind == CompletionErrorKind.items ? c.error : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Quantity delivered', style: theme.textTheme.titleSmall),
        for (final line in c.job.lines)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(line.itemName),
            subtitle: Text('of ${_qty(line.qty)} ${line.uom}'.trim()),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  key: Key('less-${line.row}'),
                  onPressed: editable && c.deliveredQty(line.row) > 0
                      ? () => c.setDelivered(line.row, (c.deliveredQty(line.row) - 1).ceilToDouble())
                      : null,
                  icon: const Icon(Icons.remove_circle_outline),
                ),
                Text(_qty(c.deliveredQty(line.row)), style: theme.textTheme.titleMedium),
                IconButton(
                  key: Key('more-${line.row}'),
                  onPressed: editable && c.deliveredQty(line.row) < line.qty
                      ? () => c.setDelivered(line.row, (c.deliveredQty(line.row) + 1).floorToDouble())
                      : null,
                  icon: const Icon(Icons.add_circle_outline),
                ),
              ],
            ),
          ),
        if (left.isNotEmpty)
          Text(
            'Left with you: ${left.map((l) => '${_qty(l.left)} ${l.uom} ${l.name}'.replaceAll('  ', ' ')).join(', ')}',
            style: theme.textTheme.bodySmall,
          ),
        if (c.itemsProblem != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(c.itemsProblem!, style: TextStyle(color: theme.colorScheme.error)),
          )
        else if (itemsError != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(itemsError, style: TextStyle(color: theme.colorScheme.error)),
          ),
      ],
    );
  }
}
