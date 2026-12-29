import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show AppExitResponse;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_info.dart';
import '../../core/l10n/locale_controller.dart';
import '../../core/l10n/strings.dart';
import '../../core/prefs.dart';
import '../servers/server_models.dart';
import '../servers/servers_controller.dart';
import 'config_tweaks.dart';
import 'installed_apps.dart';
import 'vpn_backend.dart';
import 'vpn_settings.dart';

enum VpnFailure {
  unsupported,
  noServers,
  permissionDenied,

  /// Windows VPN mode: the app isn't elevated. flutter_vless's
  /// requestPermission() there only reports elevation, it can't grant it.
  needsAdmin,
  startFailed,
  timeout,

  /// Xray refused the server's config.
  configRejected,

  /// The server's routing can't run on this platform.
  routing,

  /// Settings require Android's Always-on VPN, which isn't turned on.
  alwaysOnRequired,

  /// Android's Always-on VPN owns the session: turn it off in system settings.
  alwaysOnManaged,

  /// iOS/macOS: the app and the tunnel can't share the profile (App Group /
  /// Keychain setup).
  keychain,
}

VpnFailure _failureFor(VpnEngineError e) => switch (e) {
      VpnEngineError.config => VpnFailure.configRejected,
      VpnEngineError.routing => VpnFailure.routing,
      VpnEngineError.alwaysOnRequired => VpnFailure.alwaysOnRequired,
      VpnEngineError.alwaysOnManaged => VpnFailure.alwaysOnManaged,
      VpnEngineError.keychain => VpnFailure.keychain,
      VpnEngineError.permissionDenied => VpnFailure.permissionDenied,
      VpnEngineError.cancelled || VpnEngineError.other => VpnFailure.startFailed,
    };

@immutable
class VpnState {
  const VpnState({
    this.phase = VpnPhase.disconnected,
    this.server,
    this.duration = 0,
    this.uploadSpeed = 0,
    this.downloadSpeed = 0,
    this.upload = 0,
    this.download = 0,
    this.failure,
    this.reconnecting = false,
  });

  final VpnPhase phase;

  /// The server of the current (or last attempted) session.
  final VpnServer? server;
  final int duration;
  final int uploadSpeed;
  final int downloadSpeed;
  final int upload;
  final int download;
  final VpnFailure? failure;

  /// Connecting again after the Windows sing-box engine stopped by itself.
  final bool reconnecting;

  bool get isActive => phase == VpnPhase.connected || phase == VpnPhase.connecting;

  VpnState copyWith({
    VpnPhase? phase,
    VpnServer? server,
    int? duration,
    int? uploadSpeed,
    int? downloadSpeed,
    int? upload,
    int? download,
    VpnFailure? failure,
    bool clearFailure = false,
    bool? reconnecting,
  }) {
    final nextPhase = phase ?? this.phase;
    return VpnState(
      phase: nextPhase,
      server: server ?? this.server,
      duration: duration ?? this.duration,
      uploadSpeed: uploadSpeed ?? this.uploadSpeed,
      downloadSpeed: downloadSpeed ?? this.downloadSpeed,
      upload: upload ?? this.upload,
      download: download ?? this.download,
      failure: clearFailure ? null : (failure ?? this.failure),
      // Only meaningful while connecting.
      reconnecting: nextPhase == VpnPhase.connecting ? (reconnecting ?? this.reconnecting) : false,
    );
  }
}

class VpnController extends Notifier<VpnState> {
  static const _lastServerKey = 'vpn.lastServerId';

  /// No status for this long while "connected" means: go and check.
  static const _silence = Duration(seconds: 6);

  /// Right after the user connects or disconnects, the service is still
  /// starting or stopping; don't second-guess it during this window.
  static const _grace = Duration(seconds: 10);

  /// Engine setup and start() must answer within this; some ROMs (HyperOS,
  /// MIUI) never complete the platform call instead of throwing.
  static const _callTimeout = Duration(seconds: 15);

  /// The system VPN dialog waits on the user, so it gets longer.
  static const _permissionTimeout = Duration(seconds: 60);

  /// From a granted permission to the engine's "connected".
  static const _connectTimeout = Duration(seconds: 25);

  /// iOS: flutter_vless 1.1.9 keeps one start alive for up to 30 s while the
  /// network changes (Wi-Fi to mobile data), so the app must wait longer.
  static const _iosConnectTimeout = Duration(seconds: 40);

  /// On Windows and macOS, start() only returns once the whole native
  /// startup is done: Core preflight, then (VPN mode) the Wintun adapter or
  /// Packet Tunnel, firewall rules and a packet-path probe. flutter_vless
  /// allows itself up to 40 s for the VPN part alone, and a first run waits
  /// for antivirus scanning of xray.exe. Giving up earlier stopped sessions
  /// that were about to connect. The native side has its own bounded
  /// budgets, so these are only a safety net.
  static bool get _desktop =>
      !kIsWeb && (defaultTargetPlatform == TargetPlatform.windows || defaultTargetPlatform == TargetPlatform.macOS);
  static Duration get _startTimeout => _desktop ? const Duration(seconds: 90) : _callTimeout;
  static Duration get _startGuard {
    if (_desktop) return const Duration(seconds: 100);
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) return _iosConnectTimeout;
    return _connectTimeout;
  }

  StreamSubscription<VpnStatusEvent>? _sub;
  Timer? _stopGuard;

  /// The Windows sing-box engine doesn't reconnect by itself (flutter_vless
  /// does): when it stops on its own, the app starts it again, with growing
  /// pauses, within Settings → Advanced → Reconnect.
  Timer? _retryTimer;
  int _retryCount = 0;
  DateTime? _connectedAt;

  /// An intended stop (disconnect, restart, switching server) is underway:
  /// its "disconnected" is not a drop.
  bool _intentionalStop = false;
  Timer? _watchdog;
  Timer? _connectGuard;

  /// Bumped on every connect/disconnect, so a slow call from an older
  /// attempt can't change the state of a newer one.
  int _attempt = 0;

  /// Set while an attempt has called start() and waits for "connected".
  DateTime? _awaitingSince;
  AppLifecycleListener? _lifecycle;
  DateTime _lastEvent = DateTime.now();
  DateTime _lastCommand = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  VpnState build() {
    final backend = ref.watch(vpnBackendProvider);
    _sub?.cancel();
    _sub = backend.status.listen(_onStatus);
    _lifecycle?.dispose();
    _lifecycle = AppLifecycleListener(onResume: verify, onExitRequested: _onExitRequested);
    _watchdog?.cancel();
    _watchdog = Timer.periodic(const Duration(seconds: 3), (_) {
      if (state.phase != VpnPhase.disconnected && DateTime.now().difference(_lastEvent) > _silence) verify();
    });
    ref.onDispose(() {
      _sub?.cancel();
      _stopGuard?.cancel();
      _retryTimer?.cancel();
      _connectGuard?.cancel();
      _watchdog?.cancel();
      _lifecycle?.dispose();
    });

    // Engine options must be in place before the first initialization: a
    // quick tile or menu-bar control can cold-launch the app.
    _setEngineOptions();
    ref.listen(vpnSettingsProvider, (_, _) => _setEngineOptions());
    ref.listen(localeProvider, (_, _) => _setEngineOptions());

    // Listen for status from launch, not only after the first Connect, so a
    // session that is already running (or that ended meanwhile) shows up.
    Future.microtask(() async {
      try {
        await backend.ensureInitialized();
      } catch (e) {
        debugPrint('vpn init at launch failed: $e');
      }
      await verify();
    });
    return const VpnState();
  }

  /// Hands the engine options from Settings to the backend. They take
  /// effect at the next initialization (the next connect, or
  /// [applyEngineOptionsNow]).
  void _setEngineOptions() {
    final s = S.forCode(ref.read(localeProvider).languageCode);
    ref.read(vpnBackendProvider).setOptions(
          ref.read(vpnSettingsProvider).toVlessOptions(disconnectLabel: s.disconnect, quickLabel: AppInfo.name),
        );
  }

  /// Applies engine options right away when no session is running (Apple
  /// requires the tunnel to be stopped before its options change). Returns
  /// false when they will apply on the next connect instead.
  Future<bool> applyEngineOptionsNow() async {
    _setEngineOptions();
    if (state.phase != VpnPhase.disconnected) return false;
    try {
      await ref.read(vpnBackendProvider).ensureInitialized();
    } catch (e) {
      debugPrint('vpn re-init failed: $e');
    }
    return true;
  }

  /// Brings the screen in line with what is really running. Called on
  /// launch, when the app comes back to the foreground, and when status
  /// updates stop arriving.
  Future<void> verify() async {
    if (DateTime.now().difference(_lastCommand) < _grace) return;
    // Still in setup or on the system VPN dialog: there is no service yet,
    // and the connect timeouts cover this part.
    if (state.phase == VpnPhase.connecting && _awaitingSince == null) return;
    final alive = await ref.read(vpnBackendProvider).isSessionAlive();
    if (alive == null) return;

    if (!alive && state.phase == VpnPhase.connected && _shouldSelfHeal()) {
      _scheduleRetry();
      return;
    }
    if (!alive && state.phase != VpnPhase.disconnected) {
      final wasConnecting = state.phase == VpnPhase.connecting;
      _stopGuard?.cancel();
      _attempt++;
      _endAttempt();
      state = state.copyWith(
        phase: VpnPhase.disconnected,
        uploadSpeed: 0,
        downloadSpeed: 0,
        duration: 0,
        // The service went away before ever connecting: say so.
        failure: wasConnecting ? VpnFailure.startFailed : null,
      );
    } else if (alive && state.phase == VpnPhase.disconnected) {
      // Running from before the app was (re)opened. Status updates fill in
      // the numbers; the server is the one last connected.
      state = state.copyWith(phase: VpnPhase.connected, server: state.server ?? _lastServer());
    }
  }

  /// Closing the window on desktop. On Windows the plugin keeps its
  /// traffic barrier after the app exits without an explicit stop, which
  /// leaves the machine without internet, so stop first.
  Future<AppExitResponse> _onExitRequested() async {
    _intentionalStop = true;
    _cancelRetry();
    if (state.phase != VpnPhase.disconnected) {
      _attempt++;
      _endAttempt();
      try {
        await ref.read(vpnBackendProvider).stop().timeout(const Duration(seconds: 8));
      } catch (e) {
        debugPrint('vpn stop on exit failed: $e');
      }
    }
    return AppExitResponse.exit;
  }

  VpnServer? _lastServer() {
    final id = ref.read(sharedPreferencesProvider).getString(_lastServerKey);
    if (id == null) return null;
    for (final s in ref.read(serversControllerProvider).servers) {
      if (s.id == id) return s;
    }
    return null;
  }

  void _onStatus(VpnStatusEvent e) {
    _lastEvent = DateTime.now();
    // A late "connecting" from the engine must not undo a user's disconnect,
    // nor bring back the spinner after a timeout or a failed start.
    if (e.phase == VpnPhase.connecting &&
        (state.phase == VpnPhase.disconnecting || (state.phase == VpnPhase.disconnected && _awaitingSince == null))) {
      return;
    }
    if (e.phase == VpnPhase.disconnected) _stopGuard?.cancel();

    if (e.phase == VpnPhase.connected) {
      _intentionalStop = false;
      _cancelRetry();
      _connectedAt ??= DateTime.now();
    }

    // The Windows sing-box engine stopped by itself: start it again.
    if (e.phase == VpnPhase.disconnected && state.phase == VpnPhase.connected && _shouldSelfHeal()) {
      _scheduleRetry();
      return;
    }

    if (e.phase == VpnPhase.disconnected && state.phase == VpnPhase.connecting) {
      final since = _awaitingSince;
      // Early or before start(): the "disconnected" of the session we just
      // stopped (restart, reconnect). Not about this attempt.
      if (since == null || DateTime.now().difference(since) < const Duration(seconds: 2)) return;
      // The engine gave up on its own while we waited for it.
      _attempt++;
      _endAttempt();
      if (_retryCount > 0 && _shouldSelfHeal()) {
        _scheduleRetry();
        return;
      }
      state = state.copyWith(
        phase: VpnPhase.disconnected,
        uploadSpeed: 0,
        downloadSpeed: 0,
        duration: 0,
        failure: VpnFailure.startFailed,
      );
      return;
    }
    if (e.phase == VpnPhase.connected || e.phase == VpnPhase.disconnected) _endAttempt();
    if (e.phase == VpnPhase.disconnected) _connectedAt = null;

    final live = e.phase == VpnPhase.connected;
    state = state.copyWith(
      phase: e.phase,
      duration: live ? e.duration : (e.phase == VpnPhase.disconnected ? 0 : state.duration),
      uploadSpeed: live ? e.uploadSpeed : 0,
      downloadSpeed: live ? e.downloadSpeed : 0,
      upload: live ? e.upload : state.upload,
      download: live ? e.download : state.download,
      clearFailure: live,
    );
  }

  /// Connects, or disconnects when a session is active or starting.
  Future<void> toggle({required String disconnectLabel}) async {
    switch (state.phase) {
      case VpnPhase.disconnected:
        await connect(disconnectLabel: disconnectLabel);
      case VpnPhase.connecting:
      case VpnPhase.connected:
        await disconnect();
      case VpnPhase.disconnecting:
        break;
    }
  }

  /// [retry]: the app restarting a session that stopped by itself.
  Future<void> connect({required String disconnectLabel, bool retry = false}) async {
    if (!retry) {
      _cancelRetry();
      _retryCount = 0;
    }
    _intentionalStop = false;
    _connectedAt = null;
    final server = ref.read(resolvedServerProvider);
    if (server == null) {
      state = state.copyWith(phase: VpnPhase.disconnected, failure: VpnFailure.noServers);
      return;
    }
    final backend = ref.read(vpnBackendProvider);
    _lastCommand = DateTime.now();
    if (!backend.isSupported) {
      state = state.copyWith(phase: VpnPhase.disconnected, failure: VpnFailure.unsupported);
      return;
    }
    _endAttempt();
    final attempt = ++_attempt;
    bool current() => attempt == _attempt;

    state = state.copyWith(
      phase: VpnPhase.connecting,
      server: server,
      upload: 0,
      download: 0,
      duration: 0,
      clearFailure: true,
    );
    try {
      _setEngineOptions();
      await backend.ensureInitialized().timeout(_callTimeout);
      if (!current()) return;

      final options = await _options();
      if (!current()) return;

      // Proxy-only opens no tunnel, so it needs neither the Android VPN
      // dialog nor administrator rights on Windows.
      if (!options.proxyOnly) {
        final granted = await backend.requestPermission().timeout(_permissionTimeout);
        if (!current()) return;
        if (!granted) {
          final windows = !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
          state = state.copyWith(
            phase: VpnPhase.disconnected,
            failure: windows ? VpnFailure.needsAdmin : VpnFailure.permissionDenied,
          );
          return;
        }
      }

      // Started before start() so a start() that never returns is covered too.
      _awaitingSince = DateTime.now();
      _connectGuard?.cancel();
      _connectGuard = Timer(_startGuard, () => _giveUp(attempt, VpnFailure.timeout));

      await backend
          .start(
            remark: server.remark,
            config: server.config,
            disconnectLabel: disconnectLabel,
            options: options,
          )
          .timeout(_startTimeout);
      if (!current()) return;
      _lastEvent = DateTime.now();
      await ref.read(sharedPreferencesProvider).setString(_lastServerKey, server.id);
    } on TimeoutException catch (e) {
      debugPrint('vpn start timed out: $e');
      await _giveUp(attempt, VpnFailure.timeout);
    } on VpnEngineException catch (e) {
      // Replaced by a newer start or a stop: that one owns the state now.
      if (e.error == VpnEngineError.cancelled) return;
      debugPrint('vpn start refused: $e');
      await _giveUp(attempt, _failureFor(e.error));
    } catch (e) {
      debugPrint('vpn start failed: $e');
      await _giveUp(attempt, VpnFailure.startFailed);
    }
  }

  void _endAttempt() {
    _connectGuard?.cancel();
    _connectGuard = null;
    _awaitingSince = null;
  }

  /// Ends a connect attempt that won't succeed: error on screen, engine
  /// stopped, button usable again.
  Future<void> _giveUp(int attempt, VpnFailure failure) async {
    if (attempt != _attempt || state.phase != VpnPhase.connecting) return;
    _attempt++; // anything still in flight for this attempt is now stale
    _endAttempt();
    _lastCommand = DateTime.now();
    _intentionalStop = true;
    // A restart after a drop failed (server or network still down): wait and
    // try again. A config Xray rejects won't get better, so that one stops.
    final transient = failure == VpnFailure.startFailed || failure == VpnFailure.timeout;
    if (_retryCount > 0 && transient && _shouldSelfHeal(ignoreIntent: true)) {
      unawaited(ref.read(vpnBackendProvider).stop().timeout(_callTimeout).catchError((Object e) {
        debugPrint('vpn stop after failed restart: $e');
      }));
      _scheduleRetry();
      return;
    }
    _retryCount = 0;
    state = state.copyWith(
      phase: VpnPhase.disconnected,
      uploadSpeed: 0,
      downloadSpeed: 0,
      duration: 0,
      failure: failure,
    );
    // Don't let a half-started engine keep running; don't wait on it either.
    unawaited(ref.read(vpnBackendProvider).stop().timeout(_callTimeout).catchError((Object e) {
      debugPrint('vpn stop after failed start: $e');
    }));
  }

  /// Turns Settings → Connection into flutter_vless options.
  Future<VpnStartOptions> _options() async {
    final settings = ref.read(vpnSettingsProvider);
    final android = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    final iOS = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
    final windows = !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
    final macOS = !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;
    // geoip.dat / geosite.dat ship with the Android and Windows runtimes, and
    // with the macOS sing-box + Xray TUN engine (not flutter_vless's macOS
    // proxy mode).
    final geoData = android || windows || (macOS && !settings.proxyOnly);
    var blocked = <String>[];
    if (android && !settings.proxyOnly && settings.selectedApps.isNotEmpty) {
      switch (settings.perAppMode) {
        case PerAppMode.off:
          break;
        case PerAppMode.bypass:
          blocked = settings.selectedApps.toList();
        case PerAppMode.only:
          try {
            final apps = await ref.read(installedAppsProvider.future);
            blocked = [
              for (final a in apps)
                if (!settings.selectedApps.contains(a.package)) a.package,
            ];
          } catch (e) {
            // Without the app list everything stays in the tunnel.
            debugPrint('installed apps unavailable: $e');
          }
      }
    }
    return VpnStartOptions(
      proxyOnly: settings.proxyOnly,
      socksPort: settings.socksPort,
      blockedApps: blocked,
      bypassSubnets: settings.bypassLan ? VpnSettings.lanSubnets : const [],
      dnsThroughTunnel: settings.dnsThroughTunnel,
      windowsFastTun: !settings.windowsStrictTun,
      // Only the fast sing-box engine can pick traffic by program.
      splitMode: windows && !settings.proxyOnly ? settings.effectiveSplitMode : SplitMode.off,
      splitApps: windows && !settings.proxyOnly ? settings.splitApps : const [],
      tweaks: ConfigTweaks(
        dnsServer: settings.dnsServer,
        // iOS rejects system bypass subnets, and flutter_vless 1.1.7 on
        // Android refuses any list that covers its virtual DNS (10.0.85.53,
        // inside 10.0.0.0/8) and no longer routes by it. On both, LAN goes
        // direct inside Xray instead; the plugin's DNS rules stay first.
        directSubnets: (iOS || android) && !settings.proxyOnly && settings.bypassLan
            ? VpnSettings.lanSubnets
            : const [],
        bypassIran: settings.bypassIran,
        blockAds: settings.blockAds && geoData,
        fragment: settings.fragment,
        geoData: geoData,
      ),
    );
  }

  /// Applies changed settings to a running session.
  Future<void> restart({required String disconnectLabel}) async {
    if (!state.isActive) return;
    _intentionalStop = true;
    _cancelRetry();
    _retryCount = 0;
    await ref.read(vpnBackendProvider).stop().timeout(_callTimeout).catchError((_) {});
    await connect(disconnectLabel: disconnectLabel);
  }

  Future<void> disconnect() async {
    if (state.phase == VpnPhase.disconnected) return;
    _intentionalStop = true;
    _retryCount = 0;
    // Waiting between restarts: nothing is running, so just stop waiting.
    if (_retryTimer != null) {
      _cancelRetry();
      _attempt++;
      _endAttempt();
      _lastCommand = DateTime.now();
      state = state.copyWith(phase: VpnPhase.disconnected, uploadSpeed: 0, downloadSpeed: 0, duration: 0);
      return;
    }
    _lastCommand = DateTime.now();
    _attempt++; // a connect still in progress must not go on after this
    _endAttempt();
    state = state.copyWith(phase: VpnPhase.disconnecting);
    // If the engine never confirms, don't leave the button stuck.
    _stopGuard?.cancel();
    _stopGuard = Timer(const Duration(seconds: 6), () {
      if (state.phase == VpnPhase.disconnecting) {
        state = state.copyWith(phase: VpnPhase.disconnected, uploadSpeed: 0, downloadSpeed: 0, duration: 0);
      }
    });
    try {
      await ref.read(vpnBackendProvider).stop().timeout(_callTimeout);
    } on VpnEngineException catch (e) {
      debugPrint('vpn stop refused: $e');
      if (e.error == VpnEngineError.alwaysOnManaged) {
        // The system keeps the VPN up; say so instead of pretending it stopped.
        _stopGuard?.cancel();
        state = state.copyWith(phase: VpnPhase.connected, failure: VpnFailure.alwaysOnManaged);
      }
    } catch (e) {
      debugPrint('vpn stop failed: $e');
    }
  }

  /// After the user picks another location while connected.
  Future<void> reconnect({required String disconnectLabel}) async {
    if (!state.isActive) return;
    final next = ref.read(resolvedServerProvider);
    if (next == null || next.id == state.server?.id) return;
    _intentionalStop = true;
    _cancelRetry();
    _retryCount = 0;
    await ref.read(vpnBackendProvider).stop().timeout(_callTimeout).catchError((_) {});
    await connect(disconnectLabel: disconnectLabel);
  }

  void clearFailure() => state = state.copyWith(clearFailure: true);

  bool _shouldSelfHeal({bool ignoreIntent = false}) {
    if (_intentionalStop && !ignoreIntent) return false;
    if (ref.read(vpnBackendProvider).ownsReconnect) return false;
    return ref.read(vpnSettingsProvider).autoReconnect;
  }

  void _cancelRetry() {
    _retryTimer?.cancel();
    _retryTimer = null;
  }

  /// Waits 2, 4, 8… seconds (up to the longest pause in Settings), then
  /// connects again. Stops after the attempts in Settings (0 = no limit).
  void _scheduleRetry() {
    final settings = ref.read(vpnSettingsProvider);
    // A session that stayed up a while starts the count again.
    final up = _connectedAt;
    if (up != null && DateTime.now().difference(up) > const Duration(minutes: 1)) _retryCount = 0;
    _connectedAt = null;

    final limit = settings.reconnectAttempts;
    if (limit > 0 && _retryCount >= limit) {
      _retryCount = 0;
      _cancelRetry();
      _endAttempt();
      state = state.copyWith(
        phase: VpnPhase.disconnected,
        uploadSpeed: 0,
        downloadSpeed: 0,
        duration: 0,
        failure: VpnFailure.startFailed,
      );
      return;
    }
    final seconds = math.min(settings.reconnectMaxDelay.clamp(1, 600).toInt(), 2 << math.min(_retryCount, 8));
    _retryCount++;
    _endAttempt();
    state = state.copyWith(
      phase: VpnPhase.connecting,
      uploadSpeed: 0,
      downloadSpeed: 0,
      duration: 0,
      clearFailure: true,
      reconnecting: true,
    );
    debugPrint('vpn engine stopped; reconnect #$_retryCount in ${seconds}s');
    _cancelRetry();
    _retryTimer = Timer(Duration(seconds: seconds), () {
      _retryTimer = null;
      if (state.phase != VpnPhase.connecting) return;
      final label = S.forCode(ref.read(localeProvider).languageCode).disconnect;
      unawaited(connect(disconnectLabel: label, retry: true));
    });
  }
}

final vpnControllerProvider = NotifierProvider<VpnController, VpnState>(VpnController.new);
