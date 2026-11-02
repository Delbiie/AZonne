import '../../l10n/tx.dart';
import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../design/app_design.dart';
import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';

/// A row's title, with "See all ›" at the end when there is more to see.
class SectionHeader extends StatelessWidget {
  const SectionHeader({
    required this.title,
    this.onSeeAll,
    this.kicker,
    this.onPlayAll,
    super.key,
  });

  final String title;

  /// A small label over the title, such as which kind a genre row is.
  final String? kicker;
  final VoidCallback? onSeeAll;

  /// "Play all" for a playlist row: everything on it, in order.
  final VoidCallback? onPlayAll;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    final onSeeAll = this.onSeeAll;
    final style = AppDesign.of(context).rowTitle;
    if (style == RowTitleStyle.bold) {
      // Big and heavy, the caret right after the title.
      final caret = Icon(
        Directionality.of(context) == TextDirection.rtl
            ? PhosphorIcons.caretLeft(PhosphorIconsStyle.bold)
            : PhosphorIcons.caretRight(PhosphorIconsStyle.bold),
        size: 16,
        color: palette.foreground,
      );
      return Padding(
        padding: EdgeInsetsDirectional.fromSTEB(
            gutter, 0, gutter, AppSpace.headerGap),
        child: Semantics(
          header: true,
          child: InkWell(
            onTap: onSeeAll,
            child: Row(
              children: <Widget>[
                Flexible(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.sectionHeader.copyWith(
                      color: palette.foreground,
                      fontFamily: AppType.bold,
                      fontSize: 19,
                      height: 1.2,
                    ),
                  ),
                ),
                if (onSeeAll != null) ...<Widget>[
                  const SizedBox(width: 4),
                  Semantics(label: tr('see_all'), child: caret),
                ],
                if (onPlayAll case final play?) ...<Widget>[
                  const Spacer(),
                  PlayAllChip(onPressed: play),
                ],
              ],
            ),
          ),
        ),
      );
    }
    if (style == RowTitleStyle.small) {
      return Padding(
        padding: EdgeInsetsDirectional.fromSTEB(
            gutter, 0, onSeeAll == null ? gutter : gutter - 8, 6),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.sectionHeader.copyWith(
                    color: palette.foreground,
                    fontSize: 15,
                    height: 1.2,
                  ),
                ),
              ),
            ),
            if (onPlayAll case final play?) PlayAllChip(onPressed: play),
            if (onSeeAll != null)
              InkWell(
                onTap: onSeeAll,
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  child: Text(
                    tr('see_all'),
                    style: AppType.metadata.copyWith(
                      color: palette.mutedText,
                      fontSize: 12,
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    }
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        gutter,
        0,
        onSeeAll == null ? gutter : gutter - 8,
        AppSpace.headerGap,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: <Widget>[
          Expanded(
            child: Semantics(
              header: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (kicker case final kicker?)
                    Text(
                      kicker.toUpperCase(),
                      style: AppType.kicker.copyWith(
                        color: palette.mutedText,
                        fontSize: 10,
                      ),
                    ),
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.sectionHeader.copyWith(
                      color: palette.foreground,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (onPlayAll case final play?) PlayAllChip(onPressed: play),
          if (onSeeAll != null)
            InkWell(
              onTap: onSeeAll,
              borderRadius: BorderRadius.circular(AppRadii.button),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      tr('see_all'),
                      style: AppType.metadata.copyWith(
                        color: palette.mutedText,
                        fontFamily: AppType.semiBold,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(width: 2),
                    Icon(
                      Directionality.of(context) == TextDirection.rtl
                          ? PhosphorIcons.caretLeft()
                          : PhosphorIcons.caretRight(),
                      size: 14,
                      color: palette.mutedText,
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The small "Play all" pill on a playlist's header.
class PlayAllChip extends StatelessWidget {
  const PlayAllChip({required this.onPressed, super.key});
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Semantics(
      button: true,
      label: tx('Play all'),
      excludeSemantics: true,
      child: InkWell(
        key: const ValueKey<String>('play-all'),
        onTap: onPressed,
        borderRadius: BorderRadius.circular(AppRadii.button),
        child: Container(
          margin: const EdgeInsetsDirectional.only(start: 8, end: 4),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: palette.foreground.withValues(alpha: .1),
            borderRadius: BorderRadius.circular(AppRadii.button),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(PhosphorIcons.play(PhosphorIconsStyle.fill),
                  size: 13, color: palette.foreground),
              const SizedBox(width: 4),
              Text(
                tx('Play all'),
                style: AppType.metadata.copyWith(
                  color: palette.foreground,
                  fontFamily: AppType.semiBold,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
