import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/l10n/strings.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/app_type.dart';
import '../../core/widgets/app_card.dart';

/// Above this a QR code gets too dense to scan off a screen (raw JSON
/// configs can be several KB).
const _maxQrLength = 1800;

/// Shows [data] (a share link or subscription URL) as a QR code another
/// device can scan, with a copy button. Works on every platform.
Future<void> showQrDialog(BuildContext context, {required String title, required String data}) {
  return showDialog<void>(context: context, builder: (_) => _QrDialog(title: title, data: data.trim()));
}

class _QrDialog extends StatelessWidget {
  const _QrDialog({required this.title, required this.data});

  final String title;
  final String data;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final t = context.tokens;
    final fits = data.isNotEmpty && data.length <= _maxQrLength;

    Widget tooLong() => SizedBox(
          height: 120,
          child: Center(
            child: NoticeBanner(message: s.qrTooLong, icon: Icons.info_outline_rounded, color: t.info),
          ),
        );

    return AlertDialog(
      backgroundColor: t.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: BorderSide(color: t.border)),
      title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.title.copyWith(color: t.textPrimary)),
      content: SizedBox(
        width: 300,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (fits)
              // Always dark on white: scanners need the contrast, whatever the theme.
              Container(
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
                padding: const EdgeInsets.all(8),
                child: QrImageView(
                  data: data,
                  size: 260,
                  backgroundColor: Colors.white,
                  padding: const EdgeInsets.all(8),
                  errorStateBuilder: (_, _) => tooLong(),
                ),
              )
            else
              tooLong(),
            const SizedBox(height: 12),
            Text(
              s.qrShareHint,
              textAlign: TextAlign.center,
              style: AppType.caption.copyWith(color: t.textMuted),
            ),
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: t.surfaceRaised,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: t.border),
              ),
              child: Text(
                data,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textDirection: TextDirection.ltr,
                style: AppType.caption.copyWith(color: t.textSecondary, fontFamily: 'monospace'),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: data));
            if (!context.mounted) return;
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(SnackBar(content: Text(s.copied)));
          },
          style: TextButton.styleFrom(foregroundColor: t.accent),
          icon: const Icon(Icons.copy_rounded, size: 17),
          label: Text(s.copyLink),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          style: TextButton.styleFrom(foregroundColor: t.textSecondary),
          child: Text(s.done),
        ),
      ],
    );
  }
}
