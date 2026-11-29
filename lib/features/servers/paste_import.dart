import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/strings.dart';
import '../../core/widgets/app_toast.dart';
import '../shell/shell_tab.dart';
import 'servers_controller.dart';

/// Ctrl+V outside a text field: adds the clipboard straight away, as a
/// subscription for a lone http(s) link or as configs otherwise, then shows
/// the Servers tab so the new entries are in view.
Future<void> importPastedText(BuildContext context, WidgetRef ref, String text) async {
  final controller = ref.read(serversControllerProvider.notifier);
  final tabs = ref.read(shellTabProvider.notifier);

  final result = await controller.importText(text);
  if (!context.mounted) return;
  final s = S.of(context);

  switch (result.outcome) {
    case ImportOutcome.subscriptionAdded:
      AppToast.show(context, s.subAdded);
      tabs.go(ShellTabController.servers);
    case ImportOutcome.configsAdded:
      AppToast.show(context, s.configsAdded(result.configs));
      tabs.go(ShellTabController.servers);
    case ImportOutcome.duplicateSubscription:
      AppToast.show(context, s.errDuplicateSub, error: true);
    case ImportOutcome.nothingAdded:
      AppToast.show(context, s.errNothingToPaste, error: true);
  }
}
