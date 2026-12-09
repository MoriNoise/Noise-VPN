import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../core/config/app_config.dart';
import 'split_tunnel.dart';
import 'vpn_backend.dart';
import 'windows_tun.dart';
import 'windows_tun_config.dart';

/// macOS TUN without a Network Extension (no paid Apple Developer account,
/// no provisioning profile): the same sing-box + Xray pair as on Windows.
///
/// * Xray runs as the user with the server's own config, behind a private,
///   password-protected local SOCKS port. Its sockets are bound to the real
///   network interface, so its connections to the servers skip the TUN.
/// * sing-box needs root for the utun device, its routes and the system DNS.
///   A small root helper does that: `noise-tun.sh` + `sing-box` in
///   `/Library/PrivilegedHelperTools/noisevpn` (root-owned), plus
///   `/etc/sudoers.d/noisevpn` so this user can run that one script through
///   `sudo -n` without a password. It is installed with one administrator
///   prompt the first time (and again only when an update changes it);
///   connecting and disconnecting never ask after that.
///
/// The helper is installed from copies in `~/Library/Application Support/
/// NoiseVPN/runtime`: the app may run from a privacy-protected folder (a
/// debug build in ~/Documents) that a root shell can't read.
///
/// Files, inside `noisevpn.app/Contents`:
///   * `MacOS/xray`, `MacOS/sing-box` (universal binaries),
///   * `Resources/xray/geoip.dat`, `geosite.dat`, `noise-tun.sh`.
/// `macos/xray/bundle_runtime.sh` (an Xcode build phase) puts them there.
WindowsTunEngine? createMacTunEngine() {
  if (!Platform.isMacOS) return null;
  try {
    final exeDir = File(Platform.resolvedExecutable).parent;
    final res = '${exeDir.parent.path}/Resources/xray';
    final xray = File('${exeDir.path}/xray');
    final box = File('${exeDir.path}/sing-box');
    final script = File('$res/noise-tun.sh');
    if (!xray.existsSync() || !box.existsSync() || !script.existsSync()) {
      debugPrint('mac tun: runtime missing in ${exeDir.parent.path}');
      return null;
    }
    return _MacSingBoxTun(
      assetDir: res,
      xrayPath: xray.absolute.path,
      boxPath: box.absolute.path,
      scriptPath: script.absolute.path,
    );
  } catch (e) {
    debugPrint('mac tun unavailable: $e');
    return null;
  }
}

class _MacSingBoxTun implements WindowsTunEngine {
  _MacSingBoxTun({required this.assetDir, required this.xrayPath, required this.boxPath, required this.scriptPath});

  final String assetDir;
  final String xrayPath;

  /// sing-box and the helper script inside the app bundle (install sources).
  final String boxPath;
  final String scriptPath;

  final _status = StreamController<VpnStatusEvent>.broadcast();
  Process? _xray;
  Process? _runner;
  bool _stopping = false;
  DateTime? _since;
  HttpClient? _api;
  StreamSubscription<String>? _traffic;
  Timer? _tick;
  int _up = 0, _down = 0, _upSpeed = 0, _downSpeed = 0;

  /// The TUN address in [WindowsTunConfig.singBox]; the helper waits for the
  /// same address and uses .2 as the system DNS.
  static const _tunAddress = '172.19.0.1';

  /// The root helper (see noise-tun.sh). No spaces: it is named in sudoers.
  static const _helperDir = '/Library/PrivilegedHelperTools/noisevpn';
  static const _helperBox = '$_helperDir/sing-box';
  static const _helperScript = '$_helperDir/noise-tun.sh';
  static const _helperRun = '$_helperDir/run';
  static const _sudoers = '/etc/sudoers.d/noisevpn';

  static const _prompt = 'Noise VPN needs your password once to install its VPN (TUN) helper. '
      'After that, connecting does not ask again.';

  @override
  Stream<VpnStatusEvent> get status => _status.stream;

  @override
  bool get isActive => _runner != null && _xray != null && !_stopping;

  String get _base {
    final home = Platform.environment['HOME'] ?? Directory.systemTemp.path;
    return '$home/Library/Application Support/NoiseVPN';
  }

  String get _work => '$_base/tun';
  String get _stage => '$_base/runtime';
  File get _stopFile => File('$_work/run');
  File get _xrayPidFile => File('$_work/xray.pid');
  File get _boxPidFile => File('$_helperRun/box.pid');
  File get _boxLog => File('$_helperRun/sing-box.log');
  File get _savedDns => File('$_helperRun/dns.saved');

  static String _secret(int bytes) {
    final r = Random.secure();
    return List.generate(bytes, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }

  static Future<int> _freePort() async {
    final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = s.port;
    await s.close();
    return port;
  }

  /// Single-quoted for /bin/sh.
  static String _sh(String v) => "'${v.replaceAll("'", r"'\''")}'";

  /// Escaped for an AppleScript string literal.
  static String _as(String v) => v.replaceAll(r'\', r'\\').replaceAll('"', r'\"');

  /// Runs [command] as root after the system administrator prompt.
  static Future<void> _asAdmin(String command) async {
    final script = 'do shell script "${_as(command)}" with prompt "${_as(_prompt)}" with administrator privileges';
    final r = await Process.run('/usr/bin/osascript', ['-e', script]);
    if (r.exitCode == 0) return;
    final err = '${r.stderr}'.trim();
    // -128: the user pressed Cancel.
    if (err.contains('-128')) throw const VpnEngineException(VpnEngineError.permissionDenied, 'admin prompt cancelled');
    throw VpnEngineException(VpnEngineError.other, 'admin: $err');
  }

  static Future<bool> _ok(String exe, List<String> args) async {
    try {
      return (await Process.run(exe, args)).exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  /// The installed helper matches this app's copy and sudo lets it run
  /// without a password.
  Future<bool> _helperReady() async {
    if (!await File(_helperBox).exists() || !await File(_helperScript).exists()) return false;
    if (!await _ok('/usr/bin/cmp', ['-s', boxPath, _helperBox])) return false;
    if (!await _ok('/usr/bin/cmp', ['-s', scriptPath, _helperScript])) return false;
    return _ok('/usr/bin/sudo', ['-n', _helperScript, 'check']);
  }

  /// Installs (or updates) the root helper: one administrator prompt.
  Future<void> _ensureHelper() async {
    if (await _helperReady()) return;
    _log('installing the TUN helper');

    var user = Platform.environment['USER'] ?? '';
    if (user.isEmpty) user = '${(await Process.run('/usr/bin/id', ['-un'])).stdout}'.trim();
    if (!RegExp(r'^[A-Za-z0-9._-]+$').hasMatch(user)) {
      throw VpnEngineException(VpnEngineError.other, 'unexpected user name: $user');
    }

    // Copies outside the app bundle: root can't read ~/Documents.
    final stage = Directory(_stage);
    await stage.create(recursive: true);
    await File(boxPath).copy('${stage.path}/sing-box');
    await File(scriptPath).copy('${stage.path}/noise-tun.sh');

    final rule = '$user ALL=(root) NOPASSWD: $_helperScript';
    final cmd = [
      '/bin/mkdir -p ${_sh(_helperDir)} /etc/sudoers.d',
      '/usr/sbin/chown root:wheel ${_sh(_helperDir)}',
      '/bin/chmod 755 ${_sh(_helperDir)}',
      '/usr/bin/install -m 755 -o root -g wheel ${_sh('${stage.path}/sing-box')} ${_sh(_helperBox)}',
      '/usr/bin/install -m 755 -o root -g wheel ${_sh('${stage.path}/noise-tun.sh')} ${_sh(_helperScript)}',
      r'T=$(/usr/bin/mktemp /tmp/noisevpn.XXXXXX)',
      '/bin/echo ${_sh(rule)} > "\$T"',
      '/usr/sbin/visudo -cf "\$T"',
      '/usr/bin/install -m 440 -o root -g wheel "\$T" ${_sh(_sudoers)}',
    ].join(' && ');
    // Also removes the earlier per-connect install, if any.
    await _asAdmin('$cmd; R=\$?; /bin/rm -f "\$T"; /bin/rm -rf ${_sh('/Library/Application Support/NoiseVPN')}; exit \$R');

    try {
      await stage.delete(recursive: true);
    } catch (_) {}
    if (!await _helperReady()) {
      throw const VpnEngineException(VpnEngineError.other, 'TUN helper installed but sudo still asks for a password');
    }
    _log('TUN helper installed');
  }

  static List<String> _drain(Process p, String name, [void Function(String line)? onLine]) {
    final tail = <String>[];
    void add(String line) {
      if (line.trim().isEmpty) return;
      tail.add('$name: $line');
      if (tail.length > 20) tail.removeAt(0);
      onLine?.call(line);
    }

    p.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen(add, onError: (_) {});
    p.stderr.transform(utf8.decoder).transform(const LineSplitter()).listen(add, onError: (_) {});
    return tail;
  }

  static Future<bool> _waitPort(int port, Process p, Duration limit) async {
    final end = DateTime.now().add(limit);
    var exited = false;
    unawaited(p.exitCode.then((_) => exited = true));
    while (DateTime.now().isBefore(end) && !exited) {
      try {
        final s = await Socket.connect(InternetAddress.loopbackIPv4, port, timeout: const Duration(milliseconds: 300));
        // A reset after the probe would otherwise surface as an unhandled
        // SocketException.
        unawaited(s.done.then((_) {}, onError: (_) {}));
        s.destroy();
        return true;
      } catch (_) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
    return false;
  }

  static Future<bool> _tunUp() async {
    try {
      final list = await NetworkInterface.list(includeLinkLocal: false, type: InternetAddressType.IPv4);
      return list.any((i) => i.addresses.any((a) => a.address == _tunAddress));
    } catch (_) {
      return false;
    }
  }

  /// The interface of the default route before connecting (en0, en1…).
  static Future<String?> _defaultInterface() async {
    try {
      final r = await Process.run('/sbin/route', ['-n', 'get', 'default']);
      final m = RegExp(r'interface:\s*(\S+)').firstMatch('${r.stdout}');
      final name = m?.group(1);
      if (name == null || name.startsWith('utun')) return null;
      return name;
    } catch (_) {
      return null;
    }
  }

  /// The system's DNS server before connecting (from /etc/resolv.conf),
  /// used for the proxy servers' own names. Falls back to 1.1.1.1.
  static Future<String> _systemDns() async {
    try {
      for (final line in await File('/etc/resolv.conf').readAsLines()) {
        final m = RegExp(r'^\s*nameserver\s+(\d{1,3}(?:\.\d{1,3}){3})\s*$').firstMatch(line);
        final ip = m?.group(1);
        // 172.19.0.x is our own tunnel DNS (left over from a crashed session).
        if (ip != null && !ip.startsWith('172.19.0.') && !ip.startsWith('127.')) return ip;
      }
    } catch (_) {}
    return '1.1.1.1';
  }

  Future<String> _boxLogTail([int lines = 30]) async {
    try {
      final all = await _boxLog.readAsLines();
      return all.skip(max(0, all.length - lines)).map((l) => 'sing-box: $l').join('\n');
    } catch (_) {
      return '';
    }
  }

  @override
  Future<void> start({
    required String config,
    required List<String> bypassSubnets,
    String? dnsServer,
    SplitMode splitMode = SplitMode.off,
    List<String> splitApps = const [],
  }) async {
    await stop();
    _stopping = false;
    final work = Directory(_work);
    await work.create(recursive: true);

    final socksPort = await _freePort();
    final apiPort = await _freePort();
    final user = _secret(8), pass = _secret(16), apiSecret = _secret(16);
    final iface = await _defaultInterface();
    final localDns = await _systemDns();
    _log('network: interface ${iface ?? '?'}, DNS $localDns');

    final String xrayJson;
    try {
      xrayJson = WindowsTunConfig.xray(config, port: socksPort, user: user, pass: pass, bindInterface: iface);
    } catch (e) {
      throw VpnEngineException(VpnEngineError.config, 'xray config: $e');
    }
    final boxJson = WindowsTunConfig.singBox(
      socksPort: socksPort,
      user: user,
      pass: pass,
      xrayPath: xrayPath,
      singBoxPath: _helperBox,
      apiPort: apiPort,
      apiSecret: apiSecret,
      serverHosts: WindowsTunConfig.serverHosts(config),
      bypassSubnets: bypassSubnets,
      dnsServer: dnsServer,
      interfaceName: null,
      excludeBypassRoutes: false,
      localDns: localDns,
      logLevel: 'info',
    );
    final xrayFile = File('${work.path}/xray-${_secret(6)}.json');
    final boxFile = File('${work.path}/box-${_secret(6)}.json');
    await xrayFile.writeAsString(xrayJson, flush: true);
    await boxFile.writeAsString(boxJson, flush: true);
    // Credentials inside: owner only.
    await Process.run('/bin/chmod', ['600', xrayFile.path, boxFile.path]);

    Future<void> deleteConfigs() async {
      for (final f in [xrayFile, boxFile]) {
        try {
          await f.delete();
        } catch (_) {}
      }
    }

    Future<Never> fail(VpnEngineError error, String what, List<String> tail) async {
      final detail = '$what\n${tail.join('\n')}\n${await _boxLogTail()}';
      _log(detail);
      debugPrint('mac tun failed: $detail');
      await _killAll();
      await deleteConfigs();
      throw VpnEngineException(error, what);
    }

    // 1. Xray, as the user.
    final xray = await Process.start(
      xrayPath,
      ['run', '-c', xrayFile.path],
      workingDirectory: assetDir,
      environment: {'XRAY_LOCATION_ASSET': assetDir},
    );
    _xray = xray;
    final xrayTail = _drain(xray, 'xray');
    if (!await _waitPort(socksPort, xray, const Duration(seconds: 10))) {
      await fail(VpnEngineError.config, 'Xray did not start', xrayTail);
    }
    try {
      await _xrayPidFile.writeAsString('${xray.pid}', flush: true);
    } catch (_) {}

    // 2. The root helper (installed once; no password after that).
    try {
      await _ensureHelper();
    } on VpnEngineException catch (e) {
      await fail(e.error, e.detail ?? 'TUN helper', xrayTail);
    } catch (e) {
      await fail(VpnEngineError.other, 'TUN helper: $e', xrayTail);
    }

    // 3. sing-box through the helper. It runs until the stop file is gone,
    //    this app exits, or sing-box exits.
    try {
      await _stopFile.writeAsString('${DateTime.now()}', flush: true);
    } catch (_) {}
    final runner = await Process.start('/usr/bin/sudo', ['-n', _helperScript, 'run', boxFile.path, _stopFile.path, '$pid']);
    _runner = runner;
    final runnerTail = _drain(runner, 'runner', (l) => _log('runner: $l'));
    var runnerExited = false;
    unawaited(runner.exitCode.then((_) => runnerExited = true));

    var up = false;
    final end = DateTime.now().add(const Duration(seconds: 20));
    while (DateTime.now().isBefore(end) && !runnerExited) {
      if (await _tunUp()) {
        up = true;
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }
    if (!up) await fail(VpnEngineError.other, 'sing-box TUN did not come up', [...xrayTail, ...runnerTail]);

    // Both have read their configs (they hold credentials).
    await deleteConfigs();

    _since = DateTime.now();
    _up = _down = _upSpeed = _downSpeed = 0;
    _watch(xray, 'xray', xrayTail);
    _watch(runner, 'helper', runnerTail);
    _listenTraffic(apiPort, apiSecret);
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => _emit(VpnPhase.connected));
    _emit(VpnPhase.connected);
    _log('macOS TUN up (sing-box + Xray)');
    unawaited(_probe(runner));
  }

  /// Checks that traffic really flows through the tunnel and, when it
  /// doesn't, prints what's needed to see why.
  Future<void> _probe(Process runner) async {
    await Future<void>.delayed(const Duration(seconds: 2));
    if (!identical(_runner, runner) || _stopping) return;
    final ms = await connectedDelay(AppConfig.pingUrl);
    Future<String> run(String exe, List<String> args) async {
      try {
        final r = await Process.run(exe, args);
        return '${r.stdout}${r.stderr}'.trim();
      } catch (e) {
        return '$e';
      }
    }

    final route = await run('/sbin/route', ['-n', 'get', '1.1.1.1']);
    final via = RegExp(r'interface:\s*(\S+)').firstMatch(route)?.group(1) ?? '?';
    if (ms != null) {
      _log('probe ok: ${ms}ms through the tunnel (1.1.1.1 via $via)');
      debugPrint('mac tun probe ok: ${ms}ms (1.1.1.1 via $via)');
      return;
    }
    final dns = await run('/usr/sbin/scutil', ['--dns']);
    final routes = await run('/usr/sbin/netstat', ['-rn', '-f', 'inet']);
    final report = [
      'PROBE FAILED: ${AppConfig.pingUrl} did not answer through the tunnel',
      '-- route to 1.1.1.1: via $via',
      '-- scutil --dns (first lines):',
      ...dns.split('\n').take(25),
      '-- netstat -rn -f inet (first lines):',
      ...routes.split('\n').take(25),
      '-- sing-box log:',
      await _boxLogTail(40),
    ].join('\n');
    _log(report);
    for (final line in report.split('\n')) {
      debugPrint('mac tun: $line');
    }
  }

  void _watch(Process p, String name, List<String> tail) {
    p.exitCode.then((code) async {
      if (_stopping || (!identical(p, _xray) && !identical(p, _runner))) return;
      _log('$name exited ($code)\n${tail.join('\n')}\n${await _boxLogTail()}');
      await _teardown();
    });
  }

  void _listenTraffic(int port, String secret) {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    _api = client;
    () async {
      for (var attempt = 0; attempt < 30 && identical(_api, client); attempt++) {
        try {
          final req = await client.getUrl(Uri.parse('http://127.0.0.1:$port/traffic'));
          req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $secret');
          final res = await req.close();
          if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
          final done = Completer<void>();
          _traffic = res.transform(utf8.decoder).transform(const LineSplitter()).listen(
            (line) {
              try {
                final j = jsonDecode(line) as Map<String, dynamic>;
                _upSpeed = (j['up'] as num?)?.toInt() ?? 0;
                _downSpeed = (j['down'] as num?)?.toInt() ?? 0;
                _up += _upSpeed;
                _down += _downSpeed;
              } catch (_) {}
            },
            onDone: done.complete,
            onError: (_) => done.complete(),
          );
          await done.future;
        } catch (_) {
          await Future<void>.delayed(const Duration(seconds: 1));
        }
      }
    }();
  }

  void _emit(VpnPhase phase) {
    if (_status.isClosed) return;
    final since = _since;
    _status.add(VpnStatusEvent(
      phase: phase,
      duration: since == null || phase != VpnPhase.connected ? 0 : DateTime.now().difference(since).inSeconds,
      uploadSpeed: phase == VpnPhase.connected ? _upSpeed : 0,
      downloadSpeed: phase == VpnPhase.connected ? _downSpeed : 0,
      upload: _up,
      download: _down,
    ));
  }

  Future<void> _killAll() async {
    _tick?.cancel();
    _tick = null;
    // Never wait on the traffic stream: cancelling a long-lived HTTP
    // response can take forever, and Disconnect must not hang on it.
    final traffic = _traffic;
    _traffic = null;
    if (traffic != null) unawaited(traffic.cancel().catchError((_) {}));
    _api?.close(force: true);
    _api = null;

    final runner = _runner;
    final xray = _xray;
    _runner = null;
    _xray = null;
    final watch = Stopwatch()..start();
    // Removing the stop file makes the helper stop sing-box and restore the
    // DNS (it checks twice a second). Xray stops at the same time.
    try {
      if (await _stopFile.exists()) await _stopFile.delete();
    } catch (e) {
      debugPrint('mac tun: could not remove the stop file: $e');
    }
    xray?.kill();
    await Future.wait<int>([
      if (runner != null) runner.exitCode.timeout(const Duration(seconds: 8), onTimeout: () => -1),
      if (xray != null)
        xray.exitCode.timeout(const Duration(seconds: 3), onTimeout: () {
          xray.kill(ProcessSignal.sigkill);
          return -1;
        }),
    ]);
    if (runner != null || xray != null) {
      debugPrint('mac tun: stopped in ${watch.elapsedMilliseconds}ms');
      _log('stopped in ${watch.elapsedMilliseconds}ms');
    }
    try {
      if (await _xrayPidFile.exists()) await _xrayPidFile.delete();
    } catch (_) {}
  }

  Future<void> _teardown() async {
    final wasActive = _runner != null || _xray != null;
    await _killAll();
    _since = null;
    if (wasActive) _emit(VpnPhase.disconnected);
  }

  @override
  Future<void> stop() async {
    _stopping = true;
    try {
      await _teardown();
    } finally {
      _stopping = false;
    }
  }

  @override
  Future<int?> connectedDelay(String url) async {
    if (!isActive) return null;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final watch = Stopwatch()..start();
      final req = await client.getUrl(Uri.parse(url));
      final res = await req.close().timeout(const Duration(seconds: 10));
      await res.drain<void>();
      watch.stop();
      return res.statusCode < 500 ? watch.elapsedMilliseconds : null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<void> cleanupStale() async {
    try {
      // An earlier app run that crashed: its helper stops by itself once
      // that app process is gone; removing the stop file makes sure.
      if (await _stopFile.exists()) await _stopFile.delete();

      if (await _xrayPidFile.exists()) {
        final pid = int.tryParse((await _xrayPidFile.readAsString()).trim());
        if (pid != null) {
          // Only our own executable: a reused PID may belong to anything.
          final r = await Process.run('/bin/ps', ['-p', '$pid', '-o', 'comm=']);
          if ('${r.stdout}'.trim() == xrayPath) Process.killPid(pid);
        }
        await _xrayPidFile.delete();
      }

      // The helper restores DNS on its way out. If the Mac lost power while
      // connected, nothing did: the system DNS still points at the tunnel.
      await Future<void>.delayed(const Duration(seconds: 3));
      if (_runner == null && await _savedDns.exists() && !await _boxPidFile.exists()) {
        _log('restoring DNS left by an earlier session');
        await _ok('/usr/bin/sudo', ['-n', _helperScript, 'restore']);
      }
    } catch (e) {
      debugPrint('stale mac tun cleanup: $e');
    }
  }

  final _logLines = <String>[];

  void _log(String text) {
    final stamp = DateTime.now().toIso8601String().substring(11, 23);
    for (final line in text.split('\n')) {
      if (line.trim().isEmpty) continue;
      _logLines.add('$stamp $line');
    }
    while (_logLines.length > 300) {
      _logLines.removeAt(0);
    }
  }

  @override
  String get log => _logLines.join('\n');
}
