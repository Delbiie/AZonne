// Keyboard modifier helpers shared by every PC shortcut handler.
//
// On German (and many other European) layouts AltGr types characters such as
// @ { } [ ] \ | ~ €. Windows reports AltGr as Ctrl+Alt, so a naive
// `isControlPressed` check turns '@' (AltGr+Q) into Ctrl+Q = quit. A key press
// counts as a Ctrl shortcut only when Alt/AltGr is NOT held as well.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

class KeyMods {
  const KeyMods({
    this.control = false,
    this.meta = false,
    this.alt = false,
    this.altGraph = false,
    this.shift = false,
  });

  factory KeyMods.current([HardwareKeyboard? keyboard]) {
    final k = keyboard ?? HardwareKeyboard.instance;
    return KeyMods(
      control: k.isControlPressed,
      meta: k.isMetaPressed,
      alt: k.isAltPressed,
      altGraph: k.isLogicalKeyPressed(LogicalKeyboardKey.altGraph),
      shift: k.isShiftPressed,
    );
  }

  final bool control;
  final bool meta;
  final bool alt;
  final bool altGraph;
  final bool shift;

  /// AltGr (or Ctrl+Alt, which is how Windows reports AltGr): the user is
  /// typing a character, never a shortcut.
  bool get isAltGr => altGraph || (control && alt);

  /// A real Ctrl (or Cmd) shortcut: Ctrl held, Alt/AltGr not held.
  bool get ctrl => (control || meta) && !alt && !altGraph;

  /// Any of Ctrl/Alt/AltGr/Meta held (Shift alone doesn't count).
  bool get anyCommand => control || meta || alt || altGraph;
}

/// Whether the focused widget is a text field (or inside one).
bool isTypingInTextField() {
  final ctx = FocusManager.instance.primaryFocus?.context;
  if (ctx == null) return false;
  return ctx.widget is EditableText ||
      ctx.findAncestorWidgetOfExactType<EditableText>() != null;
}

/// App-level PC shortcuts.
enum DesktopShortcut { zoom, search, paste, quit, help }

/// Decides which app-level shortcut a key press is (null = none, let the key
/// through). Pure so it can be tested without a window.
DesktopShortcut? resolveDesktopShortcut(
  LogicalKeyboardKey k,
  KeyMods mods, {
  required bool typing,
  String? character,
}) {
  // 4.7.7: "/" is Shift+7 on a German keyboard, so its logical key is 7;
  // the typed character (or the numpad's /) still opens the search.
  final slash = k == LogicalKeyboardKey.slash ||
      k == LogicalKeyboardKey.numpadDivide ||
      character == '/';
  // AltGr characters (@ { } [ ] \ | ~ € …) never trigger anything.
  if (mods.isAltGr) return null;
  final ctrl = mods.ctrl;
  if (ctrl &&
      (k == LogicalKeyboardKey.equal ||
          k == LogicalKeyboardKey.add ||
          k == LogicalKeyboardKey.numpadAdd ||
          k == LogicalKeyboardKey.minus ||
          k == LogicalKeyboardKey.numpadSubtract ||
          k == LogicalKeyboardKey.digit0 ||
          k == LogicalKeyboardKey.numpad0)) {
    return DesktopShortcut.zoom;
  }
  if ((ctrl && k == LogicalKeyboardKey.keyF) ||
      k == LogicalKeyboardKey.browserSearch ||
      (slash && !typing && !mods.anyCommand)) {
    return DesktopShortcut.search;
  }
  if (ctrl && k == LogicalKeyboardKey.keyV && !typing) {
    return DesktopShortcut.paste;
  }
  if (ctrl && k == LogicalKeyboardKey.keyQ && !typing) {
    return DesktopShortcut.quit;
  }
  if ((k == LogicalKeyboardKey.f1 && !mods.anyCommand) ||
      (ctrl && k == LogicalKeyboardKey.slash && !typing)) {
    // (Ctrl+Shift+7 on a German keyboard is Ctrl+7 to Windows: F1 there.)
    return DesktopShortcut.help;
  }
  return null;
}
