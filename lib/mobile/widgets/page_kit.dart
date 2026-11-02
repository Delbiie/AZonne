import '../../desktop/platform.dart';
import '../../desktop/experience/desktop_experience.dart';
import '../../desktop/experience/adaptive_sheet.dart';
import '../../gamepad/pad_tap.dart';
import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../design/app_design.dart';
import '../../design/design_theme.dart';
import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../design/skeleton.dart';
import 'pill_button.dart';

/// The parts every pushed page is built from, in the TV's language: the
/// page colour behind everything, ink for what's chosen, muted text for
/// what's secondary, and never the accent.

/// A pushed page's bar: the page colour, the title in heavy type with an
/// optional kicker above it, and whatever sits beneath (a switch, chips).
class PageAppBar extends StatelessWidget implements PreferredSizeWidget {
  const PageAppBar({
    required this.title,
    this.kicker,
    this.actions,
    this.bottom,
    super.key,
  });

  final String title;
  final String? kicker;
  final List<Widget>? actions;
  final PreferredSizeWidget? bottom;

  @override
  Size get preferredSize => Size.fromHeight(
        (isDesktop && DesktopExperience.instance.isTv ? 80 : kToolbarHeight) +
            (bottom?.preferredSize.height ?? 0),
      );

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final kicker = this.kicker;
    final tv = isDesktop && DesktopExperience.of(context).isTv;
    final kind = AppDesign.of(context).kind;
    // Apple TV and Disney+ styles centre a pushed page's title, iOS-style
    // with a plain chevron back; the Netflix and Prime Video styles keep it
    // at the start in heavy type.
    final centered = kind == DesignKind.apple || kind == DesignKind.disney;
    final titleStyle = switch (kind) {
      DesignKind.apple => AppType.body.copyWith(
          fontFamily: AppType.semiBold,
          fontSize: 17,
          color: palette.foreground),
      DesignKind.disney => AppType.body.copyWith(
          fontFamily: AppType.bold,
          fontSize: 16,
          letterSpacing: .4,
          color: palette.foreground),
      DesignKind.netflix => AppType.sectionHeader.copyWith(
          fontFamily: AppType.bold, fontSize: 19, color: palette.foreground),
      _ => AppType.sectionHeader
          .copyWith(fontFamily: AppType.bold, color: palette.foreground),
    };
    final canPop = ModalRoute.of(context)?.impliesAppBarDismissal ?? false;
    return AppBar(
      toolbarHeight:
          isDesktop && DesktopExperience.of(context).isTv ? 80 : kToolbarHeight,
      leadingWidth: isDesktop && DesktopExperience.of(context).isTv ? 80 : null,
      backgroundColor: palette.page,
      surfaceTintColor: Colors.transparent,
      foregroundColor: palette.foreground,
      centerTitle: centered,
      // Flush with the back button; a root page keeps the page gutter.
      titleSpacing: centered
          ? null
          : canPop
              ? 0
              : AppSpace.gutter(context),
      leading: canPop && kind == DesignKind.apple
          ? IconButton(
              tooltip: MaterialLocalizations.of(context).backButtonTooltip,
              onPressed: () => Navigator.maybePop(context),
              icon: Icon(PhosphorIcons.caretLeft(PhosphorIconsStyle.bold),
                  size: 24),
            )
          : null,
      title: Column(
        crossAxisAlignment:
            centered ? CrossAxisAlignment.center : CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (kicker != null)
            Text(
              kicker.toUpperCase(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppType.kicker
                  .copyWith(color: palette.mutedText, fontSize: tv ? 16 : null),
            ),
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: tv ? titleStyle.copyWith(fontSize: 28) : titleStyle,
          ),
        ],
      ),
      actions: <Widget>[...?actions, const SizedBox(width: 4)],
      bottom: bottom,
    );
  }
}

/// A search field in a soft pill, the text centred in it; the clear button
/// shows once there is something to clear.
class SearchPill extends StatelessWidget {
  const SearchPill({
    required this.controller,
    required this.hint,
    required this.onChanged,
    this.onSubmitted,
    this.onClear,
    this.focusNode,
    this.searching = false,
    this.autofocus = false,
    super.key,
  });

  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onChanged;
  final ValueChanged<String>? onSubmitted;

  /// After the field is emptied; [onChanged] also hears the empty text.
  final VoidCallback? onClear;
  final FocusNode? focusNode;

  /// A small spinner in the clear button's place while results come in.
  final bool searching;
  final bool autofocus;

  static const height = 48.0;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final classic = AppDesign.of(context).isClassic;
    final tv = isDesktop && DesktopExperience.of(context).isTv;
    return Container(
      height: tv ? 60 : height,
      decoration: BoxDecoration(
        color: classic ? palette.idleFill : DesignComponents.at(context).field,
        borderRadius:
            BorderRadius.circular(classic ? AppRadii.hero : AppRadii.field),
      ),
      child: Row(
        children: <Widget>[
          const SizedBox(width: 14),
          Icon(
            PhosphorIcons.magnifyingGlass(),
            size: tv ? 26 : 20,
            color: palette.mutedText,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              autofocus: autofocus,
              expands: true,
              maxLines: null,
              minLines: null,
              textAlignVertical: TextAlignVertical.center,
              onChanged: onChanged,
              onSubmitted: onSubmitted,
              textInputAction: TextInputAction.search,
              style: AppType.body.copyWith(
                fontSize: tv ? 22 : 16,
                color: palette.foreground,
                // Figtree sits low in its line; even leading centres it.
                leadingDistribution: TextLeadingDistribution.even,
              ),
              decoration: InputDecoration(
                isCollapsed: true,
                // The theme pads fields for forms; this one is centred in
                // its pill instead.
                contentPadding: EdgeInsets.zero,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                hintText: hint,
                hintStyle: AppType.body.copyWith(
                  fontSize: tv ? 22 : 16,
                  color: palette.mutedText,
                  leadingDistribution: TextLeadingDistribution.even,
                ),
              ),
            ),
          ),
          ListenableBuilder(
            listenable: controller,
            builder: (context, _) {
              if (searching) {
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: palette.mutedText,
                    ),
                  ),
                );
              }
              if (controller.text.isEmpty) return const SizedBox(width: 8);
              return IconButton(
                tooltip: tr('clear'),
                color: palette.mutedText,
                iconSize: 18,
                onPressed: () {
                  controller.clear();
                  onChanged('');
                  onClear?.call();
                },
                icon: Icon(PhosphorIcons.xCircle(PhosphorIconsStyle.fill)),
              );
            },
          ),
        ],
      ),
    );
  }
}

/// One option of a [SegmentSwitch].
class Segment<T> {
  const Segment(this.value, this.label, {this.icon});

  final T value;
  final String label;
  final IconData? icon;
}

/// Two or three views of one page as one control, the chosen part filled
/// with ink.
class SegmentSwitch<T> extends StatelessWidget {
  const SegmentSwitch({
    required this.segments,
    required this.selected,
    required this.onChanged,
    super.key,
  });

  final List<Segment<T>> segments;
  final T selected;
  final ValueChanged<T> onChanged;

  static const height = 52.0;

  void _pick(T value) {
    if (value == selected) return;
    HapticFeedback.selectionClick();
    onChanged(value);
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final kind = AppDesign.of(context).kind;
    final tv = isDesktop && DesktopExperience.of(context).isTv;
    final controlHeight = tv ? 72.0 : height;
    switch (kind) {
      case DesignKind.apple:
        // An iOS segmented control: a grey track, the chosen part raised.
        return SizedBox(
          height: controlHeight,
          child: Center(
            child: Container(
              height: tv ? 60 : 36,
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                color: palette.dark
                    ? const Color(0x3D767680)
                    : const Color(0x1F767680),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Row(
                children: <Widget>[
                  for (final segment in segments)
                    Expanded(
                      child: Semantics(
                        button: true,
                        selected: segment.value == selected,
                        child: PadGestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _pick(segment.value),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            curve: Curves.easeOutCubic,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: segment.value == selected
                                  ? (palette.dark
                                      ? const Color(0xFF636366)
                                      : Colors.white)
                                  : const Color(0x00000000),
                              borderRadius: BorderRadius.circular(7),
                            ),
                            child: _SegmentLabel(
                              segment: segment,
                              color: palette.foreground,
                              size: 13,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      case DesignKind.prime:
      case DesignKind.disney:
      case DesignKind.netflix:
        // Text tabs: a bar under the chosen one (white; the Netflix style's
        // red bar sits above it, as on its details page).
        final netflix = kind == DesignKind.netflix;
        return SizedBox(
          height: controlHeight,
          child: DecoratedBox(
            decoration: BoxDecoration(
              border:
                  Border(bottom: BorderSide(color: palette.hairline, width: 1)),
            ),
            child: Row(
              children: <Widget>[
                for (final segment in segments)
                  Expanded(
                    child: Semantics(
                      button: true,
                      selected: segment.value == selected,
                      child: PadGestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => _pick(segment.value),
                        // Netflix: the red bar rides right on top of its
                        // label (no floating gap); the others underline
                        // on the hairline.
                        child: Column(
                          mainAxisAlignment: netflix
                              ? MainAxisAlignment.center
                              : MainAxisAlignment.spaceBetween,
                          children: <Widget>[
                            AnimatedContainer(
                              key: segment.value == selected
                                  ? const ValueKey<String>('segment-bar-top')
                                  : null,
                              duration: const Duration(milliseconds: 180),
                              height: netflix ? 4 : 3,
                              width:
                                  netflix && segment.value == selected ? 44 : 0,
                              decoration: const BoxDecoration(
                                color: Color(0xFFE50914),
                                borderRadius: BorderRadius.vertical(
                                    bottom: Radius.circular(2)),
                              ),
                            ),
                            if (netflix) const SizedBox(height: 4),
                            _SegmentLabel(
                              segment: kind == DesignKind.disney
                                  ? Segment<T>(segment.value,
                                      segment.label.toUpperCase(),
                                      icon: segment.icon)
                                  : segment,
                              color: segment.value == selected
                                  ? palette.foreground
                                  : palette.mutedText,
                              bold: segment.value == selected,
                              spacing: kind == DesignKind.disney ? 1.1 : null,
                            ),
                            if (!netflix)
                              AnimatedContainer(
                                duration: const Duration(milliseconds: 180),
                                height: 3,
                                width: !netflix && segment.value == selected
                                    ? 44
                                    : 0,
                                decoration: BoxDecoration(
                                  color: palette.foreground,
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      case DesignKind.classic:
        break;
    }
    return Container(
      height: controlHeight,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: palette.idleFill,
        borderRadius: BorderRadius.circular(AppRadii.chip),
      ),
      child: Row(
        children: <Widget>[
          for (final segment in segments)
            Expanded(
              child: Semantics(
                button: true,
                selected: segment.value == selected,
                child: PadGestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _pick(segment.value),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    decoration: BoxDecoration(
                      color: segment.value == selected
                          ? palette.focusFill
                          : const Color(0x00000000),
                      borderRadius: BorderRadius.circular(AppRadii.chip - 2),
                    ),
                    child: _SegmentLabel(
                      segment: segment,
                      color: segment.value == selected
                          ? palette.onFocus
                          : palette.secondaryText,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SegmentLabel extends StatelessWidget {
  const _SegmentLabel({
    required this.segment,
    required this.color,
    this.size = 15,
    this.bold = false,
    this.spacing,
  });

  final Segment<Object?> segment;
  final Color color;
  final double size;
  final bool bold;
  final double? spacing;

  @override
  Widget build(BuildContext context) {
    final icon = segment.icon;
    final tv = isDesktop && DesktopExperience.of(context).isTv;
    // Scales down rather than clipping at large text sizes.
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (icon != null) ...<Widget>[
            Icon(icon, size: tv ? 26 : 17, color: color),
            const SizedBox(width: 8),
          ],
          Text(
            segment.label,
            maxLines: 1,
            style: AppType.cardTitle.copyWith(
              fontSize: tv ? 22 : size,
              color: color,
              fontFamily: bold ? AppType.bold : null,
              letterSpacing: spacing,
            ),
          ),
        ],
      ),
    );
  }
}

/// A choice that fills with ink, with a check, when on.
class TogglePill extends StatelessWidget {
  const TogglePill({
    required this.label,
    required this.selected,
    required this.onTap,
    this.check = true,
    super.key,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  /// Whether a check marks the chosen pill; one-of-many rails leave it out.
  final bool check;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final foreground = selected ? palette.onFocus : palette.foreground;
    final marked = selected && check;
    void tap() {
      HapticFeedback.selectionClick();
      onTap();
    }

    return Semantics(
      button: true,
      selected: selected,
      label: label,
      onTap: tap,
      excludeSemantics: true,
      child: PadGestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: tap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Center(
            widthFactor: 1,
            child: Material(
              color: selected ? palette.focusFill : palette.idleFill,
              borderRadius: BorderRadius.circular(AppRadii.chip),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: tap,
                child: AnimatedPadding(
                  duration: const Duration(milliseconds: 160),
                  padding: EdgeInsetsDirectional.fromSTEB(
                    marked ? 11 : 15,
                    9,
                    15,
                    9,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      if (marked) ...<Widget>[
                        Icon(PhosphorIcons.check(),
                            size: 15, color: foreground),
                        const SizedBox(width: 5),
                      ],
                      Text(
                        label,
                        style: AppType.cardTitle.copyWith(
                          fontSize: 14,
                          color: foreground,
                        ),
                      ),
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
}

/// A small uppercase label over a group: muted, never the accent.
class KickerHeading extends StatelessWidget {
  const KickerHeading(this.label, {this.padding, this.trailing, super.key});

  final String label;
  final EdgeInsetsGeometry? padding;

  /// A count or an action at the end of the line.
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    final trailing = this.trailing;
    return Padding(
      padding: padding ??
          EdgeInsetsDirectional.fromSTEB(gutter, AppSpace.xl, gutter, 10),
      child: Semantics(
        header: true,
        child: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                label.toUpperCase(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppType.kicker.copyWith(
                  color: palette.mutedText,
                  fontSize: isDesktop && DesktopExperience.of(context).isTv
                      ? 18
                      : null,
                ),
              ),
            ),
            if (trailing != null) trailing,
          ],
        ),
      ),
    );
  }
}

/// Keeps a page's text to a reading column, centred, on screens wider than
/// [maxWidth]; on a phone it changes nothing.
class ReadableWidth extends StatelessWidget {
  const ReadableWidth({required this.child, this.maxWidth = 760, super.key});

  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: child,
        ),
      );
}

/// [ReadableWidth] for a run of slivers.
class SliverReadableWidth extends StatelessWidget {
  const SliverReadableWidth({
    required this.slivers,
    this.maxWidth = 760,
    super.key,
  });

  final List<Widget> slivers;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final side = ((MediaQuery.sizeOf(context).width - maxWidth) / 2)
        .clamp(0.0, double.infinity);
    return SliverPadding(
      padding: EdgeInsets.symmetric(horizontal: side),
      sliver: SliverMainAxisGroup(slivers: slivers),
    );
  }
}

/// A page, or part of one, with nothing to show: an icon in muted text, a
/// title, one line, and an optional pill to act on it.
class EmptyState extends StatelessWidget {
  const EmptyState({
    required this.icon,
    required this.title,
    this.message,
    this.actionLabel,
    this.actionIcon,
    this.onAction,
    super.key,
  });

  /// Something went wrong, with Retry when trying again could help.
  EmptyState.error({
    required String message,
    VoidCallback? onRetry,
    String? title,
    Key? key,
  }) : this(
          icon: PhosphorIcons.cloudSlash(),
          title: title ?? tr('something_went_wrong'),
          message: message,
          actionLabel: onRetry == null ? null : tr('retry'),
          actionIcon: PhosphorIcons.arrowClockwise(),
          onAction: onRetry,
          key: key,
        );

  final IconData icon;
  final String title;
  final String? message;
  final String? actionLabel;
  final IconData? actionIcon;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final message = this.message;
    final actionLabel = this.actionLabel;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 40, color: palette.mutedText),
              const SizedBox(height: AppSpace.lg),
              Text(
                title,
                textAlign: TextAlign.center,
                style: AppType.sectionHeader.copyWith(
                  fontFamily: AppType.bold,
                  color: palette.foreground,
                ),
              ),
              if (message != null) ...<Widget>[
                const SizedBox(height: AppSpace.sm),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: AppType.body.copyWith(color: palette.mutedText),
                ),
              ],
              if (actionLabel != null && onAction != null) ...<Widget>[
                const SizedBox(height: AppSpace.xl),
                PillButton(
                  label: actionLabel,
                  icon: actionIcon,
                  onPressed: onAction,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A row in a list of places to go or things to set: an icon in muted
/// text, a label in the text colour with an optional line under it, and a
/// value or a caret at the end.
class ListRow extends StatelessWidget {
  const ListRow({
    required this.label,
    this.icon,
    this.leading,
    this.subtitle,
    this.value,
    this.trailing,
    this.onTap,
    this.destructive = false,
    this.showsNext,
    this.leadingNumber,
    this.flush = false,
    this.badge,
    super.key,
  });

  final String label;
  final IconData? icon;

  /// A short note in a pill after the label, such as "Needs setup".
  final String? badge;

  /// A picture where the icon would be, such as a flag.
  final Widget? leading;

  /// A place in an order, in a soft circle where the icon would be.
  final int? leadingNumber;

  /// For a row inside something already within the page's margins.
  final bool flush;
  final String? subtitle;

  /// The current choice, in muted text before the caret.
  final String? value;

  /// In place of the value and caret.
  final Widget? trailing;
  final VoidCallback? onTap;

  /// Sign out, delete: the label in the theme's error colour.
  final bool destructive;

  /// A caret at the end; by default whenever the row can be pressed and has
  /// no [trailing].
  final bool? showsNext;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final tv = isDesktop && DesktopExperience.of(context).isTv;
    final gutter = AppSpace.gutter(context);
    final icon = this.icon;
    final leading = this.leading;
    final subtitle = this.subtitle;
    final value = this.value;
    final trailing = this.trailing;
    final labelColor =
        destructive ? Theme.of(context).colorScheme.error : palette.foreground;
    final next = showsNext ?? (onTap != null && trailing == null);
    return Semantics(
      button: onTap != null,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: tv ? 76 : 56),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: flush ? 0 : gutter,
              vertical: tv ? 16 : 10,
            ),
            child: Row(
              children: <Widget>[
                if (icon != null) ...<Widget>[
                  Icon(
                    icon,
                    size: tv ? 30 : 22,
                    color: destructive ? labelColor : palette.mutedText,
                  ),
                  const SizedBox(width: AppSpace.lg),
                ] else if (leading != null) ...<Widget>[
                  leading,
                  const SizedBox(width: AppSpace.lg),
                ] else if (leadingNumber case final number?) ...<Widget>[
                  Container(
                    width: 36,
                    height: 36,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: palette.idleFill,
                      shape: BoxShape.circle,
                    ),
                    child: Text(
                      '$number',
                      style: AppType.cardTitle.copyWith(
                        fontSize: 15,
                        color: palette.foreground,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpace.lg),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      if (badge == null)
                        Text(
                          label,
                          style: AppType.cardTitle.copyWith(
                            fontSize: tv ? 22 : 15,
                            height: 1.3,
                            color: labelColor,
                          ),
                        )
                      else
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: <Widget>[
                            Text(
                              label,
                              style: AppType.cardTitle.copyWith(
                                fontSize: tv ? 22 : 15,
                                height: 1.3,
                                color: labelColor,
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: Theme.of(context)
                                    .colorScheme
                                    .primary
                                    .withValues(alpha: .16),
                                borderRadius: BorderRadius.circular(99),
                              ),
                              child: Text(
                                badge!,
                                style: AppType.kicker.copyWith(
                                  fontSize: tv ? 15 : 10.5,
                                  color: palette.foreground,
                                ),
                              ),
                            ),
                          ],
                        ),
                      if (subtitle != null) ...<Widget>[
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          style: AppType.metadata.copyWith(
                            fontSize: tv ? 18 : 13,
                            height: 1.35,
                            color: palette.mutedText,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (trailing != null) ...<Widget>[
                  const SizedBox(width: AppSpace.md),
                  trailing,
                ] else if (value != null) ...<Widget>[
                  const SizedBox(width: AppSpace.md),
                  // Sized to itself, so it sits against the caret instead of
                  // taking half the row from the label.
                  // Narrow phones leave the label more, so a long German
                  // label breaks between words, not inside one.
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: MediaQuery.sizeOf(context).width *
                          (MediaQuery.sizeOf(context).width < 400 ? .3 : .4),
                    ),
                    child: Text(
                      value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.end,
                      style: AppType.body.copyWith(
                          color: palette.mutedText, fontSize: tv ? 20 : null),
                    ),
                  ),
                ],
                if (next) ...<Widget>[
                  const SizedBox(width: AppSpace.sm),
                  Icon(
                    Directionality.of(context) == TextDirection.rtl
                        ? PhosphorIcons.caretLeft()
                        : PhosphorIcons.caretRight(),
                    size: tv ? 24 : 16,
                    color: palette.mutedText,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A bottom sheet in the app's style: the raised page colour, rounded top
/// corners and a handle.
Future<T?> showAppSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool scrollControlled = true,
  bool useRootNavigator = true,
}) {
  final palette = AppPalette.of(context);
  final classic = AppDesign.of(context).isClassic;
  final parts = DesignComponents.at(context);
  return showAdaptiveSheet<T>(
    context: context,
    useRootNavigator: useRootNavigator,
    isScrollControlled: scrollControlled,
    useSafeArea: true,
    showDragHandle: classic || parts.sheetHandle,
    backgroundColor: classic ? palette.surface : parts.sheet,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadii.sheet)),
    ),
    builder: builder,
  );
}

/// Asks before doing something: the title, one line on what happens, and two
/// pills, [cancelLabel] soft and [confirmLabel] in ink (or the error colour
/// when [destructive]). True when confirmed, false when cancelled, null when
/// dismissed.
Future<bool?> showConfirmDialog(
  BuildContext context, {
  required String title,
  required String confirmLabel,
  String? message,
  String? cancelLabel,
  IconData? icon,
  bool destructive = false,
  bool barrierDismissible = true,
}) {
  return showDialog<bool>(
    context: context,
    barrierDismissible: barrierDismissible,
    builder: (dialogContext) {
      final palette = AppPalette.of(dialogContext);
      final colors = Theme.of(dialogContext).colorScheme;
      final classic = AppDesign.of(dialogContext).isClassic;
      if (AppDesign.of(dialogContext).kind == DesignKind.apple) {
        return AppleAlert(
          title: title,
          message: message,
          cancelLabel: cancelLabel ?? tr('cancel'),
          confirmLabel: confirmLabel,
          destructive: destructive,
        );
      }
      return Dialog(
        backgroundColor: classic
            ? palette.surface
            : DesignComponents.at(dialogContext).dialog,
        surfaceTintColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 28),
        shape: RoundedRectangleBorder(
          borderRadius:
              BorderRadius.circular(classic ? AppRadii.hero : AppRadii.dialog),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
              AppSpace.xl,
              AppSpace.xxl,
              AppSpace.xl,
              AppSpace.xl,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                if (icon != null) ...<Widget>[
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: destructive
                          ? colors.error.withValues(alpha: .12)
                          : palette.idleFill,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      icon,
                      size: 22,
                      color: destructive ? colors.error : palette.foreground,
                    ),
                  ),
                  const SizedBox(height: AppSpace.lg),
                ],
                Text(
                  title,
                  style: AppType.sectionHeader.copyWith(
                    fontFamily: AppType.bold,
                    color: palette.foreground,
                  ),
                ),
                if (message != null) ...<Widget>[
                  const SizedBox(height: AppSpace.sm),
                  Text(
                    message,
                    style: AppType.body.copyWith(color: palette.mutedText),
                  ),
                ],
                const SizedBox(height: AppSpace.xxl),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: PillButton(
                        label: cancelLabel ?? tr('cancel'),
                        onPressed: () => Navigator.pop(dialogContext, false),
                      ),
                    ),
                    const SizedBox(width: AppSpace.md),
                    Expanded(
                      child: PillButton(
                        label: confirmLabel,
                        primary: true,
                        destructive: destructive,
                        onPressed: () => Navigator.pop(dialogContext, true),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// A list's shape while it loads: [rows] rows, each a leading block and two
/// lines of text.
class ListSkeleton extends StatelessWidget {
  const ListSkeleton({
    this.introLines = 0,
    this.rows = 6,
    this.leadingWidth = 44,
    this.leadingHeight = 44,
    this.circle = false,
    this.padding,
    this.scrolls = false,
    super.key,
  });

  /// Lines of a paragraph above the rows, for pages that open with one.
  final int introLines;
  final int rows;

  /// Zero for rows with no leading block.
  final double leadingWidth;
  final double leadingHeight;
  final bool circle;
  final EdgeInsetsGeometry? padding;

  /// Whether it fills a page on its own, rather than sitting in a list.
  final bool scrolls;

  @override
  Widget build(BuildContext context) {
    final gutter = AppSpace.gutter(context);
    final column = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        for (var i = 0; i < introLines; i++)
          Padding(
            padding: EdgeInsets.only(
              top: i == 0 ? AppSpace.xs : 0,
              bottom: i == introLines - 1 ? AppSpace.xxl : AppSpace.sm,
            ),
            child: FractionallySizedBox(
              widthFactor: i == introLines - 1 ? .6 : 1,
              child: const SkeletonBlock.line(height: 13),
            ),
          ),
        for (var i = 0; i < rows; i++)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(
              children: <Widget>[
                if (leadingWidth > 0) ...<Widget>[
                  SkeletonBlock(
                    width: leadingWidth,
                    height: leadingHeight,
                    circle: circle,
                  ),
                  const SizedBox(width: AppSpace.lg),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      FractionallySizedBox(
                        widthFactor: i.isEven ? .62 : .48,
                        child: const SkeletonBlock.line(height: 14),
                      ),
                      const SizedBox(height: AppSpace.sm),
                      FractionallySizedBox(
                        widthFactor: i.isEven ? .38 : .44,
                        child: const SkeletonBlock.line(height: 11),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
    final padded = Padding(
      padding: padding ?? EdgeInsets.symmetric(horizontal: gutter),
      child: column,
    );
    return SkeletonPulse(
      child: scrolls
          ? SingleChildScrollView(
              physics: const NeverScrollableScrollPhysics(),
              child: padded,
            )
          : padded,
    );
  }
}

/// The Apple TV style's confirmation: an iOS alert, centred text over two
/// side-by-side text buttons split by hairlines, the confirming one in
/// semi-bold (red when it can't be undone).
class AppleAlert extends StatelessWidget {
  const AppleAlert({
    required this.title,
    required this.cancelLabel,
    required this.confirmLabel,
    this.message,
    this.destructive = false,
    super.key,
  });

  final String title;
  final String? message;
  final String cancelLabel;
  final String confirmLabel;
  final bool destructive;

  static const blue = Color(0xFF0A84FF);
  static const red = Color(0xFFFF453A);

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final message = this.message;
    final line = palette.foreground.withValues(alpha: .18);
    Widget button(String label, bool value, {bool strong = false}) => Expanded(
          child: InkWell(
            key: ValueKey<String>('alert-${value ? 'confirm' : 'cancel'}'),
            onTap: () => Navigator.pop(context, value),
            child: SizedBox(
              height: 48,
              child: Center(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: strong ? AppType.semiBold : AppType.regular,
                    fontSize: 17,
                    color: value && destructive ? red : blue,
                  ),
                ),
              ),
            ),
          ),
        );
    return Dialog(
      backgroundColor:
          palette.dark ? const Color(0xF22C2C2E) : const Color(0xF2F2F2F7),
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 52),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 300),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 18),
              child: Column(
                children: <Widget>[
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontFamily: AppType.semiBold,
                      fontSize: 17,
                      color: palette.foreground,
                    ),
                  ),
                  if (message != null) ...<Widget>[
                    const SizedBox(height: 4),
                    Text(
                      message,
                      textAlign: TextAlign.center,
                      style: AppType.body
                          .copyWith(fontSize: 13, color: palette.foreground),
                    ),
                  ],
                ],
              ),
            ),
            Divider(height: .5, thickness: .5, color: line),
            IntrinsicHeight(
              child: Row(
                children: <Widget>[
                  button(cancelLabel, false),
                  VerticalDivider(width: .5, thickness: .5, color: line),
                  button(confirmLabel, true, strong: true),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
