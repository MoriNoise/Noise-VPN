import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_info.dart';
import '../../core/format.dart';
import '../../core/l10n/strings.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/app_type.dart';
import '../../core/widgets/app_card.dart';
import '../settings/settings_widgets.dart';
import 'update_controller.dart';

String _date(DateTime d) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.year}/${two(d.month)}/${two(d.day)}';
}

String? _errorText(S s, UpdateError? e) => switch (e) {
      UpdateError.network => s.updateErrNetwork,
      UpdateError.notReady => s.updateNoRelease,
      UpdateError.corrupt => s.updateErrCorrupt,
      UpdateError.install => s.updateErrInstall,
      null => null,
    };

/// The release, what installing does, progress and the buttons.
Future<void> showUpdateDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (_) => const _UpdateDialog(),
  );
}

class _UpdateDialog extends ConsumerWidget {
  const _UpdateDialog();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S.of(context);
    final t = context.tokens;
    final u = ref.watch(updateControllerProvider);
    final controller = ref.read(updateControllerProvider.notifier);
    final release = u.release;
    final busy = u.busy;
    final error = u.stage == UpdateStage.failed ? _errorText(s, u.error) : null;

    final details = <String>[
      if (release != null) s.updateBuild(release.build),
      if (release?.published != null) s.n(_date(release!.published!)),
      if (release?.size != null) s.n(Fmt.bytes(release!.size!)),
    ];

    final String? progressText = switch (u.stage) {
      UpdateStage.downloading => s.updateDownloading(u.progress == null ? null : (u.progress! * 100).round()),
      UpdateStage.verifying => s.updateVerifying,
      UpdateStage.installing => s.updateInstalling,
      _ => null,
    };

    return AlertDialog(
      backgroundColor: t.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: BorderSide(color: t.border)),
      title: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(color: t.accentSoft, borderRadius: BorderRadius.circular(10)),
            child: Icon(Icons.system_update_alt_rounded, size: 19, color: t.accent),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              release == null ? s.updateTitle : s.updateAvailableTitle,
              style: AppType.title.copyWith(color: t.textPrimary),
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (details.isNotEmpty)
              Text(
                details.join('  ·  '),
                style: AppType.label.copyWith(color: t.textPrimary, fontWeight: FontWeight.w700),
              ),
            const SizedBox(height: 4),
            Text(s.updateCurrent(AppInfo.displayVersion), style: AppType.caption.copyWith(color: t.textMuted)),
            const SizedBox(height: 14),
            Text(
              UpdateController.installsInApp ? s.updateWindowsNote : s.updateBrowserNote,
              style: AppType.body.copyWith(color: t.textSecondary),
            ),
            if (AppInfo.build <= 0) ...[
              const SizedBox(height: 10),
              NoticeBanner(message: s.updateDevNote, icon: Icons.info_outline_rounded, color: t.info),
            ],
            if (progressText != null) ...[
              const SizedBox(height: 16),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  value: u.stage == UpdateStage.downloading ? u.progress : null,
                  minHeight: 6,
                  color: t.accent,
                  backgroundColor: t.surfaceHigh,
                ),
              ),
              const SizedBox(height: 8),
              Text(progressText, style: AppType.caption.copyWith(color: t.textMuted)),
            ],
            if (error != null) ...[
              const SizedBox(height: 14),
              NoticeBanner(message: error, icon: Icons.error_outline_rounded, color: t.danger),
            ],
          ],
        ),
      ),
      actionsOverflowButtonSpacing: 4,
      actions: [
        TextButton(
          onPressed: () => controller.openUrl(release?.pageUrl ?? AppInfo.releasesUrl),
          style: TextButton.styleFrom(foregroundColor: t.textSecondary),
          child: Text(s.updateGithub),
        ),
        if (release != null && AppInfo.build > 0)
          TextButton(
            onPressed: busy
                ? null
                : () async {
                    await controller.skip();
                    if (context.mounted) Navigator.pop(context);
                  },
            style: TextButton.styleFrom(foregroundColor: t.textSecondary),
            child: Text(s.updateSkip),
          ),
        TextButton(
          onPressed: u.stage == UpdateStage.installing ? null : () => Navigator.pop(context),
          style: TextButton.styleFrom(foregroundColor: t.textSecondary),
          child: Text(s.updateLater),
        ),
        if (release != null)
          FilledButton.icon(
            onPressed: busy
                ? null
                : () async {
                    controller.dismissError();
                    await controller.install();
                    // The browser took over the download elsewhere.
                    if (!UpdateController.installsInApp && context.mounted) Navigator.pop(context);
                  },
            style: FilledButton.styleFrom(backgroundColor: t.accent, foregroundColor: t.onAccent),
            icon: const Icon(Icons.download_rounded, size: 18),
            label: Text(UpdateController.installsInApp ? s.updateInstall : s.updateDownload),
          ),
      ],
    );
  }
}

/// Sidebar badge when a newer build is out.
class UpdatePill extends ConsumerWidget {
  const UpdatePill({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S.of(context);
    final t = context.tokens;
    final offer = ref.watch(updateControllerProvider.select((u) => u.shouldOffer ? u.release!.build : null));
    final busy = ref.watch(updateControllerProvider.select((u) => u.busy && u.stage != UpdateStage.checking));
    if (offer == null) return const SizedBox.shrink();
    final radius = BorderRadius.circular(12);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: t.accentFaint,
        shape: RoundedRectangleBorder(borderRadius: radius, side: BorderSide(color: t.accentBorder)),
        child: InkWell(
          borderRadius: radius,
          onTap: () => showUpdateDialog(context),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                busy
                    ? SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2, color: t.accent))
                    : Icon(Icons.system_update_alt_rounded, size: 17, color: t.accent),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    s.updatePill(offer),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.label.copyWith(color: t.textPrimary, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Settings → General: check now, automatic checks.
class UpdateCard extends ConsumerWidget {
  const UpdateCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S.of(context);
    final t = context.tokens;
    final u = ref.watch(updateControllerProvider);
    final controller = ref.read(updateControllerProvider.notifier);

    final String? status = switch (u.stage) {
      UpdateStage.checking => s.checking,
      UpdateStage.upToDate => u.release == null && AppInfo.build > 0 ? s.updateNoRelease : s.updateUpToDate,
      UpdateStage.failed => _errorText(s, u.error),
      _ => u.hasUpdate ? s.updatePill(u.release!.build) : null,
    };
    final statusColor = switch (u.stage) {
      UpdateStage.failed => t.danger,
      UpdateStage.upToDate => t.success,
      _ => u.hasUpdate ? t.accent : t.textMuted,
    };

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CardHeader(
            icon: Icons.system_update_alt_rounded,
            title: s.updateTitle,
            subtitle: s.updateCurrent(AppInfo.displayVersion),
          ),
          const SizedBox(height: 16),
          SwitchRow(
            title: s.updateAutoCheck,
            hint: s.updateAutoCheckHint,
            value: u.autoCheck,
            onChanged: controller.setAutoCheck,
          ),
          const SizedBox(height: 14),
          if (status != null) ...[
            Text(status, style: AppType.label.copyWith(color: statusColor, fontWeight: FontWeight.w600)),
            const SizedBox(height: 10),
          ],
          Row(
            children: [
              Expanded(
                child: SettingsButton(
                  icon: Icons.refresh_rounded,
                  label: s.updateCheck,
                  onPressed: u.busy
                      ? null
                      : () async {
                          await controller.check(manual: true);
                          if (!context.mounted) return;
                          if (ref.read(updateControllerProvider).hasUpdate) await showUpdateDialog(context);
                        },
                ),
              ),
              if (u.hasUpdate) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: SettingsButton(
                    icon: Icons.download_rounded,
                    label: UpdateController.installsInApp ? s.updateInstall : s.updateDownload,
                    onPressed: () => showUpdateDialog(context),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
