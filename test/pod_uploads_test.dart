import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:delivery/services/api_client.dart';
import 'package:delivery/state/pod_uploads.dart';
import 'package:delivery/widgets/signature_pad.dart';

ApiException apiError(int status, String code) => ApiException(
      'backend: $code',
      statusCode: status,
      code: code,
      details: {'ok': false, 'error': code, 'message': 'backend: $code'},
    );

/// Each upload waits on a completer the test resolves, so states in between
/// can be checked.
class FakeUploader {
  final calls = <({String kind, String filename, int size})>[];
  final pending = <Completer<String>>[];
  final progress = <void Function(double)>[];

  Future<String> call(String job, String kind, List<int> bytes, String filename, void Function(double) onProgress) {
    calls.add((kind: kind, filename: filename, size: bytes.length));
    progress.add(onProgress);
    final c = Completer<String>();
    pending.add(c);
    return c.future;
  }
}

Uint8List img([int size = 10]) => Uint8List(size);

void main() {
  late FakeUploader uploader;
  late List<String> deleted;

  PodUploads make({int maxPhotos = 3, int maxBytes = 1000}) => PodUploads(
        deliveryJob: 'DJ-1',
        maxPhotos: maxPhotos,
        maxBytes: maxBytes,
        upload: uploader.call,
        deleteTemp: (path) async => deleted.add(path),
      );

  setUp(() {
    uploader = FakeUploader();
    deleted = [];
  });

  test('uploads as soon as a photo is added, with progress, then keeps the file_url', () async {
    final u = make();
    u.addPhoto(img(), tempPath: '/tmp/a.jpg');
    await pumpEventQueue();

    final photo = u.photos.single;
    expect(photo.status, UploadStatus.uploading);
    expect(u.pending, 1);
    expect(uploader.calls.single.kind, 'photo');

    uploader.progress.single(0.5);
    expect(photo.progress, 0.5);

    uploader.pending.single.complete('/private/files/pod-photo-1.jpg');
    await pumpEventQueue();
    expect(photo.status, UploadStatus.uploaded);
    expect(u.photoUrls, ['/private/files/pod-photo-1.jpg']);
    expect(u.pending, 0);
    expect(deleted, ['/tmp/a.jpg'], reason: 'temp file deleted after upload');
  });

  test('uploads one at a time, in order', () async {
    final u = make();
    u
      ..addPhoto(img(), tempPath: '/tmp/a.jpg')
      ..addPhoto(img(), tempPath: '/tmp/b.jpg');
    await pumpEventQueue();
    expect(uploader.calls, hasLength(1));
    expect(u.photos.last.status, UploadStatus.waiting);

    uploader.pending[0].complete('/a');
    await pumpEventQueue();
    expect(uploader.calls, hasLength(2));
    uploader.pending[1].complete('/b');
    await pumpEventQueue();
    expect(u.photoUrls, ['/a', '/b']);
  });

  test('a network error can be retried; the retry sends the same image again', () async {
    final u = make();
    u.addPhoto(img(7));
    await pumpEventQueue();
    uploader.pending.single.completeError(TimeoutException('t'));
    await pumpEventQueue();

    final photo = u.photos.single;
    expect(photo.status, UploadStatus.failed);
    expect(photo.canRetry, isTrue);
    expect(photo.error, 'No connection — try again');
    expect(u.failed, 1);

    u.retry(photo);
    await pumpEventQueue();
    expect(uploader.calls, hasLength(2));
    expect(uploader.calls[1].size, 7);
    uploader.pending[1].complete('/ok');
    await pumpEventQueue();
    expect(u.photoUrls, ['/ok']);
    expect(u.failed, 0);
  });

  for (final code in ['file_too_large', 'file_type_not_allowed', 'file_required']) {
    test('$code: failed with the backend message and no retry', () async {
      final u = make();
      u.addPhoto(img());
      await pumpEventQueue();
      uploader.pending.single.completeError(apiError(422, code));
      await pumpEventQueue();
      final photo = u.photos.single;
      expect(photo.status, UploadStatus.failed);
      expect(photo.error, 'backend: $code');
      expect(photo.canRetry, isFalse);
      u.retry(photo);
      await pumpEventQueue();
      expect(uploader.calls, hasLength(1));
    });
  }

  test('upload_limit stops new photos but keeps uploaded ones', () async {
    final u = make();
    u.addPhoto(img());
    await pumpEventQueue();
    uploader.pending[0].complete('/a');
    await pumpEventQueue();
    u.addPhoto(img());
    await pumpEventQueue();
    uploader.pending[1].completeError(apiError(409, 'upload_limit'));
    await pumpEventQueue();

    expect(u.limitReached, isTrue);
    expect(u.canAddPhoto, isFalse);
    expect(u.photos.last.canRetry, isFalse);
    u.remove(u.photos.last);
    expect(u.photoUrls, ['/a']);
  });

  for (final e in [apiError(409, 'invalid_transition'), apiError(403, 'forbidden'), apiError(404, 'not_found')]) {
    test('${e.code} reports a fatal error to the flow', () async {
      final u = make();
      String? fatal;
      u.onFatal = (err) => fatal = err.code;
      u.addPhoto(img());
      await pumpEventQueue();
      uploader.pending.single.completeError(e);
      await pumpEventQueue();
      expect(fatal, e.code);
      expect(u.photos.single.canRetry, isFalse);
    });
  }

  test('an image over the size limit fails without uploading', () async {
    final u = make(maxBytes: 100);
    u.addPhoto(img(101), tempPath: '/tmp/big.jpg');
    await pumpEventQueue();
    expect(uploader.calls, isEmpty);
    expect(u.photos.single.status, UploadStatus.failed);
    expect(u.photos.single.canRetry, isFalse);
  });

  test('max_photos caps photos; extra picks are discarded', () async {
    final u = make(maxPhotos: 1);
    u.addPhoto(img(), tempPath: '/tmp/1.jpg');
    expect(u.canAddPhoto, isFalse);
    u.addPhoto(img(), tempPath: '/tmp/2.jpg');
    await pumpEventQueue();
    expect(u.photos, hasLength(1));
    expect(deleted, contains('/tmp/2.jpg'));
  });

  test('remove deletes the temp file; a removed upload result is ignored', () async {
    final u = make();
    u.addPhoto(img(), tempPath: '/tmp/a.jpg');
    await pumpEventQueue();
    u.remove(u.photos.single);
    expect(deleted, ['/tmp/a.jpg']);
    uploader.pending.single.complete('/late');
    await pumpEventQueue();
    expect(u.photoUrls, isEmpty);
  });

  test('a new signature replaces the old one', () async {
    final u = make();
    u.setSignature(img(3));
    await pumpEventQueue();
    uploader.pending[0].complete('/sig1.png');
    await pumpEventQueue();
    expect(u.signatureUrl, '/sig1.png');
    expect(uploader.calls.single.kind, 'signature');
    expect(uploader.calls.single.filename, 'signature.png');

    u.setSignature(img(4));
    expect(u.signatureUrl, isNull);
    await pumpEventQueue();
    uploader.pending[1].complete('/sig2.png');
    await pumpEventQueue();
    expect(u.signatureUrl, '/sig2.png');
  });

  test('closing the flow deletes every remaining temp file', () async {
    final u = make();
    u
      ..addPhoto(img(), tempPath: '/tmp/a.jpg')
      ..addPhoto(img(), tempPath: '/tmp/b.jpg');
    u.dispose();
    expect(deleted, unorderedEquals(['/tmp/a.jpg', '/tmp/b.jpg']));
  });

  group('SignatureStrokes', () {
    test('refuses an empty, dotted or tiny signature', () {
      final s = SignatureStrokes();
      expect(s.isTooSmall, isTrue);
      s.start(const Offset(10, 10));
      expect(s.isTooSmall, isTrue);
      for (var i = 0; i < 20; i++) {
        s.extend(Offset(10 + i.toDouble(), 10)); // 20 points but only 19 px wide
      }
      expect(s.isTooSmall, isTrue);
    });

    test('accepts a real stroke', () {
      final s = SignatureStrokes()..start(const Offset(0, 0));
      for (var i = 1; i <= 30; i++) {
        s.extend(Offset(i * 5.0, (i % 5) * 4.0));
      }
      expect(s.pointCount, 31);
      expect(s.bounds!.width, 150);
      expect(s.isTooSmall, isFalse);
      s.clear();
      expect(s.isEmpty, isTrue);
    });

    testWidgets('exports a PNG', (tester) async {
      final s = SignatureStrokes()..start(const Offset(5, 5));
      for (var i = 1; i <= 20; i++) {
        s.extend(Offset(5 + i * 4.0, 5 + i * 2.0));
      }
      final png = await tester.runAsync(() => s.toPng(const Size(120, 60), pixelRatio: 1));
      expect(png!.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
    });
  });
}
