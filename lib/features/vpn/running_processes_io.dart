import 'dart:convert';
import 'dart:io';

/// Windows' own background processes: never worth routing by hand.
const _system = {
  'system idle process',
  'system',
  'secure system',
  'registry',
  'memory compression',
  'smss.exe',
  'csrss.exe',
  'wininit.exe',
  'winlogon.exe',
  'services.exe',
  'lsass.exe',
  'lsaiso.exe',
  'svchost.exe',
  'fontdrvhost.exe',
  'dwm.exe',
  'conhost.exe',
  'sihost.exe',
  'taskhostw.exe',
  'ctfmon.exe',
  'runtimebroker.exe',
  'searchhost.exe',
  'searchindexer.exe',
  'searchprotocolhost.exe',
  'searchfilterhost.exe',
  'startmenuexperiencehost.exe',
  'shellexperiencehost.exe',
  'shellhost.exe',
  'textinputhost.exe',
  'dllhost.exe',
  'wmiprvse.exe',
  'spoolsv.exe',
  'audiodg.exe',
  'securityhealthservice.exe',
  'securityhealthsystray.exe',
  'msmpeng.exe',
  'nissrv.exe',
  'mpdefendercoreservice.exe',
  'smartscreen.exe',
  'sgrmbroker.exe',
  'wudfhost.exe',
  'unsecapp.exe',
  'applicationframehost.exe',
  'systemsettings.exe',
  'useroobebroker.exe',
  'lockapp.exe',
  'widgets.exe',
  'widgetservice.exe',
  'phoneexperiencehost.exe',
  'crossdeviceresume.exe',
  'backgroundtaskhost.exe',
  'compattelrunner.exe',
  'tasklist.exe',
  'cmd.exe',
  'xray.exe',
  'sing-box.exe',
};

Future<List<String>> runningProgramNames() async {
  if (!Platform.isWindows) return const [];
  final self = Platform.resolvedExecutable.split(RegExp(r'[\\/]')).last.toLowerCase();
  try {
    final r = await Process.run(
      'tasklist',
      ['/FO', 'CSV', '/NH'],
      stdoutEncoding: systemEncoding,
    ).timeout(const Duration(seconds: 8));
    if (r.exitCode != 0) return const [];
    final seen = <String>{};
    final names = <String>[];
    for (final line in const LineSplitter().convert('${r.stdout}')) {
      // "name.exe","1234","Console","1","12,345 K"
      final m = RegExp(r'^"([^"]+)"').firstMatch(line.trim());
      final name = m?.group(1)?.trim();
      if (name == null || name.isEmpty) continue;
      final key = name.toLowerCase();
      if (_system.contains(key) || key == self || !key.endsWith('.exe')) continue;
      if (seen.add(key)) names.add(name);
    }
    names.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return names;
  } catch (_) {
    return const [];
  }
}
