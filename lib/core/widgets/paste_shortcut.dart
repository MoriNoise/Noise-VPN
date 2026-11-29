import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Ctrl+V (Cmd+V on macOS) on Windows, macOS and Linux, handed to [onPaste]
/// as the clipboard's text.
///
/// Listens through [FocusManager.addLateKeyEventHandler], so it only gets the
/// key when nothing focused used it: a focused text field still pastes into
/// itself as usual. It also only fires while its own route is the top one, so
/// a dialog or menu opened above it gets the key instead.
class PasteShortcut extends StatefulWidget {
  const PasteShortcut({super.key, required this.onPaste, required this.child, this.enabled = true});

  /// Called with the trimmed clipboard text; never with empty text.
  final Future<void> Function(String text) onPaste;
  final bool enabled;
  final Widget child;

  /// Desktop builds only: phones and tablets have no keyboard shortcut to
  /// offer, and the browser handles Ctrl+V itself on the web.
  static bool get supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.linux);

  /// How the shortcut is written on this platform, for hints and tooltips.
  static String get keysLabel => defaultTargetPlatform == TargetPlatform.macOS ? '⌘V' : 'Ctrl+V';

  @override
  State<PasteShortcut> createState() => _PasteShortcutState();
}

class _PasteShortcutState extends State<PasteShortcut> {
  static final _latinLetter = RegExp(r'^[a-zA-Z]$');

  bool _running = false;

  @override
  void initState() {
    super.initState();
    if (PasteShortcut.supported) FocusManager.instance.addLateKeyEventHandler(_onKey);
  }

  @override
  void dispose() {
    if (PasteShortcut.supported) FocusManager.instance.removeLateKeyEventHandler(_onKey);
    super.dispose();
  }

  KeyEventResult _onKey(KeyEvent event) {
    if (!mounted || !widget.enabled) return KeyEventResult.ignored;
    if (event is! KeyDownEvent || !_isV(event) || !_pasteModifiers()) return KeyEventResult.ignored;
    if (!(ModalRoute.isCurrentOf(context) ?? true)) return KeyEventResult.ignored;
    _run();
    return KeyEventResult.handled;
  }

  /// The V key. With a Persian, Russian or other non-Latin layout the
  /// logical key can be that layout's own letter, so the V position counts
  /// too, as long as it isn't producing some other Latin letter.
  static bool _isV(KeyEvent event) {
    if (event.logicalKey == LogicalKeyboardKey.keyV) return true;
    return event.physicalKey == PhysicalKeyboardKey.keyV && !_latinLetter.hasMatch(event.logicalKey.keyLabel);
  }

  /// Ctrl on Windows and Linux, Cmd on macOS, without the other one or Alt.
  /// Shift is allowed, so Ctrl+Shift+V works too.
  static bool _pasteModifiers() {
    final keys = HardwareKeyboard.instance;
    final mac = defaultTargetPlatform == TargetPlatform.macOS;
    final main = mac ? keys.isMetaPressed : keys.isControlPressed;
    final other = mac ? keys.isControlPressed : keys.isMetaPressed;
    return main && !other && !keys.isAltPressed;
  }

  /// One at a time, so holding or mashing the keys can't add things twice.
  Future<void> _run() async {
    if (_running) return;
    _running = true;
    try {
      String? text;
      try {
        text = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim();
      } on PlatformException {
        return;
      }
      if (!mounted || text == null || text.isEmpty) return;
      await widget.onPaste(text);
    } finally {
      _running = false;
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
