/// Windows split tunnel ("gaming mode") for the fast sing-box TUN engine:
/// which programs use the VPN, matched by their executable. Pure Dart so the
/// config side can be tested.
enum SplitMode {
  /// Every program goes through the VPN.
  off,

  /// Only the listed programs go through the VPN; the rest of Windows
  /// connects directly and resolves names with the normal system DNS.
  only,

  /// Everything goes through the VPN except the listed programs.
  bypass,
}

/// A ready-made group of programs (and the domains they need resolved
/// through the VPN, because local DNS may answer them wrongly).
class SplitPreset {
  const SplitPreset({required this.id, required this.name, required this.processes, this.domains = const []});

  final String id;
  final String name;

  /// Executable names, or `folder\name.exe` for a name other programs share
  /// (Discord's updater is called Update.exe).
  final List<String> processes;
  final List<String> domains;
}

abstract final class SplitTunnel {
  static const presets = <SplitPreset>[
    SplitPreset(
      id: 'discord',
      name: 'Discord',
      processes: [
        'Discord.exe',
        'DiscordPTB.exe',
        'DiscordCanary.exe',
        r'Discord\Update.exe',
        r'DiscordPTB\Update.exe',
        r'DiscordCanary\Update.exe',
      ],
      domains: [
        'discord.com',
        'discord.gg',
        'discord.media',
        'discord.co',
        'discord.dev',
        'discord.new',
        'discord.gift',
        'discord.store',
        'discordapp.com',
        'discordapp.net',
        'discordcdn.com',
        'discordstatus.com',
        'dis.gd',
      ],
    ),
    SplitPreset(
      id: 'telegram',
      name: 'Telegram',
      processes: ['Telegram.exe'],
      domains: ['telegram.org', 'telegram.me', 't.me', 'telesco.pe', 'cdn-telegram.org', 'tdesktop.com'],
    ),
    SplitPreset(
      id: 'riot',
      name: 'Valorant / Riot',
      processes: [
        'RiotClientServices.exe',
        'Riot Client.exe',
        'RiotClientUx.exe',
        'RiotClientUxRender.exe',
        'VALORANT.exe',
        'VALORANT-Win64-Shipping.exe',
        'LeagueClient.exe',
        'LeagueClientUx.exe',
        'League of Legends.exe',
      ],
      domains: ['riotgames.com', 'riotcdn.net', 'playvalorant.com', 'leagueoflegends.com', 'pvp.net'],
    ),
    SplitPreset(
      id: 'steam',
      name: 'Steam',
      processes: ['steam.exe', 'steamwebhelper.exe', 'steamservice.exe'],
      domains: ['steampowered.com', 'steamcommunity.com', 'steamstatic.com', 'steamserver.net', 'steamcontent.com'],
    ),
    SplitPreset(
      id: 'spotify',
      name: 'Spotify',
      processes: ['Spotify.exe'],
      domains: ['spotify.com', 'scdn.co', 'spotifycdn.com', 'spotifycdn.net', 'spotilocal.com'],
    ),
  ];

  /// Cleans what the user typed: no quotes or spaces around it, `\` as the
  /// separator, `.exe` added when there is no extension. Null when empty or
  /// unusable.
  static String? normalize(String raw) {
    var v = raw.trim();
    if (v.length >= 2 && v.startsWith('"') && v.endsWith('"')) v = v.substring(1, v.length - 1).trim();
    v = v.replaceAll('/', r'\');
    // A full path (C:\Games\game.exe): the file name is what's matched.
    if (RegExp(r'^[A-Za-z]:\\').hasMatch(v)) v = v.split(r'\').last;
    while (v.startsWith(r'\')) {
      v = v.substring(1);
    }
    if (v.isEmpty || v.endsWith(r'\') || v.contains(RegExp(r'[<>:"|?*\x00-\x1f]'))) return null;
    final name = v.split(r'\').last;
    if (!name.contains('.')) v = '$v.exe';
    return v;
  }

  /// Same entry, compared without case (Windows file names).
  static bool same(String a, String b) => a.toLowerCase() == b.toLowerCase();

  static final _special = RegExp(r'[.^$*+?()[\]{}|\\]');

  /// sing-box `process_path_regex` for one entry: case-insensitive, matched
  /// at the end of the program's full path, on a folder boundary.
  static String processRegex(String entry) {
    final parts = entry.split(RegExp(r'[\\/]')).where((p) => p.isNotEmpty);
    final escaped = parts.map((p) => p.replaceAllMapped(_special, (m) => '\\${m[0]}')).join(r'[\\/]');
    return '(?i)(^|[\\\\/])$escaped\$';
  }

  /// Domains to resolve through the VPN for the selected programs.
  static List<String> domainsFor(Iterable<String> apps) {
    final selected = apps.map((a) => a.toLowerCase()).toSet();
    return {
      for (final p in presets)
        if (p.processes.any((x) => selected.contains(x.toLowerCase()))) ...p.domains,
    }.toList()
      ..sort();
  }

  /// Whether every program of [preset] is in [apps].
  static bool hasPreset(Iterable<String> apps, SplitPreset preset) {
    final selected = apps.map((a) => a.toLowerCase()).toSet();
    return preset.processes.every((x) => selected.contains(x.toLowerCase()));
  }
}
