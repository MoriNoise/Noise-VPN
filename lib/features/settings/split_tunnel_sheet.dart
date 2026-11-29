import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/strings.dart';
import '../../core/responsive/form_factor.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/app_type.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_segmented.dart';
import '../../core/widgets/app_text_field.dart';
import '../../core/widgets/app_toast.dart';
import '../vpn/running_processes.dart';
import '../vpn/split_tunnel.dart';
import '../vpn/vpn_controller.dart';
import '../vpn/vpn_settings.dart';

/// Opens the Windows split tunnel editor. When it closes with a changed
/// routing and a VPN session is up, the session restarts with it.
Future<void> showSplitTunnelSheet(BuildContext context) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final disconnectLabel = S.of(context).disconnect;
  final before = container.read(vpnSettingsProvider);

  const panel = SplitTunnelPanel();
  if (context.formFactor == FormFactor.phone) {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => const _Frame(sheet: true, child: panel),
    );
  } else {
    await showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 540),
          child: const _Frame(sheet: false, child: panel),
        ),
      ),
    );
  }

  final after = container.read(vpnSettingsProvider);
  final changed = before.effectiveSplitMode != after.effectiveSplitMode ||
      !listEquals(before.splitApps, after.splitApps) ||
      before.windowsStrictTun != after.windowsStrictTun;
  final vpn = container.read(vpnControllerProvider);
  if (changed && vpn.isActive && !after.proxyOnly) {
    await container.read(vpnControllerProvider.notifier).restart(disconnectLabel: disconnectLabel);
  }
}

class _Frame extends StatelessWidget {
  const _Frame({required this.sheet, required this.child});

  final bool sheet;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final media = MediaQuery.of(context);
    return Container(
      constraints: BoxConstraints(maxHeight: media.size.height * (sheet ? 0.9 : 0.86)),
      decoration: BoxDecoration(
        color: t.surface,
        borderRadius: sheet ? const BorderRadius.vertical(top: Radius.circular(24)) : BorderRadius.circular(22),
        border: Border.all(color: t.border),
        boxShadow: [BoxShadow(color: t.shadow, blurRadius: 32, offset: const Offset(0, 12))],
      ),
      padding: EdgeInsets.fromLTRB(
        20,
        sheet ? 12 : 20,
        20,
        20 + (sheet ? media.viewInsets.bottom + media.padding.bottom : 0),
      ),
      child: SingleChildScrollView(child: child),
    );
  }
}

class SplitTunnelPanel extends ConsumerStatefulWidget {
  const SplitTunnelPanel({super.key});

  @override
  ConsumerState<SplitTunnelPanel> createState() => _SplitTunnelPanelState();
}

class _SplitTunnelPanelState extends ConsumerState<SplitTunnelPanel> {
  final _name = TextEditingController();
  final _filter = TextEditingController();
  String _query = '';

  /// null = not opened; empty = nothing found.
  List<String>? _running;
  bool _loading = false;
  bool _picking = false;
  bool _typing = false;

  @override
  void dispose() {
    _name.dispose();
    _filter.dispose();
    super.dispose();
  }

  VpnSettingsController get _settings => ref.read(vpnSettingsProvider.notifier);

  void _addTyped() {
    final value = SplitTunnel.normalize(_name.text);
    if (value == null) return;
    _settings.addSplitApps([value]);
    _name.clear();
  }

  /// The Windows file dialog: a program, or a shortcut to one (Windows
  /// resolves the shortcut to the .exe it points at).
  Future<void> _pickProgram() async {
    if (_picking) return;
    final s = S.of(context);
    setState(() => _picking = true);
    try {
      final file = await openFile(
        acceptedTypeGroups: [
          XTypeGroup(label: s.splitProgramsFilter, extensions: const ['exe', 'lnk']),
        ],
        confirmButtonText: s.add,
      );
      if (file == null || !mounted) return;
      final name = SplitTunnel.normalize(file.path);
      if (name == null || !name.toLowerCase().endsWith('.exe')) {
        AppToast.show(context, s.splitPickExe, error: true);
        return;
      }
      _settings.addSplitApps([name]);
      AppToast.show(context, s.splitAdded(name));
    } catch (e) {
      debugPrint('pick program failed: $e');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _loadRunning() async {
    if (_loading) return;
    setState(() => _loading = true);
    final list = await runningProgramNames();
    if (!mounted) return;
    setState(() {
      _running = list;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final t = context.tokens;
    final settings = ref.watch(vpnSettingsProvider);
    final apps = settings.splitApps;

    Widget section(String title) => Padding(
          padding: const EdgeInsets.only(top: 18, bottom: 10),
          child: Text(title, style: AppType.label.copyWith(color: t.textPrimary, fontWeight: FontWeight.w700)),
        );

    final hint = switch (settings.splitMode) {
      SplitMode.off => s.splitOffHint,
      SplitMode.only => s.splitOnlyHint,
      SplitMode.bypass => s.splitBypassHint,
    };

    final running = _running;
    final filtered = running == null
        ? const <String>[]
        : [
            for (final r in running)
              if (_query.isEmpty || r.toLowerCase().contains(_query)) r,
          ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        CardHeader(
          icon: Icons.sports_esports_outlined,
          title: s.splitTunnel,
          subtitle: s.splitTunnelHint,
          trailing: TextButton(
            onPressed: () => Navigator.of(context).pop(),
            style: TextButton.styleFrom(foregroundColor: t.accent, textStyle: AppType.label),
            child: Text(s.done),
          ),
        ),
        const SizedBox(height: 16),
        if (settings.proxyOnly) ...[
          NoticeBanner(message: s.splitProxyNote, icon: Icons.info_outline_rounded, color: t.info),
          const SizedBox(height: 12),
        ] else if (settings.windowsStrictTun) ...[
          Container(
            padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
            decoration: BoxDecoration(
              color: t.warning.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: t.warning.withValues(alpha: 0.35)),
            ),
            child: Row(
              children: [
                Icon(Icons.info_outline_rounded, size: 18, color: t.warning),
                const SizedBox(width: 10),
                Expanded(child: Text(s.splitNeedsFast, style: AppType.caption.copyWith(color: t.textPrimary))),
                TextButton(
                  onPressed: () => _settings.update((v) => v.copyWith(windowsStrictTun: false)),
                  style: TextButton.styleFrom(foregroundColor: t.accent, textStyle: AppType.label),
                  child: Text(s.splitUseFast),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        AppSegmented<SplitMode>(
          selected: settings.splitMode,
          onChanged: (mode, _) => _settings.update((v) => v.copyWith(splitMode: mode)),
          options: [
            SegmentOption(value: SplitMode.off, label: s.splitOff, icon: Icons.public_rounded),
            SegmentOption(value: SplitMode.only, label: s.splitOnly, icon: Icons.sports_esports_outlined),
            SegmentOption(value: SplitMode.bypass, label: s.splitBypass, icon: Icons.call_split_rounded),
          ],
        ),
        const SizedBox(height: 10),
        Text(hint, style: AppType.caption.copyWith(color: t.textMuted)),
        if (settings.splitMode != SplitMode.off && apps.isEmpty) ...[
          const SizedBox(height: 10),
          NoticeBanner(message: s.splitEmptyOnlyNote, icon: Icons.info_outline_rounded, color: t.warning),
        ],

        // Presets
        section(s.splitPresets),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final p in SplitTunnel.presets)
              _PresetChip(
                label: p.name,
                selected: SplitTunnel.hasPreset(apps, p),
                onTap: () => SplitTunnel.hasPreset(apps, p)
                    ? _settings.removeSplitApps(p.processes)
                    : _settings.addSplitApps(p.processes),
              ),
          ],
        ),

        // The list
        section('${s.splitPrograms}${apps.isEmpty ? '' : '  ·  ${s.n('${apps.length}')}'}'),
        if (apps.isEmpty)
          Text(s.splitEmpty, style: AppType.caption.copyWith(color: t.textMuted))
        else
          Container(
            decoration: BoxDecoration(
              color: t.surfaceRaised,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: t.border),
            ),
            child: Column(
              children: [
                for (var i = 0; i < apps.length; i++) ...[
                  if (i > 0) Divider(height: 1, color: t.border),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 2, 4, 2),
                    child: Row(
                      children: [
                        Icon(Icons.terminal_rounded, size: 16, color: t.textMuted),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            apps[i],
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppType.label.copyWith(color: t.textPrimary),
                          ),
                        ),
                        IconButton(
                          tooltip: s.remove,
                          visualDensity: VisualDensity.compact,
                          onPressed: () => _settings.removeSplitApps([apps[i]]),
                          icon: Icon(Icons.close_rounded, size: 17, color: t.textMuted),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        const SizedBox(height: 12),
        // Pick the program's .exe (or a shortcut to it) instead of typing.
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: _picking ? null : _pickProgram,
                style: FilledButton.styleFrom(
                  backgroundColor: t.accent,
                  foregroundColor: t.onAccent,
                  padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  textStyle: AppType.label.copyWith(fontWeight: FontWeight.w700),
                ),
                icon: const Icon(Icons.folder_open_rounded, size: 18),
                label: Text(s.splitChooseProgram),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _loading ? null : _loadRunning,
                style: OutlinedButton.styleFrom(
                  foregroundColor: t.textPrimary,
                  side: BorderSide(color: t.border),
                  padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  textStyle: AppType.label,
                ),
                icon: _loading
                    ? SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2, color: t.accent))
                    : Icon(running == null ? Icons.list_alt_rounded : Icons.refresh_rounded, size: 18, color: t.accent),
                label: Text(s.splitRunningShort, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
            ),
          ],
        ),
        // Typing a name stays possible, folded away.
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            onPressed: () => setState(() => _typing = !_typing),
            style: TextButton.styleFrom(foregroundColor: t.textMuted, textStyle: AppType.caption),
            icon: Icon(_typing ? Icons.expand_less_rounded : Icons.keyboard_rounded, size: 16),
            label: Text(s.splitTypeName),
          ),
        ),
        if (_typing)
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: AppTextField(
                  label: s.splitAddLabel,
                  hint: s.splitAddHint,
                  controller: _name,
                  icon: Icons.add_box_outlined,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _addTyped(),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                height: 48,
                child: OutlinedButton(
                  onPressed: _addTyped,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: t.accent,
                    side: BorderSide(color: t.border),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: Text(s.add),
                ),
              ),
            ],
          ),
        if (running != null) ...[
          const SizedBox(height: 10),
          if (running.isEmpty)
            Text(s.splitRunningEmpty, style: AppType.caption.copyWith(color: t.textMuted))
          else ...[
            SizedBox(
              height: 40,
              child: TextField(
                controller: _filter,
                onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
                style: AppType.label.copyWith(color: t.textPrimary),
                decoration: InputDecoration(
                  hintText: s.searchApps,
                  hintStyle: AppType.label.copyWith(color: t.textFaint),
                  prefixIcon: Icon(Icons.search_rounded, size: 19, color: t.textMuted),
                  isDense: true,
                  filled: true,
                  fillColor: t.surfaceRaised,
                  contentPadding: const EdgeInsets.symmetric(vertical: 10),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: t.border)),
                  enabledBorder:
                      OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: t.border)),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: t.accentBorder, width: 1.5),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 240),
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: filtered.length,
                itemBuilder: (context, i) {
                  final name = filtered[i];
                  final added = apps.any((a) => SplitTunnel.same(a, name));
                  return InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => added ? _settings.removeSplitApps([name]) : _settings.addSplitApps([name]),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppType.label.copyWith(color: added ? t.accent : t.textPrimary),
                            ),
                          ),
                          Icon(
                            added ? Icons.check_circle_rounded : Icons.add_circle_outline_rounded,
                            size: 18,
                            color: added ? t.accent : t.textMuted,
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ],
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.lightbulb_outline_rounded, size: 16, color: t.textFaint),
            const SizedBox(width: 8),
            Expanded(child: Text(s.splitGameTip, style: AppType.caption.copyWith(color: t.textMuted))),
          ],
        ),
      ],
    );
  }
}

class _PresetChip extends StatelessWidget {
  const _PresetChip({required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final radius = BorderRadius.circular(10);
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? t.accent : t.surfaceRaised,
        borderRadius: radius,
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(borderRadius: radius, border: Border.all(color: selected ? t.accent : t.border)),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(selected ? Icons.check_rounded : Icons.add_rounded, size: 16, color: selected ? t.onAccent : t.textMuted),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: AppType.label.copyWith(
                    color: selected ? t.onAccent : t.textPrimary,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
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
