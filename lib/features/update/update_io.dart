import 'update_io_stub.dart' if (dart.library.io) 'update_io_native.dart' as impl;

/// File side of updating (Windows installs in place; elsewhere a browser
/// downloads the file). Stubbed where there is no file system.
abstract final class UpdateIo {
  /// Folder for downloaded installers, or null.
  static Future<String?> downloadDir() => impl.downloadDir();

  /// Downloads [url] to [path], reporting (received, total). total is 0
  /// when the server doesn't say. Throws on failure.
  static Future<void> download(String url, String path, void Function(int received, int total) onProgress) =>
      impl.download(url, path, onProgress);

  static Future<int?> fileSize(String path) => impl.fileSize(path);

  /// Lower-case hex SHA-256 of [path], or null when it can't be computed.
  static Future<String?> sha256(String path) => impl.sha256(path);

  /// The file starts like a Windows executable ("MZ").
  static Future<bool> looksLikeExe(String path) => impl.looksLikeExe(path);

  /// Starts the Inno Setup installer detached: silent, closes this app,
  /// opens it again when done (`/RELAUNCH=1`, see windows/installer).
  static Future<void> runInstaller(String path) => impl.runInstaller(path);
}
