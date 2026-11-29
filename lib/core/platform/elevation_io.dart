import 'dart:io';

Future<bool> relaunchAsAdmin() async {
  if (!Platform.isWindows) return false;
  String quote(String v) => "'${v.replaceAll("'", "''")}'";
  final exe = Platform.resolvedExecutable;
  final dir = File(exe).parent.path;
  try {
    // Start-Process waits only for the UAC answer, not for the new app.
    final r = await Process.run('powershell', [
      '-NoProfile',
      '-NonInteractive',
      '-ExecutionPolicy',
      'Bypass',
      '-Command',
      'Start-Process -FilePath ${quote(exe)} -WorkingDirectory ${quote(dir)} -Verb RunAs',
    ]).timeout(const Duration(minutes: 2));
    return r.exitCode == 0;
  } catch (_) {
    return false;
  }
}
