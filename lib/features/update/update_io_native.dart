import 'dart:io';

import 'package:http/http.dart' as http;

import '../../core/app_info.dart';

Future<String?> downloadDir() async {
  final base = Platform.environment['LOCALAPPDATA'] ?? Directory.systemTemp.path;
  final dir = Directory('$base${Platform.pathSeparator}NoiseVPN${Platform.pathSeparator}update');
  await dir.create(recursive: true);
  return dir.path;
}

Future<void> download(String url, String path, void Function(int received, int total) onProgress) async {
  final client = http.Client();
  final part = File('$path.part');
  IOSink? sink;
  try {
    final req = http.Request('GET', Uri.parse(url))
      ..headers['User-Agent'] = 'NoiseVPN/${AppInfo.version}'
      ..headers['Accept'] = 'application/octet-stream';
    final res = await client.send(req).timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
    final total = res.contentLength ?? 0;
    sink = part.openWrite();
    var received = 0;
    // A stalled connection fails instead of hanging forever.
    await for (final chunk in res.stream.timeout(const Duration(seconds: 45))) {
      sink.add(chunk);
      received += chunk.length;
      onProgress(received, total);
    }
    await sink.flush();
    await sink.close();
    sink = null;
    if (total > 0 && received != total) throw const HttpException('incomplete download');
    final target = File(path);
    if (await target.exists()) await target.delete();
    await part.rename(path);
  } finally {
    await sink?.close();
    client.close();
    try {
      if (await part.exists()) await part.delete();
    } catch (_) {}
  }
}

Future<int?> fileSize(String path) async {
  final f = File(path);
  return await f.exists() ? f.length() : null;
}

Future<String?> sha256(String path) async {
  if (!Platform.isWindows) return null;
  try {
    final r = await Process.run('certutil', ['-hashfile', path, 'SHA256']).timeout(const Duration(seconds: 60));
    if (r.exitCode != 0) return null;
    // Line 2 is the hash (older Windows puts spaces between the bytes).
    for (final line in '${r.stdout}'.split(RegExp(r'\r?\n'))) {
      final hex = line.replaceAll(' ', '').trim().toLowerCase();
      if (RegExp(r'^[0-9a-f]{64}$').hasMatch(hex)) return hex;
    }
  } catch (_) {}
  return null;
}

Future<bool> looksLikeExe(String path) async {
  try {
    final raf = await File(path).open();
    try {
      final head = await raf.read(2);
      return head.length == 2 && head[0] == 0x4D && head[1] == 0x5A;
    } finally {
      await raf.close();
    }
  } catch (_) {
    return false;
  }
}

Future<void> runInstaller(String path) async {
  await Process.start(
    path,
    ['/SILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/SP-', '/RELAUNCH=1'],
    mode: ProcessStartMode.detached,
  );
}
