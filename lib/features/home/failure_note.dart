import 'dart:ui' show AppExitType;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show ServicesBinding;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/strings.dart';
import '../../core/platform/elevation.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/app_type.dart';
import '../../core/widgets/app_toast.dart';
import '../vpn/vpn_controller.dart';
import '../vpn/vpn_settings.dart';

bool get _windows => !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

/// Why the last connect failed, compact enough to sit under the status
/// without pushing the connect button off the card, with a close button and
/// one-tap fixes where there is one.
class FailureNote extends ConsumerWidget {
  const FailureNote({super.key, required this.message, required this.failure});

  final String message;
  final VpnFailure failure;

  Future<void> _restartAsAdmin(BuildContext context) async {
    final s = S.of(context);
    if (await relaunchAsAdmin()) {
      // The elevated copy is starting; make room for it.
      await ServicesBinding.instance.exitApplication(AppExitType.required);
    } else if (context.mounted) {
      AppToast.show(context, s.adminDeclined, error: true);
    }
  }

  void _useProxy(WidgetRef ref, String disconnectLabel) {
    ref.read(vpnSettingsProvider.notifier).update((v) => v.copyWith(proxyOnly: true));
    ref.read(vpnControllerProvider.notifier)
      ..clearFailure()
      ..connect(disconnectLabel: disconnectLabel);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S.of(context);
    final t = context.tokens;
    final needsAdmin = failure == VpnFailure.needsAdmin && _windows;

    final actions = <Widget>[
      if (needsAdmin) ...[
        _Action(
          icon: Icons.admin_panel_settings_outlined,
          label: s.restartAsAdmin,
          primary: true,
          onTap: () => _restartAsAdmin(context),
        ),
        _Action(icon: Icons.lan_outlined, label: s.useProxyOnly, onTap: () => _useProxy(ref, s.disconnect)),
      ],
    ];

    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
        decoration: BoxDecoration(
          color: t.danger.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: t.danger.withValues(alpha: 0.30)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(Icons.error_outline_rounded, size: 16, color: t.danger),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Text(
                      message,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.caption.copyWith(color: t.textPrimary, fontWeight: FontWeight.w600, height: 1.35),
                    ),
                  ),
                ),
                SizedBox.square(
                  dimension: 26,
                  child: IconButton(
                    tooltip: s.dismiss,
                    padding: EdgeInsets.zero,
                    iconSize: 15,
                    onPressed: () => ref.read(vpnControllerProvider.notifier).clearFailure(),
                    icon: Icon(Icons.close_rounded, color: t.textMuted),
                  ),
                ),
              ],
            ),
            if (actions.isNotEmpty) ...[
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Wrap(spacing: 6, runSpacing: 6, children: actions),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Action extends StatelessWidget {
  const _Action({required this.icon, required this.label, required this.onTap, this.primary = false});

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final radius = BorderRadius.circular(999);
    return Material(
      color: primary ? t.accent : t.surfaceRaised,
      shape: RoundedRectangleBorder(borderRadius: radius, side: BorderSide(color: primary ? t.accent : t.border)),
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: primary ? t.onAccent : t.textPrimary),
              const SizedBox(width: 6),
              Text(
                label,
                style: AppType.caption.copyWith(
                  color: primary ? t.onAccent : t.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
