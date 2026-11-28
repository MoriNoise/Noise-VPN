Future<String?> downloadDir() async => null;

Future<void> download(String url, String path, void Function(int received, int total) onProgress) =>
    throw UnsupportedError('no file system');

Future<int?> fileSize(String path) async => null;

Future<String?> sha256(String path) async => null;

Future<bool> looksLikeExe(String path) async => false;

Future<void> runInstaller(String path) => throw UnsupportedError('no installer here');
