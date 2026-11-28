import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/strings.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/app_type.dart';
import '../settings/split_tunnel_sheet.dart';
import '../vpn/vpn_backend.dart';
import '../vpn/vpn_controller.dart';
import '../vpn/vpn_settings.dart';

bool get _windows => !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

/// Home's connection mode: VPN (TUN) or proxy only, switched in place. In
/// proxy mode it shows the local address to copy; in VPN mode on Windows,
/// the split tunnel (gaming) setting. Switching while connected reconnects.
class ModeBar extends ConsumerWidget {
  const ModeBar({super.key, this.center = false});

  /// Centred (vertical hero) instead of start-aligned.
  final bool center;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S.of(context);
    final settings = ref.watch(vpnSettingsProvider);
    final phase = ref.watch(vpnControllerProvider.select((v) => v.phase));
    final supported = ref.watch(vpnBackendProvider).isSupported;
    // Mid-connect or mid-disconnect, a switch would race the engine.
    final busy = phase == VpnPhase.connecting || phase == VpnPhase.disconnecting;

    void setMode(bool proxy) {
      if (settings.proxyOnly == proxy) return;
      ref.read(vpnSettingsProvider.notifier).update((v) => v.copyWith(proxyOnly: proxy));
      if (ref.read(vpnControllerProvider).isActive) {
        ref.read(vpnControllerProvider.notifier).restart(disconnectLabel: s.disconnect);
      }
    }

    final address = '127.0.0.1:${settings.socksPort}';
    final Widget? info;
    if (settings.proxyOnly) {
      info = _Chip(
        icon: Icons.lan_outlined,
        label: '${s.proxyAddress}  SOCKS5 $address',
        trailing: Icons.copy_rounded,
        tooltip: s.copy,
        onTap: () async {
          await Clipboard.setData(ClipboardData(text: address));
          if (!context.mounted) return;
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(SnackBar(content: Text('${s.copied}: $address')));
        },
      );
    } else if (_windows) {
      final mode = settings.effectiveSplitMode;
      final count = settings.splitApps.length;
      final strict = settings.windowsStrictTun && mode != SplitMode.off;
      info = _Chip(
        icon: Icons.sports_esports_outlined,
        label: s.splitSummary(
          switch (mode) {
            SplitMode.off => SplitSummary.off,
            SplitMode.only => SplitSummary.only,
            SplitMode.bypass => SplitSummary.bypass,
          },
          count,
        ),
        highlight: mode != SplitMode.off && !strict,
        warning: strict,
        trailing: Icons.chevron_right_rounded,
        tooltip: strict ? s.splitNeedsFast : s.splitTunnel,
        onTap: () => showSplitTunnelSheet(context),
      );
    } else {
      info = null;
    }

    return Wrap(
      alignment: center ? WrapAlignment.center : WrapAlignment.start,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 8,
      children: [
        Tooltip(
          message: s.modeSwitchHint,
          waitDuration: const Duration(milliseconds: 900),
          child: _ModeSwitch(
            proxy: settings.proxyOnly,
            enabled: supported && !busy,
            tunLabel: s.modeTun,
            proxyLabel: s.modeProxy,
            onChanged: setMode,
          ),
        ),
        if (info != null) info,
      ],
    );
  }
}

/// Two-option pill like the language toggle.
class _ModeSwitch extends StatelessWidget {
  const _ModeSwitch({
    required this.proxy,
    required this.enabled,
    required this.tunLabel,
    required this.proxyLabel,
    required this.onChanged,
  });

  final bool proxy;
  final bool enabled;
  final String tunLabel;
  final String proxyLabel;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    Widget pill(bool value, IconData icon, String label) {
      final selected = value == proxy;
      final radius = BorderRadius.circular(999);
      return Semantics(
        button: true,
        selected: selected,
        child: InkWell(
          borderRadius: radius,
          onTap: enabled && !selected ? () => onChanged(value) : null,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            alignment: Alignment.center,
            decoration: BoxDecoration(color: selected ? t.accent : Colors.transparent, borderRadius: radius),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 15, color: selected ? t.onAccent : t.textMuted),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: AppType.label.copyWith(
                    color: selected ? t.onAccent : t.textMuted,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Opacity(
      opacity: enabled ? 1 : 0.6,
      child: Container(
        height: 38,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: t.surfaceRaised,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: t.glassEnabled ? t.borderSoft : t.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            pill(false, Icons.shield_outlined, tunLabel),
            pill(true, Icons.lan_outlined, proxyLabel),
          ],
        ),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({
    required this.icon,
    required this.label,
    required this.onTap,
    this.trailing,
    this.tooltip,
    this.highlight = false,
    this.warning = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final IconData? trailing;
  final String? tooltip;
  final bool highlight;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final color = warning ? t.warning : (highlight ? t.accent : t.textMuted);
    final radius = BorderRadius.circular(999);
    final chip = Material(
      color: highlight ? t.accentFaint : (warning ? t.warningSoft : t.surfaceRaised),
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(
          color: highlight ? t.accentBorder : (warning ? t.warning.withValues(alpha: 0.4) : t.border),
        ),
      ),
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        child: Container(
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.label.copyWith(color: t.textPrimary, fontWeight: FontWeight.w600),
                ),
              ),
              if (trailing != null) ...[
                const SizedBox(width: 6),
                Icon(trailing, size: 16, color: t.textMuted),
              ],
            ],
          ),
        ),
      ),
    );
    final message = tooltip;
    return message == null ? chip : Tooltip(message: message, child: chip);
  }
}
