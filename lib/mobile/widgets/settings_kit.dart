import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_colorpicker/flutter_colorpicker.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import '../../desktop/platform.dart';
import '../../desktop/experience/desktop_experience.dart';

import '../../design/app_design.dart';
import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import 'page_kit.dart';
import 'pill_button.dart';

/// The parts the settings pages share, so every row of every settings page
/// lines up: icons in one column, labels in the next, controls at the end.

/// What the settings search box holds; groups under it show only the rows
/// that match (or every row, when the group's own title matches).
class SettingsSearch extends InheritedWidget {
  const SettingsSearch({required this.query, required super.child, super.key});

  final String query;

  static String of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SettingsSearch>()?.query ?? '';

  @override
  bool updateShouldNotify(SettingsSearch old) => old.query != query;
}

/// Words a row the search cannot read (a builder, a custom control) is
/// found by.
class SettingsSearchTerms extends StatelessWidget {
  const SettingsSearchTerms(
      {required this.terms, required this.child, super.key});

  final String terms;
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// A titled block of rows on the raised surface, with hairlines between.
class SettingsGroup extends StatelessWidget {
  const SettingsGroup({
    required this.title,
    required this.children,
    super.key,
  });

  final String title;
  final List<Widget> children;

  static String _fold(String s) => s
      .toLowerCase()
      .replaceAll('ä', 'a')
      .replaceAll('ö', 'o')
      .replaceAll('ü', 'u')
      .replaceAll('ß', 'ss')
      .trim();

  static bool _hit(String? text, String q) =>
      text != null && _fold(text).contains(q);

  /// Whether [row] answers [query] by its label, subtitle or value.
  static bool rowMatches(Widget row, String query) {
    final q = _fold(query);
    if (q.isEmpty) return true;
    return switch (row) {
      ListRow r => _hit(r.label, q) || _hit(r.subtitle, q) || _hit(r.value, q),
      SwitchRow r => _hit(r.label, q) || _hit(r.subtitle, q),
      ChoiceRow r => _hit(r.label, q) ||
          _hit(r.subtitle, q) ||
          r.options.values.any((o) => _hit(o, q)),
      SettingsSearchTerms r => _hit(r.terms, q),
      _ => false,
    };
  }

  /// The rows [query] leaves showing.
  List<Widget> visibleFor(String query) {
    final q = _fold(query);
    if (q.isEmpty || _fold(title).contains(q)) return children;
    return <Widget>[
      for (final c in children)
        if (rowMatches(c, q)) c
    ];
  }

  /// The design's fill behind a group's rows.
  static Color fillOf(BuildContext context) {
    final palette = AppPalette.of(context);
    return switch (AppDesign.of(context).kind) {
      DesignKind.apple =>
        palette.dark ? const Color(0xFF1C1C1E) : const Color(0xFFFFFFFF),
      DesignKind.netflix => const Color(0x00000000),
      DesignKind.prime =>
        palette.dark ? const Color(0xFF1B2530) : palette.surface,
      DesignKind.disney =>
        palette.dark ? const Color(0xFF252833) : palette.surface,
      DesignKind.classic => palette.surface,
    };
  }

  /// The design's corner on a group.
  static double radiusOf(BuildContext context) =>
      AppDesign.of(context).kind == DesignKind.apple ? 10 : AppRadii.card;

  /// The design's heading over a group.
  static Widget headingOf(BuildContext context, String title) {
    final palette = AppPalette.of(context);
    final kind = AppDesign.of(context).kind;
    final tv = isDesktop && DesktopExperience.of(context).isTv;
    final heading = switch (kind) {
      DesignKind.apple => Text(
          title.toUpperCase(),
          style: AppType.metadata.copyWith(
              fontSize: tv ? 22 : 12.5,
              letterSpacing: .2,
              color: palette.mutedText),
        ),
      DesignKind.netflix || DesignKind.prime => Text(
          title,
          style: AppType.sectionHeader
              .copyWith(fontSize: tv ? 25 : 17, color: palette.foreground),
        ),
      _ => Text(
          title.toUpperCase(),
          style: AppType.kicker
              .copyWith(color: palette.mutedText, fontSize: tv ? 22 : null),
        ),
    };
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
          kind == DesignKind.apple ? 16 : 4, 0, 4, 10),
      child: Semantics(header: true, child: heading),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final kind = AppDesign.of(context).kind;
    // Each design's grouped list: the app's raised block under a small
    // capital heading; the Apple TV style's inset grouped list (sentence
    // case heading, 10 dp corners, hairlines inset past the icons); the
    // Netflix style's flat rows under a bold heading; the Prime Video and
    // Disney+ styles' tinted panels.
    final fill = fillOf(context);
    final indent = kind == DesignKind.apple ? 54.0 : 0.0;
    final children = visibleFor(SettingsSearch.of(context));
    if (children.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        headingOf(context, title),
        Material(
          color: fill,
          borderRadius: BorderRadius.circular(radiusOf(context)),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: <Widget>[
              for (var i = 0; i < children.length; i++) ...<Widget>[
                children[i],
                if (i != children.length - 1)
                  Divider(
                    height: kind == DesignKind.apple ? .5 : 1,
                    thickness: kind == DesignKind.apple ? .5 : 1,
                    indent: indent,
                    color: palette.hairline,
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// One row of a group drawn row by row (a reorderable list): the group's
/// fill, its corners on the first and last rows, a hairline between.
class GroupSlice extends StatelessWidget {
  const GroupSlice({
    required this.index,
    required this.count,
    required this.child,
    super.key,
  });

  final int index;
  final int count;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final kind = AppDesign.of(context).kind;
    final r = Radius.circular(SettingsGroup.radiusOf(context));
    final first = index == 0, last = index == count - 1;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: AppSpace.gutter(context)),
      child: Material(
        color: SettingsGroup.fillOf(context),
        borderRadius: BorderRadius.vertical(
            top: first ? r : Radius.zero, bottom: last ? r : Radius.zero),
        clipBehavior: Clip.antiAlias,
        child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
          child,
          if (!last)
            Divider(
              height: kind == DesignKind.apple ? .5 : 1,
              thickness: kind == DesignKind.apple ? .5 : 1,
              indent: kind == DesignKind.apple ? 54 : 0,
              color: palette.hairline,
            ),
        ]),
      ),
    );
  }
}

/// The app's switch. The accent marks "on" (section 3.2 of the redesign
/// guide allows it on this one small control); "off" is plain ink.
class AppSwitch extends StatelessWidget {
  const AppSwitch({required this.value, required this.onChanged, super.key});

  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    // The Apple TV style's switches are iOS green.
    final accent = AppDesign.of(context).kind == DesignKind.apple
        ? const Color(0xFF30D158)
        : Theme.of(context).colorScheme.primary;
    return Switch(
      value: value,
      onChanged: onChanged,
      thumbColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? Colors.white
            : palette.mutedText,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (states) =>
            states.contains(WidgetState.selected) ? accent : palette.idleFill,
      ),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
    );
  }
}

/// A row that turns something on or off; the whole row toggles.
class SwitchRow extends StatelessWidget {
  const SwitchRow({
    required this.label,
    required this.value,
    required this.onChanged,
    this.icon,
    this.subtitle,
    super.key,
  });

  final String label;
  final IconData? icon;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final onChanged = this.onChanged;
    return MergeSemantics(
      child: Semantics(
        toggled: value,
        child: ListRow(
          icon: icon,
          label: label,
          subtitle: subtitle,
          showsNext: false,
          onTap: onChanged == null ? null : () => onChanged(!value),
          trailing: ExcludeSemantics(
            child: AppSwitch(value: value, onChanged: onChanged),
          ),
        ),
      ),
    );
  }
}

/// A row showing the current choice, which opens a sheet of the others.
class ChoiceRow<T> extends StatelessWidget {
  const ChoiceRow({
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    this.icon,
    this.subtitle,
    super.key,
  });

  final String label;
  final IconData? icon;
  final String? subtitle;
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    return ListRow(
      icon: icon,
      label: label,
      subtitle: subtitle,
      value: options[value] ?? '',
      onTap: () => _choose(context),
    );
  }

  Future<void> _choose(BuildContext context) async {
    final selected = await showAppSheet<T>(
      context,
      builder: (sheetContext) {
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * .75,
          ),
          child: ListView(
            shrinkWrap: true,
            padding: EdgeInsets.only(
              bottom: MediaQuery.paddingOf(sheetContext).bottom + AppSpace.lg,
            ),
            children: <Widget>[
              SheetTitle(label),
              for (final option in options.entries)
                SelectableRow(
                  label: option.value,
                  selected: option.key == value,
                  onTap: () => Navigator.pop(sheetContext, option.key),
                ),
            ],
          ),
        );
      },
    );
    if (selected != null) onChanged(selected);
  }
}

/// The heading at the top of a settings sheet.
class SheetTitle extends StatelessWidget {
  const SheetTitle(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) {
    final gutter = AppSpace.gutter(context);
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(gutter, 0, gutter, AppSpace.md),
      child: Text(
        title,
        style: AppType.sectionHeader.copyWith(
          fontFamily: AppType.bold,
          fontSize: isDesktop && DesktopExperience.of(context).isTv ? 28 : null,
          color: AppPalette.of(context).foreground,
        ),
      ),
    );
  }
}

/// A chosen colour, as a small ringed dot at the end of a row. It shows the
/// real colour on purpose.
class ColorDot extends StatelessWidget {
  const ColorDot(this.color, {super.key});

  final Color color;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      width: isDesktop && DesktopExperience.of(context).isTv ? 38 : 28,
      height: isDesktop && DesktopExperience.of(context).isTv ? 38 : 28,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: palette.idleFillStrong, width: 1.5),
      ),
    );
  }
}

/// Opens a colour picker in a sheet; returns the saved colour, or null.
Future<Color?> showColorPickerSheet(
  BuildContext context, {
  required Color initialColor,
  required String title,
  bool enableAlpha = false,
}) =>
    showAppSheet<Color>(
      context,
      builder: (_) => _ColorPickerSheet(
        initialColor: initialColor,
        title: title,
        enableAlpha: enableAlpha,
      ),
    );

class _ColorPickerSheet extends StatefulWidget {
  const _ColorPickerSheet({
    required this.initialColor,
    required this.title,
    required this.enableAlpha,
  });

  final Color initialColor;
  final String title;
  final bool enableAlpha;

  @override
  State<_ColorPickerSheet> createState() => _ColorPickerSheetState();
}

class _ColorPickerSheetState extends State<_ColorPickerSheet> {
  late Color _color = widget.initialColor;

  @override
  Widget build(BuildContext context) {
    final gutter = AppSpace.gutter(context);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            SheetTitle(widget.title),
            Center(
              child: ColorPicker(
                pickerColor: _color,
                onColorChanged: (color) => setState(() => _color = color),
                enableAlpha: widget.enableAlpha,
                hexInputBar: true,
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(gutter, 0, gutter, AppSpace.xxl),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: PillButton(
                      label: tr('cancel'),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ),
                  const SizedBox(width: AppSpace.md),
                  Expanded(
                    child: PillButton(
                      label: tr('save'),
                      primary: true,
                      onPressed: () => Navigator.pop(context, _color),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A language's flag, at the size of a row icon.
class LanguageFlag extends StatelessWidget {
  const LanguageFlag(this.asset, {super.key});

  final String asset;

  @override
  Widget build(BuildContext context) => ClipOval(
        child: Image.asset(asset, width: 24, height: 24, fit: BoxFit.cover),
      );
}

/// One of a list of options, with a check at the end on the chosen one.
class SelectableRow extends StatelessWidget {
  const SelectableRow({
    required this.label,
    required this.selected,
    required this.onTap,
    this.subtitle,
    this.leading,
    super.key,
  });

  final String label;
  final String? subtitle;
  final Widget? leading;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Semantics(
      selected: selected,
      child: ListRow(
        label: label,
        subtitle: subtitle,
        leading: leading,
        showsNext: false,
        onTap: onTap,
        trailing: selected
            ? Icon(
                PhosphorIcons.check(PhosphorIconsStyle.bold),
                size: isDesktop && DesktopExperience.of(context).isTv ? 28 : 20,
                color: palette.foreground,
              )
            : null,
      ),
    );
  }
}
