import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_vless/flutter_vless.dart';

import '../../core/config/app_config.dart';
import '../servers/server_models.dart';
import 'geo_assets.dart';
import 'vpn_backend.dart';
import 'windows_tun.dart';

bool get _iOS => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
bool get _mac => !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;

/// flutter_vless 1.1.7 (Xray core) on Android, iOS, macOS and Windows.
///
/// VPN mode on Windows (unless Strict mode is on) and on macOS uses the
/// sing-box + Xray TUN engine instead. flutter_vless's macOS VPN mode needs a
/// Packet Tunnel extension signed with a paid Apple Developer team; without
/// it saving the VPN profile fails and every connect ends in "permission
/// denied".
class FlutterVlessBackend implements VpnBackend {
  FlutterVlessBackend() {
    _vless = FlutterVless(onStatusChanged: _onStatus);
    final fast = _fast;
    if (fast != null) {
      fast.status.listen((e) {
        if (e.phase == VpnPhase.disconnected) _fastActive = false;
        if (!_status.isClosed) _status.add(e);
      });
      // A crash may have left the previous session's processes running.
      unawaited(fast.cleanupStale());
    }
  }

  /// Windows and macOS: the sing-box + Xray TUN engine (null elsewhere or
  /// when its files are missing).
  final WindowsTunEngine? _fast = WindowsTunEngine.create();

  /// The running session belongs to [_fast], not flutter_vless.
  bool _fastActive = false;

  /// flutter_vless may hold a Windows session (or its traffic barrier).
  bool _vlessUsed = false;

  /// The last session was the fast engine's.
  bool _lastWasFast = false;

  @override
  bool get ownsReconnect => !_lastWasFast;

  late FlutterVless _vless;
  final _status = StreamController<VpnStatusEvent>.broadcast();
  Future<void>? _init;

  VlessOptions _wanted = const VlessOptions();

  /// The options the engine was last initialized with ('' = none yet).
  String _initializedKey = '';
  String? _optionsError;

  @override
  bool get isSupported => true;

  @override
  Stream<VpnStatusEvent> get status => _status.stream;

  @override
  String? get optionsError => _optionsError;

  static String _key(VlessOptions o) {
    try {
      return jsonEncode(o.toMap());
    } catch (_) {
      return 'invalid';
    }
  }

  @override
  void setOptions(VlessOptions options) {
    _wanted = options;
    // Re-initialize on the next call when anything changed. flutter_vless
    // takes options at construction, so a new instance is created then.
    if (_key(options) != _initializedKey && _init != null) _init = null;
  }

  void _onStatus(VlessStatus s) {
    // flutter_vless reports "disconnected" when (re)initialized; that says
    // nothing about the fast engine's session.
    if (_fastActive) return;
    final phase = switch (s.connectionState) {
      VlessConnectionState.connected => VpnPhase.connected,
      VlessConnectionState.connecting => VpnPhase.connecting,
      VlessConnectionState.disconnected => VpnPhase.disconnected,
      VlessConnectionState.disconnecting => VpnPhase.disconnecting,
      VlessConnectionState.unknown => null,
    };
    if (phase == null || _status.isClosed) return;
    _status.add(VpnStatusEvent(
      phase: phase,
      duration: s.duration,
      uploadSpeed: s.uploadSpeed,
      downloadSpeed: s.downloadSpeed,
      upload: s.upload,
      download: s.download,
    ));
  }

  @override
  Future<void> ensureInitialized() {
    final init = _init ??= _initialize();
    // macOS VPN mode doesn't use flutter_vless; only ping and proxy mode do.
    if (_mac && _fast != null) {
      return init.catchError((Object e) => debugPrint('flutter_vless init failed (macOS TUN unaffected): $e'));
    }
    return init;
  }

  Future<void> _initWith(VlessOptions options) async {
    final vless = FlutterVless(onStatusChanged: _onStatus, options: options);
    await vless
        .initializeVless(
          // Android: the status bar icon of the VPN notification. The plugin's
          // default (mipmap/ic_launcher) doesn't exist in this app, so Android
          // showed its generic "i". File: res/drawable/ic_stat_noise.xml.
          notificationIconResourceType: _android ? 'drawable' : null,
          notificationIconResourceName: _android ? 'ic_stat_noise' : null,
          providerBundleIdentifier: AppConfig.appleBundleId,
          groupIdentifier: AppConfig.appleGroupId,
          // iOS shares the profile's Keychain item with the tunnel through
          // the App Group (no separate keychain-access-groups entitlement).
          keychainAccessGroup: _iOS ? AppConfig.appleGroupId : null,
        )
        // A hung init would otherwise be cached and block every retry.
        .timeout(const Duration(seconds: 15));
    _vless = vless;
    _initializedKey = _key(options);
  }

  Future<void> _initialize() async {
    final wanted = _wanted;
    try {
      await _initWith(wanted);
      _optionsError = null;
    } on TimeoutException {
      _init = null; // allow a retry on the next attempt
      rethrow;
    } catch (e) {
      if (_key(wanted) == _key(const VlessOptions())) {
        _init = null;
        rethrow;
      }
      // The engine refused an option (an unsupported quick control, Android
      // too old for "require Always-on"…). Connecting still works with the
      // defaults; Settings shows the error.
      debugPrint('vpn options refused, using defaults: $e');
      try {
        await _initWith(const VlessOptions());
        _optionsError = e is PlatformException ? (e.message ?? e.code) : '$e';
      } catch (_) {
        _init = null;
        rethrow;
      }
    }
  }

  @override
  Future<bool> requestPermission() async {
    // macOS: the TUN engine asks for the administrator password itself when
    // it starts; flutter_vless would try to save a Network Extension profile.
    if (_mac && _fast != null) return true;
    return _vless.requestPermission();
  }

  /// flutter_vless error codes → app errors. Native messages are never shown.
  static VpnEngineException _map(PlatformException e) {
    if (e.code == 'VPN_START_CANCELLED') return const VpnEngineException(VpnEngineError.cancelled);
    if (e.code == 'ALWAYS_ON_MANAGED') return const VpnEngineException(VpnEngineError.alwaysOnManaged);
    if (e.code == 'VPN_KEYCHAIN_ERROR') return VpnEngineException(VpnEngineError.keychain, e.code);
    if (e.code.contains('ALWAYS_ON')) return VpnEngineException(VpnEngineError.alwaysOnRequired, e.code);
    final failure = VlessConfigurationFailure.fromDetails(e.details);
    if (e.code.contains('ROUTING') || failure?.stage == 'routing') {
      return VpnEngineException(VpnEngineError.routing, e.code);
    }
    if (failure != null) return VpnEngineException(VpnEngineError.config, failure.stage);
    return VpnEngineException(VpnEngineError.other, e.code);
  }

  @override
  Future<void> start({
    required String remark,
    required String config,
    required String disconnectLabel,
    VpnStartOptions options = const VpnStartOptions(),
  }) async {
    final fast = _fast;
    if (fast != null && !options.proxyOnly && (options.windowsFastTun || _mac)) {
      if (_vlessUsed) {
        try {
          await _vless.stopVless();
        } catch (_) {}
        _vlessUsed = false;
      }
      _fastActive = true;
      _lastWasFast = true;
      try {
        await fast.start(
          config: options.tweaks.apply(config),
          bypassSubnets: options.bypassSubnets,
          dnsServer: options.tweaks.dnsServer,
          splitMode: options.splitMode,
          splitApps: options.splitApps,
        );
      } on VpnEngineException {
        _fastActive = false;
        rethrow;
      } catch (e) {
        _fastActive = false;
        throw VpnEngineException(VpnEngineError.other, '$e');
      }
      return;
    }
    if (_fastActive && fast != null) {
      await fast.stop();
      _fastActive = false;
    }
    _lastWasFast = false;
    _vlessUsed = true;

    var prepared = options.proxyOnly ? _withSocksPort(config, options.socksPort) : config;
    prepared = options.tweaks.apply(prepared);
    // Only Windows and macOS take system bypass subnets (as direct rules
    // after flutter_vless's own DNS guard). iOS rejects them and Android
    // 1.1.7 rejects 10.0.0.0/8; the controller makes Xray direct rules there.
    final subnets = options.proxyOnly || _iOS || _android || options.bypassSubnets.isEmpty ? null : options.bypassSubnets;
    try {
      await _vless.startVless(
        remark: remark,
        config: prepared,
        proxyOnly: options.proxyOnly,
        blockedApps: options.proxyOnly || !_android || options.blockedApps.isEmpty ? null : options.blockedApps,
        bypassSubnets: subnets,
        // proxy = system DNS goes through the tunnel instead of the local network.
        androidDnsPolicy:
            _android && !options.proxyOnly && options.dnsThroughTunnel ? AndroidDnsPolicy.proxy : AndroidDnsPolicy.config,
        notificationDisconnectButtonName: disconnectLabel.length > 80 ? disconnectLabel.substring(0, 80) : disconnectLabel,
        // Windows: use the geo files next to the app instead of copying them
        // into a new private folder on every connect.
        geoAssetsDirectory: bundledGeoAssetsDirectory(),
      );
    } on PlatformException catch (e) {
      throw _map(e);
    }
  }

  /// Proxy-only mode serves the config's SOCKS inbound to other apps, so
  /// that inbound gets the port chosen in Settings.
  static String _withSocksPort(String config, int port) {
    try {
      final json = jsonDecode(config) as Map<String, dynamic>;
      for (final inbound in (json['inbounds'] as List? ?? const [])) {
        if (inbound is Map && inbound['protocol'] == 'socks') inbound['port'] = port;
      }
      return jsonEncode(json);
    } catch (_) {
      return config;
    }
  }

  @override
  Future<void> stop() async {
    final fast = _fast;
    // isActive too: a session that runs must be stopped even if a stray
    // status event cleared _fastActive.
    if (fast != null && (_fastActive || fast.isActive)) {
      await fast.stop();
      _fastActive = false;
      return;
    }
    try {
      await _vless.stopVless();
    } on PlatformException catch (e) {
      throw _map(e);
    }
  }

  static const _native = MethodChannel('noisevpn/native');

  @override
  Future<bool?> isSessionAlive() async {
    if (_fastActive || (_fast?.isActive ?? false)) return _fast?.isActive ?? false;
    if (!_android) return null;
    try {
      return await _native.invokeMethod<bool>('vpnServiceRunning');
    } catch (_) {
      return null;
    }
  }

  @override
  /// Real delay through Xray with the server's own config.
  Future<int?> delay(VpnServer server) async {
    try {
      await ensureInitialized();
      final ms = await _vless.getServerDelay(config: server.config, url: AppConfig.pingUrl);
      return ms > 0 ? ms : null;
    } catch (e) {
      debugPrint('ping failed: $e');
      return null;
    }
  }

  @override
  Future<int?> connectedDelay() async {
    final fast = _fast;
    if (_fastActive && fast != null) return fast.connectedDelay(AppConfig.pingUrl);
    try {
      final ms = await _vless.getConnectedServerDelay(url: AppConfig.pingUrl).timeout(const Duration(seconds: 15));
      return ms > 0 ? ms : null;
    } catch (e) {
      debugPrint('connected delay failed: $e');
      return null;
    }
  }

  @override
  Future<EngineCapabilities?> capabilities() async {
    try {
      await ensureInitialized();
      final c = await _vless.getCapabilities();
      // iOS lists Control Center only with the widget extension installed.
      final surfaces = _iOS && !c.controlCenterExtensionConfigured
          ? c.quickAccessSurfaces.where((s) => s != QuickAccessSurface.controlCenter && s != QuickAccessSurface.platformDefault)
          : c.quickAccessSurfaces;
      return EngineCapabilities(
        quickAccess: c.optionsVersion > 0 && surfaces.isNotEmpty,
        addQuickTile: c.requestAddQuickTile,
        customReconnect: c.customReconnectBackoff,
        onDemand: c.onDemand,
        alwaysOn: c.alwaysOn,
        alwaysOnEnabled: c.alwaysOnEnabled,
        lockdownEnabled: c.lockdownEnabled,
        killSwitch: c.killSwitch,
      );
    } catch (e) {
      debugPrint('capabilities unavailable: $e');
      return null;
    }
  }

  @override
  Future<QuickTileResult> addQuickTile() async {
    try {
      return switch (await _vless.requestAddQuickTile()) {
        QuickTileAddResult.added => QuickTileResult.added,
        QuickTileAddResult.alreadyAdded => QuickTileResult.alreadyAdded,
        QuickTileAddResult.declined => QuickTileResult.declined,
        QuickTileAddResult.unsupported => QuickTileResult.unsupported,
      };
    } catch (_) {
      return QuickTileResult.unsupported;
    }
  }

  @override
  Future<void> clearQuickAccess() => _vless.clearQuickAccessProfile();

  @override
  Future<String?> coreVersion() async {
    try {
      await ensureInitialized();
      final v = (await _vless.getCoreVersion()).trim();
      return v.isEmpty ? null : v;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<String> diagnostics() async {
    var native = '';
    try {
      native = await _vless.getProviderDebugSnapshot();
    } catch (_) {}
    final fast = _fast?.log ?? '';
    if (fast.isEmpty) return native;
    return '== TUN (sing-box + Xray) ==\n$fast${native.isEmpty ? '' : '\n\n== flutter_vless ==\n$native'}';
  }

  @override
  void dispose() => _status.close();
}
