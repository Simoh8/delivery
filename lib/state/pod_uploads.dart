import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:delivery/models/proof_of_delivery.dart';
import 'package:delivery/services/completion_service.dart';

typedef PodFileUploader = Future<String> Function(
  String deliveryJob,
  String kind,
  List<int> bytes,
  String filename,
  void Function(double progress) onProgress,
);
typedef TempFileDeleter = Future<void> Function(String path);

enum UploadKind {
  photo('photo'),
  signature('signature');

  final String apiValue;
  const UploadKind(this.apiValue);
}

enum UploadStatus { waiting, uploading, uploaded, failed }

/// One photo or signature in the completion flow. The image bytes stay in
/// memory for the thumbnail; nothing is written to disk by the app.
class PodUpload {
  final int id;
  final UploadKind kind;
  final Uint8List bytes;

  /// The picker's temp file, deleted after upload, on remove or on close.
  String? tempPath;
  UploadStatus status = UploadStatus.waiting;
  double progress = 0;
  String? fileUrl;
  String? error;
  bool canRetry = false;

  PodUpload._(this.id, this.kind, this.bytes, this.tempPath);
}

/// Uploads photos and the signature one at a time, as soon as they're added,
/// and keeps the returned `file_url`s for submit_proof_of_delivery.
class PodUploads extends ChangeNotifier {
  PodUploads({
    required this.deliveryJob,
    this.maxPhotos = 3,
    this.maxBytes = 5 * 1024 * 1024,
    PodFileUploader? upload,
    TempFileDeleter? deleteTemp,
  })  : _upload = upload ?? CompletionService.uploadPodFile,
        _deleteTemp = deleteTemp ?? _deleteFile;

  final String deliveryJob;
  final int maxPhotos;
  final int maxBytes;
  final PodFileUploader _upload;
  final TempFileDeleter _deleteTemp;

  /// Called when an upload shows the job can't be completed any more
  /// (changed status, not the rider's, gone, or logged out).
  void Function(CompletionError error)? onFatal;

  final _items = <PodUpload>[];
  var _nextId = 0;
  bool _limitReached = false;
  bool _running = false;
  bool _disposed = false;

  List<PodUpload> get photos => _items.where((u) => u.kind == UploadKind.photo).toList();
  PodUpload? get signature => _items.where((u) => u.kind == UploadKind.signature).firstOrNull;

  /// The server's 10-uploads-per-arrival limit was hit.
  bool get limitReached => _limitReached;
  bool get canAddPhoto => photos.length < maxPhotos && !_limitReached;

  /// Waiting or uploading.
  int get pending => _items.where((u) => u.status == UploadStatus.waiting || u.status == UploadStatus.uploading).length;
  int get failed => _items.where((u) => u.status == UploadStatus.failed).length;

  List<String> get photoUrls => [
        for (final u in _items)
          if (u.kind == UploadKind.photo && u.status == UploadStatus.uploaded) u.fileUrl!,
      ];

  String? get signatureUrl {
    final s = signature;
    return s != null && s.status == UploadStatus.uploaded ? s.fileUrl : null;
  }

  void addPhoto(Uint8List bytes, {String? tempPath}) {
    if (!canAddPhoto) {
      if (tempPath != null) _deleteTemp(tempPath);
      return;
    }
    _add(UploadKind.photo, bytes, tempPath);
  }

  /// A new signature replaces the old one (its server copy expires unused).
  void setSignature(Uint8List png) {
    final old = signature;
    if (old != null) _items.remove(old);
    _add(UploadKind.signature, png, null);
  }

  void retry(PodUpload u) {
    if (!_items.contains(u) || u.status != UploadStatus.failed || !u.canRetry) return;
    u
      ..status = UploadStatus.waiting
      ..error = null
      ..progress = 0;
    _notify();
    _pump();
  }

  void remove(PodUpload u) {
    if (!_items.remove(u)) return;
    _discardTemp(u);
    _notify();
  }

  /// Deletes every temp file (the flow is closing).
  void discardAll() {
    for (final u in _items) {
      _discardTemp(u);
    }
  }

  void _add(UploadKind kind, Uint8List bytes, String? tempPath) {
    final u = PodUpload._(_nextId++, kind, bytes, tempPath);
    if (bytes.length > maxBytes) {
      u
        ..status = UploadStatus.failed
        ..error = 'Larger than ${maxBytes ~/ (1024 * 1024)} MB. Remove it and take another.'
        ..canRetry = false;
    }
    _items.add(u);
    _notify();
    _pump();
  }

  Future<void> _pump() async {
    if (_running) return;
    _running = true;
    try {
      while (!_disposed) {
        final next = _items.where((u) => u.status == UploadStatus.waiting).firstOrNull;
        if (next == null) break;
        next
          ..status = UploadStatus.uploading
          ..progress = 0;
        _notify();
        try {
          final url = await _upload(
            deliveryJob,
            next.kind.apiValue,
            next.bytes,
            next.kind == UploadKind.signature ? 'signature.png' : 'photo-${next.id}.jpg',
            (p) {
              next.progress = p;
              _notify();
            },
          );
          if (!_items.contains(next)) continue; // removed meanwhile
          next
            ..status = UploadStatus.uploaded
            ..fileUrl = url
            ..progress = 1;
          _discardTemp(next);
        } catch (e) {
          if (!_items.contains(next)) continue;
          _failed(next, CompletionError.fromError(e));
        }
        _notify();
      }
    } finally {
      _running = false;
    }
  }

  void _failed(PodUpload u, CompletionError e) {
    u
      ..status = UploadStatus.failed
      ..error = e.message
      ..canRetry = false;
    switch (e.kind) {
      case CompletionErrorKind.network:
        u.canRetry = true;
      case CompletionErrorKind.uploadLimit:
        _limitReached = true;
      case CompletionErrorKind.conflict:
      case CompletionErrorKind.forbidden:
      case CompletionErrorKind.notFound:
      case CompletionErrorKind.sessionExpired:
        onFatal?.call(e);
      default:
        break; // fileRejected, invalid: remove it and take another.
    }
  }

  void _discardTemp(PodUpload u) {
    final path = u.tempPath;
    if (path == null) return;
    u.tempPath = null;
    _deleteTemp(path);
  }

  static Future<void> _deleteFile(String path) async {
    try {
      await File(path).delete();
    } catch (_) {
      // Already gone; the OS clears the picker's cache eventually anyway.
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    discardAll();
    super.dispose();
  }
}
