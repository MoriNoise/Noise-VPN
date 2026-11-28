import 'package:flutter/foundation.dart';

/// Where a QR code can be scanned with the camera (mobile_scanner has no
/// Windows or Linux backend). Showing a QR code works everywhere.
abstract final class QrSupport {
  static bool get canScan {
    if (kIsWeb) return false;
    return switch (defaultTargetPlatform) {
      TargetPlatform.android || TargetPlatform.iOS || TargetPlatform.macOS => true,
      _ => false,
    };
  }
}
