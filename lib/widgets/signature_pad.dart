import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// The strokes of a signature, in logical pixels.
class SignatureStrokes {
  static const minPoints = 10;
  static const minExtent = 40.0;
  static const strokeWidth = 3.0;

  final List<List<Offset>> strokes = [];

  bool get isEmpty => strokes.isEmpty;
  int get pointCount => strokes.fold(0, (n, s) => n + s.length);

  Rect? get bounds {
    final points = strokes.expand((s) => s);
    if (points.isEmpty) return null;
    var r = Rect.fromPoints(points.first, points.first);
    for (final p in points) {
      r = r.expandToInclude(Rect.fromPoints(p, p));
    }
    return r;
  }

  /// Too little to be a signature: a tap, a dot or a tiny scribble.
  bool get isTooSmall {
    final b = bounds;
    return b == null || pointCount < minPoints || b.longestSide < minExtent;
  }

  void start(Offset p) => strokes.add([p]);

  void extend(Offset p) {
    if (strokes.isEmpty) strokes.add([]);
    strokes.last.add(p);
  }

  void clear() => strokes.clear();

  /// A PNG of [size] (logical pixels, scaled by [pixelRatio]) with black
  /// strokes on a white background.
  Future<Uint8List> toPng(Size size, {double pixelRatio = 2}) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(pixelRatio);
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    _paint(canvas);
    final image = await recorder
        .endRecording()
        .toImage((size.width * pixelRatio).ceil(), (size.height * pixelRatio).ceil());
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  }

  void _paint(Canvas canvas) {
    final paint = Paint()
      ..color = Colors.black
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    for (final s in strokes) {
      if (s.length == 1) {
        canvas.drawCircle(s.first, strokeWidth / 2, paint..style = PaintingStyle.fill);
        paint.style = PaintingStyle.stroke;
        continue;
      }
      final path = Path()..moveTo(s.first.dx, s.first.dy);
      for (final p in s.skip(1)) {
        path.lineTo(p.dx, p.dy);
      }
      canvas.drawPath(path, paint);
    }
  }
}

/// Opens a full-screen signing pad. Returns the PNG, or null if cancelled.
Future<Uint8List?> showSignaturePad(BuildContext context) => Navigator.of(context).push<Uint8List>(
      MaterialPageRoute(fullscreenDialog: true, builder: (_) => const SignaturePadPage()),
    );

class SignaturePadPage extends StatefulWidget {
  const SignaturePadPage({super.key});

  @override
  State<SignaturePadPage> createState() => _SignaturePadPageState();
}

class _SignaturePadPageState extends State<SignaturePadPage> {
  final _strokes = SignatureStrokes();
  Size _size = Size.zero;
  String? _error;
  bool _saving = false;

  Future<void> _done() async {
    if (_strokes.isTooSmall) {
      setState(() => _error = 'Ask the customer to sign');
      return;
    }
    setState(() => _saving = true);
    final png = await _strokes.toPng(_size);
    if (mounted) Navigator.of(context).pop(png);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Customer signature'),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => setState(() => _strokes.clear()),
            child: const Text('Clear'),
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Ask the customer to sign inside the box.'),
              const SizedBox(height: 8),
              Expanded(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    border: Border.all(color: Colors.grey.shade400),
                  ),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      _size = constraints.biggest;
                      return GestureDetector(
                        key: const Key('signature-area'),
                        onPanStart: (d) => setState(() {
                          _error = null;
                          _strokes.start(d.localPosition);
                        }),
                        onPanUpdate: (d) => setState(() => _strokes.extend(d.localPosition)),
                        child: CustomPaint(painter: _StrokesPainter(_strokes), size: Size.infinite),
                      );
                    },
                  ),
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                ),
              const SizedBox(height: 12),
              FilledButton(
                key: const Key('signature-done'),
                onPressed: _saving ? null : _done,
                child: const Text('Done'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StrokesPainter extends CustomPainter {
  final SignatureStrokes strokes;

  _StrokesPainter(this.strokes);

  @override
  void paint(Canvas canvas, Size size) => strokes._paint(canvas);

  @override
  bool shouldRepaint(covariant _StrokesPainter oldDelegate) => true;
}
