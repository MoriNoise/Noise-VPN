import 'dart:async';
import 'dart:convert';
import 'dart:ui' show AppExitType;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show ServicesBinding;
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../../core/app_info.dart';
import '../../core/prefs.dart';
import '../vpn/vpn_backend.dart';
import '../vpn/vpn_controller.dart';
import 'update_io.dart';

/// Platforms with a build on the GitHub releases page.
enum UpdatePlatform { windows, android, macos }

UpdatePlatform? get _platform {
  if (kIsWeb) return null;
  return switch (defaultTargetPlatform) {
    TargetPlatform.windows => UpdatePlatform.windows,
    TargetPlatform.android => UpdatePlatform.android,
    TargetPlatform.macOS => UpdatePlatform.macos,
    _ => null,
  };
}

/// The release file for each platform, as the CI workflow names it.
String _assetName(UpdatePlatform p, int build) => switch (p) {
      UpdatePlatform.windows => 'noise_vpn_windows_setup_$build.exe',
      UpdatePlatform.android => 'noise_vpn_android_build_$build.apk',
      UpdatePlatform.macos => 'noise_vpn_mac_installer_$build.pkg',
    };

RegExp _assetPattern(UpdatePlatform p) => switch (p) {
      UpdatePlatform.windows => RegExp(r'^noise_vpn_windows_setup_\d+\.exe$'),
      UpdatePlatform.android => RegExp(r'^noise_vpn_android_build_\d+\.apk$'),
      UpdatePlatform.macos => RegExp(r'^noise_vpn_mac_installer_\d+\.pkg$'),
    };

@immutable
class ReleaseInfo {
  const ReleaseInfo({
    required this.build,
    required this.pageUrl,
    required this.assetName,
    required this.assetUrl,
    this.size,
    this.sha256,
    this.published,
  });

  /// N of the `build-N` tag.
  final int build;
  final String pageUrl;
  final String assetName;
  final String assetUrl;
  final int? size;

  /// From GitHub's asset digest, when it gives one.
  final String? sha256;
  final DateTime? published;
}

enum UpdateStage { idle, checking, upToDate, available, downloading, verifying, installing, failed }

enum UpdateError { network, notReady, corrupt, install }

@immutable
class UpdateState {
  const UpdateState({
    this.stage = UpdateStage.idle,
    this.release,
    this.progress,
    this.error,
    this.autoCheck = true,
    this.skippedBuild = 0,
  });

  final UpdateStage stage;

  /// Check by itself after launch and every few hours.
  final bool autoCheck;

  /// "Skip this version": no badge for this build or older.
  final int skippedBuild;

  /// The newest release with a file for this platform, once checked.
  final ReleaseInfo? release;

  /// 0..1 while downloading; null when the size isn't known.
  final double? progress;
  final UpdateError? error;

  /// A newer build than this one is out. Local builds (build 0) can't tell,
  /// so for them any release counts (they only see it on a manual check).
  bool get hasUpdate => release != null && release!.build > AppInfo.build;

  /// An update the user hasn't skipped: worth a badge.
  bool get shouldOffer => hasUpdate && release!.build > skippedBuild;

  bool get busy =>
      stage == UpdateStage.checking ||
      stage == UpdateStage.downloading ||
      stage == UpdateStage.verifying ||
      stage == UpdateStage.installing;

  UpdateState copyWith({
    UpdateStage? stage,
    ReleaseInfo? release,
    double? progress,
    UpdateError? error,
    bool? autoCheck,
    int? skippedBuild,
    bool clearRelease = false,
    bool clearProgress = false,
    bool clearError = false,
  }) {
    return UpdateState(
      stage: stage ?? this.stage,
      release: clearRelease ? null : (release ?? this.release),
      progress: clearProgress ? null : (progress ?? this.progress),
      error: clearError ? null : (error ?? this.error),
      autoCheck: autoCheck ?? this.autoCheck,
      skippedBuild: skippedBuild ?? this.skippedBuild,
    );
  }
}

/// Checks the GitHub releases of [AppInfo.githubRepo] for a newer build and
/// installs it: in place on Windows (download, verify, silent installer that
/// reopens the app), through the browser on Android and macOS.
class UpdateController extends Notifier<UpdateState> {
  static const _autoKey = 'update.auto';
  static const _skipKey = 'update.skip';
  static const _lastCheckKey = 'update.lastCheck';
  static const _notifiedKey = 'update.notified';

  /// Automatic checks: shortly after launch, then this often while open.
  static const _every = Duration(hours: 6);
  static const _firstDelay = Duration(seconds: 8);

  Timer? _timer;
  Timer? _first;
  AppLifecycleListener? _lifecycle;

  /// Whether this platform has releases at all.
  static bool get supported => _platform != null;

  /// Windows updates without leaving the app.
  static bool get installsInApp => _platform == UpdatePlatform.windows;

  @override
  UpdateState build() {
    _timer?.cancel();
    _first?.cancel();
    _lifecycle?.dispose();
    ref.onDispose(() {
      _timer?.cancel();
      _first?.cancel();
      _lifecycle?.dispose();
    });
    // Local builds don't know their own number, so they never nag.
    if (supported && AppInfo.build > 0) {
      _first = Timer(_firstDelay, () => _autoCheck());
      _timer = Timer.periodic(_every, (_) => _autoCheck());
      _lifecycle = AppLifecycleListener(onResume: _autoCheck);
    }
    final prefs = ref.read(sharedPreferencesProvider);
    return UpdateState(
      autoCheck: prefs.getBool(_autoKey) ?? true,
      skippedBuild: prefs.getInt(_skipKey) ?? 0,
    );
  }

  Future<void> setAutoCheck(bool value) async {
    state = state.copyWith(autoCheck: value);
    await ref.read(sharedPreferencesProvider).setBool(_autoKey, value);
    if (value) unawaited(_autoCheck());
  }

  /// True once per build: the phone layout shows the dialog by itself then.
  bool takeNotification() {
    final release = state.release;
    if (release == null || !state.shouldOffer) return false;
    final prefs = ref.read(sharedPreferencesProvider);
    if ((prefs.getInt(_notifiedKey) ?? 0) >= release.build) return false;
    prefs.setInt(_notifiedKey, release.build);
    return true;
  }

  Future<void> skip() async {
    final release = state.release;
    if (release == null) return;
    state = state.copyWith(skippedBuild: release.build);
    await ref.read(sharedPreferencesProvider).setInt(_skipKey, release.build);
  }

  Future<void> _autoCheck() async {
    if (!state.autoCheck || state.busy || AppInfo.build <= 0) return;
    final last = ref.read(sharedPreferencesProvider).getInt(_lastCheckKey);
    // Coming back to the app often shouldn't mean a request every time.
    if (last != null && DateTime.now().millisecondsSinceEpoch - last < const Duration(hours: 1).inMilliseconds) {
      return;
    }
    await check();
  }

  /// Looks for the newest release with a file for this platform.
  Future<void> check({bool manual = false}) async {
    final platform = _platform;
    if (platform == null || state.busy) return;
    state = state.copyWith(stage: UpdateStage.checking, clearError: true, clearProgress: true);
    final client = http.Client();
    (ReleaseInfo?, bool) result;
    try {
      result = await _fromApi(client, platform);
      // The API allows 60 requests an hour per IP, which a shared IP can use
      // up. The plain releases page has no such limit.
      if (!result.$2) result = await _fromPage(client, platform);
    } finally {
      client.close();
    }
    final (found, reached) = result;
    await ref.read(sharedPreferencesProvider).setInt(_lastCheckKey, DateTime.now().millisecondsSinceEpoch);

    if (!reached) {
      // A background check that fails says nothing; a manual one shows it.
      state = state.copyWith(stage: manual ? UpdateStage.failed : UpdateStage.idle, error: UpdateError.network);
      return;
    }
    state = state.copyWith(
      stage: found != null && found.build > AppInfo.build ? UpdateStage.available : UpdateStage.upToDate,
      release: found,
      clearRelease: found == null,
    );
  }

  Map<String, String> get _headers => {
        'User-Agent': 'NoiseVPN/${AppInfo.version}',
        'Accept': 'application/vnd.github+json',
      };

  static int? _buildOf(Object? tag) {
    if (tag is! String) return null;
    final m = RegExp(r'^build-(\d+)$').firstMatch(tag.trim());
    return m == null ? null : int.tryParse(m.group(1)!);
  }

  /// (newest release with this platform's file, whether GitHub answered).
  Future<(ReleaseInfo?, bool)> _fromApi(http.Client client, UpdatePlatform platform) async {
    try {
      final res = await client
          .get(Uri.parse('https://api.github.com/repos/${AppInfo.githubRepo}/releases?per_page=20'), headers: _headers)
          .timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) return (null, false);
      final list = jsonDecode(utf8.decode(res.bodyBytes));
      if (list is! List) return (null, false);
      final pattern = _assetPattern(platform);
      ReleaseInfo? best;
      for (final r in list) {
        if (r is! Map || r['draft'] == true || r['prerelease'] == true) continue;
        final build = _buildOf(r['tag_name']);
        if (build == null || (best != null && build <= best.build)) continue;
        for (final a in (r['assets'] as List? ?? const [])) {
          if (a is! Map || a['state'] != 'uploaded') continue;
          final name = a['name'];
          final url = a['browser_download_url'];
          if (name is! String || url is! String || !pattern.hasMatch(name)) continue;
          final digest = a['digest'];
          best = ReleaseInfo(
            build: build,
            pageUrl: r['html_url'] is String ? r['html_url'] as String : AppInfo.releasesUrl,
            assetName: name,
            assetUrl: url,
            size: a['size'] is int ? a['size'] as int : null,
            sha256: digest is String && digest.startsWith('sha256:') ? digest.substring(7).toLowerCase() : null,
            published: DateTime.tryParse('${r['published_at'] ?? ''}')?.toLocal(),
          );
          break;
        }
      }
      return (best, true);
    } catch (e) {
      debugPrint('update check (api) failed: $e');
      return (null, false);
    }
  }

  /// Fallback: /releases/latest redirects to the newest tag; the file name
  /// is known from the build number.
  Future<(ReleaseInfo?, bool)> _fromPage(http.Client client, UpdatePlatform platform) async {
    try {
      final req = http.Request('GET', Uri.parse('${AppInfo.releasesUrl}/latest'))
        ..followRedirects = false
        ..headers['User-Agent'] = 'NoiseVPN/${AppInfo.version}';
      final res = await client.send(req).timeout(const Duration(seconds: 15));
      await res.stream.drain<void>();
      final location = res.headers['location'];
      if (res.statusCode < 300 || res.statusCode >= 400 || location == null) return (null, res.statusCode == 404);
      final build = _buildOf(Uri.parse(location).pathSegments.last);
      if (build == null) return (null, true);
      final name = _assetName(platform, build);
      final url = '${AppInfo.releasesUrl}/download/build-$build/$name';
      // The newest release may still be building: only offer a file that exists.
      final head = await client.head(Uri.parse(url), headers: {'User-Agent': 'NoiseVPN/${AppInfo.version}'}).timeout(
            const Duration(seconds: 15),
          );
      if (head.statusCode != 200) return (null, true);
      return (
        ReleaseInfo(
          build: build,
          pageUrl: '${AppInfo.releasesUrl}/tag/build-$build',
          assetName: name,
          assetUrl: url,
          size: int.tryParse(head.headers['content-length'] ?? ''),
        ),
        true,
      );
    } catch (e) {
      debugPrint('update check (page) failed: $e');
      return (null, false);
    }
  }

  /// Windows: download, verify, close the VPN and run the installer, which
  /// closes this app and opens the new one. Elsewhere: the browser gets the
  /// file.
  Future<void> install() async {
    final release = state.release;
    if (release == null || state.busy) return;
    if (!installsInApp) {
      await openUrl(release.assetUrl);
      return;
    }

    final dir = await UpdateIo.downloadDir();
    if (dir == null) {
      await openUrl(release.assetUrl);
      return;
    }
    final path = '$dir\\${release.assetName}';

    try {
      // A finished earlier download is reused when it still checks out.
      if (!await _verified(path, release)) {
        state = state.copyWith(stage: UpdateStage.downloading, progress: 0, clearError: true);
        await UpdateIo.download(release.assetUrl, path, (received, total) {
          final size = total > 0 ? total : (release.size ?? 0);
          state = state.copyWith(progress: size > 0 ? (received / size).clamp(0.0, 1.0) : null, clearProgress: size <= 0);
        });
        state = state.copyWith(stage: UpdateStage.verifying, clearProgress: true);
        if (!await _verified(path, release)) {
          state = state.copyWith(stage: UpdateStage.failed, error: UpdateError.corrupt);
          return;
        }
      }
    } catch (e) {
      debugPrint('update download failed: $e');
      state = state.copyWith(stage: UpdateStage.failed, error: UpdateError.network, clearProgress: true);
      return;
    }

    state = state.copyWith(stage: UpdateStage.installing, clearProgress: true);
    try {
      // Stop the VPN cleanly first: the installer replaces xray.exe and
      // sing-box.exe, and a killed session can leave the firewall barrier.
      final vpn = ref.read(vpnControllerProvider.notifier);
      if (ref.read(vpnControllerProvider).phase != VpnPhase.disconnected) {
        await vpn.disconnect();
        for (var i = 0; i < 40 && ref.read(vpnControllerProvider).phase != VpnPhase.disconnected; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
      }
      await UpdateIo.runInstaller(path);
      // Give the installer a moment to start, then make room for it.
      await Future<void>.delayed(const Duration(milliseconds: 800));
      await ServicesBinding.instance.exitApplication(AppExitType.required);
    } catch (e) {
      debugPrint('update install failed: $e');
      state = state.copyWith(stage: UpdateStage.failed, error: UpdateError.install);
    }
  }

  Future<bool> _verified(String path, ReleaseInfo release) async {
    final size = await UpdateIo.fileSize(path);
    if (size == null || size < 1024 * 1024) return false;
    if (release.size != null && size != release.size) return false;
    if (!await UpdateIo.looksLikeExe(path)) return false;
    final expected = release.sha256;
    if (expected == null) return true;
    return await UpdateIo.sha256(path) == expected;
  }

  /// Opens a link in the system browser.
  Future<void> openUrl(String url) async {
    try {
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (e) {
      debugPrint('open $url failed: $e');
    }
  }

  void dismissError() {
    if (state.stage == UpdateStage.failed) {
      state = state.copyWith(stage: state.hasUpdate ? UpdateStage.available : UpdateStage.idle, clearError: true);
    }
  }
}

final updateControllerProvider = NotifierProvider<UpdateController, UpdateState>(UpdateController.new);
