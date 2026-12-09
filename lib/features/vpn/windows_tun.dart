import 'split_tunnel.dart';
import 'vpn_backend.dart';
import 'windows_tun_stub.dart' if (dart.library.io) 'windows_tun_io.dart' as impl;

/// The desktop sing-box + Xray TUN engine.
///  * Windows: run from the app's own `xray\` folder (fixed paths, so
///    antivirus scans them once), sing-box owns the Wintun adapter.
///  * macOS: see `mac_tun_io.dart` (no Network Extension needed; sing-box
///    runs as root after the administrator prompt).
/// Null where it can't run (other platforms, files missing).
abstract interface class WindowsTunEngine {
  static WindowsTunEngine? create() => impl.createWindowsTunEngine();

  Stream<VpnStatusEvent> get status;

  /// A session is up (both processes alive).
  bool get isActive;

  /// Throws [VpnEngineException] when it can't start.
  Future<void> start({
    required String config,
    required List<String> bypassSubnets,
    String? dnsServer,
    SplitMode splitMode = SplitMode.off,
    List<String> splitApps = const [],
  });

  Future<void> stop();

  /// Delay in ms of a real request through the running tunnel.
  Future<int?> connectedDelay(String url);

  /// Kills processes a crashed earlier run left behind.
  Future<void> cleanupStale();

  /// Recent engine events and process output, for Diagnostics.
  String get log;
}
