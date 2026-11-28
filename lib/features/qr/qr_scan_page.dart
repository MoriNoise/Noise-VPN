import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../core/l10n/strings.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/app_type.dart';

/// Opens the camera and returns the text of the first QR code it sees, or
/// null when the user backs out. Only call where [QrSupport.canScan].
Future<String?> scanQr(BuildContext context) {
  return Navigator.of(context).push<String>(
    MaterialPageRoute(fullscreenDialog: true, builder: (_) => const QrScanPage()),
  );
}

class QrScanPage extends StatefulWidget {
  const QrScanPage({super.key});

  @override
  State<QrScanPage> createState() => _QrScanPageState();
}

class _QrScanPageState extends State<QrScanPage> {
  final _controller = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
    detectionSpeed: DetectionSpeed.noDuplicates,
  );

  /// Set once a code is taken, so a second detection can't pop twice.
  bool _done = false;
  bool _picking = false;
  String? _message;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  static String? _firstText(BarcodeCapture? capture) {
    if (capture == null) return null;
    for (final b in capture.barcodes) {
      final v = b.rawValue?.trim();
      if (v != null && v.isNotEmpty) return v;
    }
    return null;
  }

  void _finish(String value) {
    if (_done || !mounted) return;
    _done = true;
    Navigator.of(context).pop(value);
  }

  void _onDetect(BarcodeCapture capture) {
    final value = _firstText(capture);
    if (value != null) _finish(value);
  }

  /// A QR code saved as a picture (a screenshot from a chat, say).
  Future<void> _fromImage() async {
    if (_picking) return;
    final s = S.of(context);
    setState(() {
      _picking = true;
      _message = null;
    });
    try {
      final file = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (file == null || !mounted) return;
      final capture = await _controller.analyzeImage(file.path, formats: const [BarcodeFormat.qrCode]);
      final value = _firstText(capture);
      if (value != null) {
        _finish(value);
      } else if (mounted) {
        setState(() => _message = s.qrNotFound);
      }
    } catch (e) {
      debugPrint('qr from image failed: $e');
      if (mounted) setState(() => _message = s.qrNotFound);
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final t = context.tokens;

    return Scaffold(
      backgroundColor: Colors.black,
      body: LayoutBuilder(
        builder: (context, c) {
          final side = (c.biggest.shortestSide * 0.68).clamp(180.0, 320.0).toDouble();
          final window = Rect.fromCenter(center: c.biggest.center(Offset.zero), width: side, height: side);
          return Stack(
            fit: StackFit.expand,
            children: [
              MobileScanner(
                controller: _controller,
                onDetect: _onDetect,
                scanWindow: window,
                errorBuilder: (context, error) => _CameraError(error: error),
              ),
              IgnorePointer(child: CustomPaint(painter: _FramePainter(window: window, color: t.accent))),
              // Top: back, title, flashlight.
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: s.cancel,
                          onPressed: () => Navigator.of(context).pop(),
                          icon: const Icon(Icons.close_rounded, color: Colors.white),
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            s.qrScanTitle,
                            style: AppType.title.copyWith(color: Colors.white),
                          ),
                        ),
                        ValueListenableBuilder<MobileScannerState>(
                          valueListenable: _controller,
                          builder: (context, state, _) {
                            if (!state.isRunning || state.torchState == TorchState.unavailable) {
                              return const SizedBox.shrink();
                            }
                            final on = state.torchState == TorchState.on;
                            return IconButton(
                              tooltip: s.torch,
                              onPressed: () => _controller.toggleTorch(),
                              icon: Icon(
                                on ? Icons.flashlight_on_rounded : Icons.flashlight_off_rounded,
                                color: on ? t.accent : Colors.white,
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              // Bottom: hint, image button, messages.
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _message ?? s.qrScanHint,
                          textAlign: TextAlign.center,
                          style: AppType.body.copyWith(color: _message == null ? Colors.white70 : t.warning),
                        ),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: _picking ? null : _fromImage,
                          style: FilledButton.styleFrom(
                            backgroundColor: Colors.white.withValues(alpha: 0.14),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                            textStyle: AppType.label.copyWith(fontWeight: FontWeight.w700),
                          ),
                          icon: _picking
                              ? const SizedBox.square(
                                  dimension: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                )
                              : const Icon(Icons.image_outlined, size: 18),
                          label: Text(s.qrFromImage),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Dims everything outside the scan window and draws its corners.
class _FramePainter extends CustomPainter {
  _FramePainter({required this.window, required this.color});

  final Rect window;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final hole = RRect.fromRectAndRadius(window, const Radius.circular(20));
    final dim = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRRect(hole);
    canvas.drawPath(dim, Paint()..color = Colors.black.withValues(alpha: 0.55));

    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    const len = 28.0;
    final r = window;
    for (final (corner, dx, dy) in [
      (r.topLeft, 1.0, 1.0),
      (r.topRight, -1.0, 1.0),
      (r.bottomLeft, 1.0, -1.0),
      (r.bottomRight, -1.0, -1.0),
    ]) {
      canvas.drawLine(corner + Offset(dx * 6, dy * 6), corner + Offset(dx * len, dy * 6), paint);
      canvas.drawLine(corner + Offset(dx * 6, dy * 6), corner + Offset(dx * 6, dy * len), paint);
    }
  }

  @override
  bool shouldRepaint(_FramePainter old) => old.window != window || old.color != color;
}

class _CameraError extends StatelessWidget {
  const _CameraError({required this.error});

  final MobileScannerException error;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final text = switch (error.errorCode) {
      MobileScannerErrorCode.permissionDenied => s.qrNoPermission,
      MobileScannerErrorCode.unsupported => s.qrNoCamera,
      _ => s.qrCameraError,
    };
    return ColoredBox(
      color: Colors.black,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.no_photography_outlined, size: 40, color: Colors.white54),
              const SizedBox(height: 12),
              Text(text, textAlign: TextAlign.center, style: AppType.body.copyWith(color: Colors.white70)),
            ],
          ),
        ),
      ),
    );
  }
}
