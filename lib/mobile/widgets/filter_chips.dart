import '../../gamepad/pad_tap.dart';
import '../../desktop/platform.dart';
import '../../desktop/experience/desktop_experience.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../design/app_design.dart';
import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';

/// One of Home's chips: a filter that stays selected, or an action such as
/// Live TV or Categories that opens something.
class FilterChipSpec {
  const FilterChipSpec({
    required this.label,
    required this.onTap,
    this.selected = false,
    this.dropdown = false,
    this.icon,
    this.iconOnly = false,
  });

  final String label;

  /// Only the icon shows (the Netflix style's ⓧ); [label] is read out.
  final bool iconOnly;
  final VoidCallback onTap;
  final bool selected;

  /// Opens a list (Categories ▾).
  final bool dropdown;
  final IconData? icon;
}

/// Home's filter row: pills that fill with ink when selected, the way the
/// TV lights its focused chip.
class FilterChips extends StatelessWidget {
  const FilterChips({required this.chips, this.padding, super.key});

  final List<FilterChipSpec> chips;

  /// The row's ends; the page gutter when null.
  final EdgeInsetsGeometry? padding;

  /// The row's height: the pill's own 34 dp inside a 48 dp target.
  static const height = 48.0;
  static const pillHeight = 34.0;

  @override
  Widget build(BuildContext context) {
    final gutter = AppSpace.gutter(context);
    return SizedBox(
      height: height,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: padding ?? EdgeInsets.symmetric(horizontal: gutter),
        itemCount: chips.length,
        separatorBuilder: (_, __) => const SizedBox(width: AppSpace.sm),
        itemBuilder: (context, index) => ChoicePill(spec: chips[index]),
      ),
    );
  }
}

/// One pill: a filter that stays selected, or an action. Laid out by
/// [FilterChips] in a row, or on its own in a wrap of choices.
class ChoicePill extends StatelessWidget {
  const ChoicePill({required this.spec, super.key});

  final FilterChipSpec spec;

  void _tap() {
    HapticFeedback.selectionClick();
    spec.onTap();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final tv = isDesktop && DesktopExperience.of(context).isTv;
    final kind = AppDesign.of(context).kind;
    final selected = spec.selected;
    // Each design's chip: the app's ink-filled pill; outlined ones in the
    // Netflix and Disney+ styles; squarer filled ones in the Prime Video
    // style; grey capsules in the Apple TV style.
    final outlined = kind == DesignKind.netflix || kind == DesignKind.disney;
    final Color fill;
    final Color foreground;
    BorderSide side = BorderSide.none;
    switch (kind) {
      case DesignKind.netflix:
        fill = selected
            ? palette.foreground.withValues(alpha: .16)
            : const Color(0x00000000);
        foreground = palette.foreground;
        side = BorderSide(
            color: palette.foreground.withValues(alpha: selected ? .85 : .45));
      case DesignKind.disney:
        fill = selected ? palette.focusFill : const Color(0x00000000);
        foreground = selected ? palette.onFocus : palette.foreground;
        side = BorderSide(
            color: palette.foreground.withValues(alpha: selected ? 0 : .4));
      default:
        fill = selected ? palette.focusFill : palette.idleFill;
        foreground = selected ? palette.onFocus : palette.foreground;
    }
    final icon = spec.icon;
    final iconOnly = spec.iconOnly && icon != null;
    return Semantics(
      button: true,
      selected: selected,
      label: spec.label,
      onTap: _tap,
      excludeSemantics: true,
      child: PadGestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _tap,
        child: SizedBox(
          height: FilterChips.height,
          child: Center(
            widthFactor: 1,
            child: SizedBox(
              height: tv ? 44 : FilterChips.pillHeight,
              width: iconOnly ? (tv ? 44 : FilterChips.pillHeight) : null,
              child: Material(
                color: fill,
                shape: iconOnly
                    ? CircleBorder(side: side)
                    : RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppRadii.chip),
                        side: outlined ? side : BorderSide.none,
                      ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: _tap,
                  child: iconOnly
                      ? Icon(icon, size: tv ? 22 : 16, color: foreground)
                      : Padding(
                          padding: EdgeInsetsDirectional.fromSTEB(
                            icon == null ? 14 : 11,
                            0,
                            spec.dropdown ? 10 : 14,
                            0,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              if (icon != null) ...<Widget>[
                                Icon(icon,
                                    size: tv ? 22 : 16, color: foreground),
                                const SizedBox(width: 6),
                              ],
                              Text(
                                spec.label,
                                style: TextStyle(
                                  fontFamily: AppType.semiBold,
                                  fontSize: tv ? 18 : 14,
                                  height: 1.1,
                                  color: foreground,
                                ),
                              ),
                              if (spec.dropdown) ...<Widget>[
                                const SizedBox(width: 4),
                                Icon(PhosphorIcons.caretDown(),
                                    size: tv ? 20 : 14, color: foreground),
                              ],
                            ],
                          ),
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
