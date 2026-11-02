import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../desktop/platform.dart';
import '../desktop/experience/desktop_experience.dart';

import '../l10n/tx.dart';
import '../sources/language_policy.dart' show AppLanguage;
import 'pad_core.dart';
import 'pad_overlay.dart' show PadHintBar;

/// The special keys of the bottom row.
enum PadKey { shift, symbols, space, backspace, done }

/// Letters by layout: QWERTZ with umlauts in German, QWERTY otherwise, and a
/// page of symbols.
class PadKeyboardLayout {
  const PadKeyboardLayout(this.rows);
  final List<String> rows;

  static const PadKeyboardLayout english = PadKeyboardLayout(<String>[
    '1234567890',
    'qwertyuiop',
    "asdfghjkl'",
    'zxcvbnm,.-',
  ]);
  static const PadKeyboardLayout german = PadKeyboardLayout(<String>[
    '1234567890ß',
    'qwertzuiopü',
    'asdfghjklöä',
    'yxcvbnm,.-@',
  ]);
  static const PadKeyboardLayout symbols = PadKeyboardLayout(<String>[
    '1234567890',
    '@#€%&*()+=',
    '!?:;"\'/_~',
    '<>[]{}\\|\$^',
  ]);

  static PadKeyboardLayout forLanguage(String code) =>
      code.startsWith('de') ? german : english;
}

/// The model behind the on-screen keyboard: a cursor over the keys and the
/// edits it makes to a text field. Kept apart from the widget for tests.
class PadKeyboardModel extends ChangeNotifier {
  PadKeyboardModel(this.letters);
  final PadKeyboardLayout letters;
  bool shift = false;
  bool symbolsPage = false;
  int row = 1;
  int col = 0;

  PadKeyboardLayout get layout =>
      symbolsPage ? PadKeyboardLayout.symbols : letters;

  /// Rows of keys; the last is the special row.
  int get rowCount => layout.rows.length + 1;
  int lengthOf(int r) => r < layout.rows.length
      ? layout.rows[r].characters.length
      : PadKey.values.length;

  /// The key under the cursor: a String or a [PadKey].
  Object get current => keyAt(row, col);

  Object keyAt(int r, int c) {
    if (r >= layout.rows.length) return PadKey.values[c];
    final ch = layout.rows[r].characters.elementAt(c);
    return shift ? ch.toUpperCase() : ch;
  }

  void move(TraversalDirection d) {
    switch (d) {
      case TraversalDirection.left:
        col = (col - 1) % lengthOf(row);
      case TraversalDirection.right:
        col = (col + 1) % lengthOf(row);
      case TraversalDirection.up:
      case TraversalDirection.down:
        final from = lengthOf(row);
        final next = d == TraversalDirection.up
            ? (row - 1) % rowCount
            : (row + 1) % rowCount;
        final to = lengthOf(next);
        // Keep the same place across rows of different length.
        col = ((col + .5) * to / from).floor().clamp(0, to - 1);
        row = next;
    }
    notifyListeners();
  }

  void toggleShift() {
    shift = !shift;
    notifyListeners();
  }

  void toggleSymbols() {
    symbolsPage = !symbolsPage;
    col = col.clamp(0, lengthOf(row) - 1);
    notifyListeners();
  }

  static TextEditingValue insert(TextEditingValue v, String s) {
    final sel = v.selection.isValid
        ? v.selection
        : TextSelection.collapsed(offset: v.text.length);
    return TextEditingValue(
      text: v.text.replaceRange(sel.start, sel.end, s),
      selection: TextSelection.collapsed(offset: sel.start + s.length),
    );
  }

  static TextEditingValue backspace(TextEditingValue v) {
    final sel = v.selection.isValid
        ? v.selection
        : TextSelection.collapsed(offset: v.text.length);
    if (!sel.isCollapsed) {
      return TextEditingValue(
        text: v.text.replaceRange(sel.start, sel.end, ''),
        selection: TextSelection.collapsed(offset: sel.start),
      );
    }
    if (sel.start == 0) return v;
    final before = v.text.substring(0, sel.start).characters;
    final cut = before.skipLast(1).toString();
    return TextEditingValue(
      text: cut + v.text.substring(sel.start),
      selection: TextSelection.collapsed(offset: cut.length),
    );
  }

  static TextEditingValue caret(TextEditingValue v, int by) {
    final at = (v.selection.isValid ? v.selection.extentOffset : v.text.length);
    return v.copyWith(
        selection:
            TextSelection.collapsed(offset: (at + by).clamp(0, v.text.length)));
  }
}

/// Opens the on-screen keyboard for [field]: the D-pad picks a key, Cross
/// types it, Square deletes, Triangle adds a space, L1 / R1 move the caret,
/// L3 is shift, Options is done and Circle closes. Returns when it closes.
class PadKeyboard {
  PadKeyboard._();

  static OverlayEntry? _entry;
  static PadRegistration? _reg;

  static bool get isOpen => _entry != null;

  static void open(EditableTextState field, {GamepadInput? input}) {
    close();
    final pad = input ?? GamepadInput.instance;
    final ctx = field.context;
    final overlay = Navigator.maybeOf(ctx, rootNavigator: true)?.overlay ??
        Overlay.maybeOf(ctx, rootOverlay: true);
    if (overlay == null) return;
    // The system keyboard would cover ours.
    SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    final model =
        PadKeyboardModel(PadKeyboardLayout.forLanguage(AppLanguage.current));

    void edit(TextEditingValue Function(TextEditingValue) f) {
      if (!field.mounted) return;
      field.userUpdateTextEditingValue(
          f(field.textEditingValue), SelectionChangedCause.keyboard);
    }

    void done() {
      final action = field.widget.textInputAction ??
          (field.widget.maxLines == 1
              ? TextInputAction.done
              : TextInputAction.newline);
      close();
      if (field.mounted) field.performAction(action);
    }

    void press(Object key) {
      switch (key) {
        case String s:
          edit((v) => PadKeyboardModel.insert(v, s));
          if (model.shift) model.toggleShift();
        case PadKey.space:
          edit((v) => PadKeyboardModel.insert(v, ' '));
        case PadKey.backspace:
          edit(PadKeyboardModel.backspace);
        case PadKey.shift:
          model.toggleShift();
        case PadKey.symbols:
          model.toggleSymbols();
        case PadKey.done:
          done();
      }
    }

    bool handle(PadEvent e) {
      switch (e.button) {
        case PadButton.up:
          model.move(TraversalDirection.up);
        case PadButton.down:
          model.move(TraversalDirection.down);
        case PadButton.left:
          model.move(TraversalDirection.left);
        case PadButton.right:
          model.move(TraversalDirection.right);
        case PadButton.cross:
          press(model.current);
        case PadButton.square:
          press(PadKey.backspace);
        case PadButton.triangle:
          press(PadKey.space);
        case PadButton.l1:
          edit((v) => PadKeyboardModel.caret(v, -1));
        case PadButton.r1:
          edit((v) => PadKeyboardModel.caret(v, 1));
        case PadButton.l3:
          model.toggleShift();
        case PadButton.r3:
          model.toggleSymbols();
        case PadButton.options:
          done();
        case PadButton.circle:
          close();
        default:
          break;
      }
      return true;
    }

    _reg = pad.register(
      handle,
      context: ctx,
      exclusive: true,
      hints: () => <PadHint>[
        PadHint(PadButton.cross, tx('Type')),
        PadHint(PadButton.square, tx('Delete')),
        PadHint(PadButton.triangle, tx('Space')),
        PadHint(PadButton.options, tx('Done')),
        PadHint(PadButton.circle, tx('Close')),
      ],
    );
    _pad = pad;
    _entry = OverlayEntry(
      builder: (_) => _PadKeyboardView(
        model: model,
        field: field,
        onKey: (r, c) {
          model
            ..row = r
            ..col = c;
          press(model.current);
        },
        onClose: close,
      ),
    );
    overlay.insert(_entry!);
  }

  static GamepadInput? _pad;

  static void close() {
    _entry?.remove();
    _entry?.dispose();
    _entry = null;
    _pad?.unregister(_reg);
    _reg = null;
  }
}

class _PadKeyboardView extends StatelessWidget {
  const _PadKeyboardView({
    required this.model,
    required this.field,
    required this.onKey,
    required this.onClose,
  });
  final PadKeyboardModel model;
  final EditableTextState field;
  final void Function(int row, int col) onKey;
  final VoidCallback onClose;

  String _label(Object key) => switch (key) {
        String s => s,
        PadKey.shift => '⇧',
        PadKey.symbols => model.symbolsPage ? 'abc' : '?123',
        PadKey.space => tx('Space'),
        PadKey.backspace => '⌫',
        PadKey.done => tx('Done'),
        _ => '',
      };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
                maxWidth:
                    isDesktop && DesktopExperience.instance.isTv ? 1100 : 760),
            child: Material(
              key: const ValueKey('pad-keyboard'),
              color: scheme.surfaceContainerHigh,
              elevation: 12,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(20)),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
                child: ListenableBuilder(
                  listenable: Listenable.merge(<Listenable>[
                    model,
                    if (field.mounted) field.widget.controller,
                  ]),
                  builder: (context, _) => Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      _preview(scheme),
                      const SizedBox(height: 10),
                      for (var r = 0; r < model.rowCount; r++)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Row(children: <Widget>[
                            for (var c = 0; c < model.lengthOf(r); c++)
                              Expanded(
                                flex: r == model.rowCount - 1 &&
                                        model.keyAt(r, c) == PadKey.space
                                    ? 3
                                    : 1,
                                child: _key(scheme, r, c),
                              ),
                          ]),
                        ),
                      const SizedBox(height: 4),
                      PadHintBar(hints: <PadHint>[
                        PadHint(PadButton.square, tx('Delete')),
                        PadHint(PadButton.triangle, tx('Space')),
                        const PadHint(PadButton.l3, '⇧'),
                        PadHint(PadButton.options, tx('Done')),
                        PadHint(PadButton.circle, tx('Close')),
                      ]),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _preview(ColorScheme scheme) {
    final text = field.mounted ? field.textEditingValue.text : '';
    final obscure = field.mounted && field.widget.obscureText;
    final shown = obscure ? '•' * text.characters.length : text;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.primary, width: 1.5),
      ),
      child: Text(
        shown.isEmpty ? ' ' : shown,
        key: const ValueKey('pad-keyboard-text'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: scheme.onSurface, fontSize: 18),
      ),
    );
  }

  Widget _key(ColorScheme scheme, int r, int c) {
    final key = model.keyAt(r, c);
    final on = model.row == r && model.col == c;
    final special = key is PadKey;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: Material(
        color: on
            ? scheme.primary
            : special
                ? scheme.surfaceContainerHighest
                : scheme.surface,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          canRequestFocus: false,
          borderRadius: BorderRadius.circular(10),
          onTap: () => onKey(r, c),
          child: SizedBox(
            height: isDesktop && DesktopExperience.instance.isTv ? 60 : 40,
            child: Center(
              child: Text(
                _label(key),
                maxLines: 1,
                style: TextStyle(
                  color: on ? scheme.onPrimary : scheme.onSurface,
                  fontSize: isDesktop && DesktopExperience.instance.isTv
                      ? (special ? 22 : 26)
                      : (special ? 14 : 18),
                  fontWeight: special ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
