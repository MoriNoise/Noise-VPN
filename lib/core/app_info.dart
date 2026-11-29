/// Change the client name and version in one place.
abstract final class AppInfo {
  static const name = 'Noise VPN';
  static const version = '1.0.0';

  /// CI build number (`--dart-define=APP_BUILD=<run number>`), the N of the
  /// `build-N` GitHub release this app came from. 0 for local builds.
  static const build = int.fromEnvironment('APP_BUILD');

  /// "1.0.0 (13)" for CI builds, "1.0.0" for local ones.
  static String get displayVersion => build > 0 ? '$version ($build)' : version;

  /// Where releases are published.
  static const githubRepo = 'MoriNoise/Noise-VPN';
  static const githubUrl = 'https://github.com/$githubRepo';
  static const releasesUrl = '$githubUrl/releases';
}
