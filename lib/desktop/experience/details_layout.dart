import 'package:flutter/material.dart';

import '../../design/app_design.dart';
import '../../design/app_palette.dart';
import 'desktop_experience.dart';
import 'streaming_tokens.dart';

/// A short summary with an explicit, keyboard/controller reachable disclosure.
class DesktopSynopsis extends StatelessWidget {
  const DesktopSynopsis(
      {required this.text,
      required this.expanded,
      required this.onToggle,
      required this.moreLabel,
      required this.lessLabel,
      super.key});
  final String text, moreLabel, lessLabel;
  final bool expanded;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final tv = DesktopExperience.of(context).isTv;
    final style = Theme.of(context).textTheme.bodyMedium!.copyWith(
        color: AppPalette.of(context).secondaryText,
        fontSize: tv ? 20 : 14,
        height: 1.4);
    return LayoutBuilder(builder: (context, box) {
      final painter = TextPainter(
          text: TextSpan(text: text, style: style),
          maxLines: 3,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context))
        ..layout(maxWidth: box.maxWidth);
      final overflows = painter.didExceedMaxLines;
      painter.dispose();
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        AnimatedSize(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : DesktopExperience.duration,
            alignment: Alignment.topLeft,
            child: Text(text,
                style: style,
                maxLines: expanded ? null : 3,
                overflow: expanded ? null : TextOverflow.ellipsis)),
        if (overflows || expanded)
          TextButton.icon(
              onPressed: onToggle,
              style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  minimumSize: Size(0, tv ? 48 : 28),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap),
              icon: Icon(expanded ? Icons.expand_less : Icons.expand_more,
                  size: tv ? 24 : 18),
              label: Text(expanded ? lessLabel : moreLabel,
                  style: TextStyle(fontSize: tv ? 18 : 13))),
      ]);
    });
  }
}

/// One scroll surface for title information, with navigation always reachable.
/// The artwork is a backdrop to the information, never a screen above it.
class DesktopDetailsLayout extends StatelessWidget {
  const DesktopDetailsLayout(
      {required this.title, required this.slivers, this.controller, super.key});
  final String title;
  final List<Widget> slivers;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) {
    final tv = DesktopExperience.of(context).isTv;
    final palette = AppPalette.of(context);
    return SafeArea(
      bottom: false,
      child: Column(children: [
        Container(
          key: const ValueKey('desktop-details-navigation'),
          height: tv ? 68 : 48,
          padding: EdgeInsets.symmetric(horizontal: tv ? 24 : 12),
          decoration: BoxDecoration(
              color: palette.page,
              border: Border(bottom: BorderSide(color: palette.hairline))),
          child: Row(children: [
            TextButton.icon(
              key: const ValueKey('desktop-details-back'),
              onPressed: () => Navigator.of(context).maybePop(),
              icon: Icon(Icons.arrow_back_rounded, size: tv ? 28 : 20),
              label: Text(MaterialLocalizations.of(context).backButtonTooltip,
                  style: TextStyle(fontSize: tv ? 20 : 14)),
              style: TextButton.styleFrom(
                  foregroundColor: palette.foreground,
                  minimumSize: Size(tv ? 124 : 92, tv ? 56 : 40)),
            ),
            const SizedBox(width: 16),
            Expanded(
                child: Text(title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: palette.mutedText, fontSize: tv ? 19 : 13))),
            const DesktopModeButton(),
          ]),
        ),
        Expanded(
            child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(scrollbars: !tv),
          child: CustomScrollView(
            key: const ValueKey('desktop-details-scroll'),
            controller: controller,
            slivers: [
              ...slivers,
              const SliverToBoxAdapter(child: SizedBox(height: 48))
            ],
          ),
        )),
      ]),
    );
  }
}

class DesktopDetailsHero extends StatelessWidget {
  const DesktopDetailsHero(
      {required this.artwork, required this.summary, this.poster, super.key});
  final Widget artwork;
  final Widget summary;
  final Widget? poster;

  @override
  Widget build(BuildContext context) {
    final tv = DesktopExperience.of(context).isTv;
    final palette = AppPalette.of(context);
    final design = AppDesign.of(context);
    final tokens = StreamingTokens.of(design);
    return LayoutBuilder(builder: (context, constraints) {
      final width = constraints.maxWidth;
      final inset = tv ? 36.0 : 24.0;
      final showPoster = !tv && width >= 980 && poster != null;
      final summaryWidth = width < 820
          ? width
          : (width * (tv ? .64 : .58)).clamp(520.0, tv ? 1080.0 : 880.0);
      return AnimatedSize(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : DesktopExperience.duration,
        alignment: Alignment.topCenter,
        child: Container(
          key: const ValueKey('desktop-details-hero'),
          margin: EdgeInsets.all(tokens.heroInset == 0 ? 0 : (tv ? 20 : 16)),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
              color: palette.surface,
              borderRadius: BorderRadius.circular(
                  tokens.heroInset == 0 ? 0 : tokens.cardRadius)),
          child: Stack(children: [
            Positioned.fill(
                child: ExcludeSemantics(child: IgnorePointer(child: artwork))),
            Positioned.fill(
                child: DecoratedBox(
                    decoration: BoxDecoration(
                        gradient: LinearGradient(
                            begin: Alignment.centerLeft,
                            end: Alignment.centerRight,
                            colors: [
                  palette.page,
                  palette.page.withValues(alpha: .97),
                  palette.page.withValues(alpha: .80),
                  palette.page.withValues(alpha: .12)
                ],
                            stops: const [
                  0,
                  .24,
                  .52,
                  1
                ])))),
            Positioned.fill(
                child: DecoratedBox(
                    decoration: BoxDecoration(
                        gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                  Colors.transparent,
                  palette.page.withValues(alpha: .1),
                  palette.page
                ],
                            stops: const [
                  0,
                  .60,
                  1
                ])))),
            Padding(
              padding: EdgeInsets.all(inset),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: tv ? 300 : 260),
                child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      if (showPoster) ...[
                        SizedBox(
                            width: 152,
                            height: 228,
                            child: ClipRRect(
                                borderRadius:
                                    BorderRadius.circular(tokens.cardRadius),
                                child: poster!)),
                        const SizedBox(width: 28),
                      ],
                      Flexible(
                          child: ConstrainedBox(
                              constraints: BoxConstraints(
                                  maxWidth: summaryWidth -
                                      (showPoster ? 180 : 0) -
                                      inset * 2),
                              child: summary)),
                    ]),
              ),
            ),
          ]),
        ),
      );
    });
  }
}

/// Shared by TMDB and add-on titles. A section change never hides navigation.
class DesktopDetailsTabs extends SliverPersistentHeaderDelegate {
  const DesktopDetailsTabs(
      {required this.tabs,
      required this.selected,
      required this.onSelected,
      required this.tv});
  final List<(String, String)> tabs;
  final String selected;
  final ValueChanged<String> onSelected;
  final bool tv;
  @override
  double get minExtent => tv ? 72 : 56;
  @override
  double get maxExtent => minExtent;
  @override
  Widget build(
      BuildContext context, double shrinkOffset, bool overlapsContent) {
    final palette = AppPalette.of(context);
    final kind = AppDesign.of(context).kind;
    final accent = Theme.of(context).colorScheme.primary;
    return Material(
        color: palette.page,
        child: Container(
          height: maxExtent,
          decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: palette.hairline))),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.symmetric(horizontal: tv ? 36 : 24),
            child: Row(children: [
              for (final (id, label) in tabs)
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: Semantics(
                    selected: id == selected,
                    button: true,
                    child: TextButton(
                      key: ValueKey('desktop-details-tab-$id'),
                      onPressed: () => onSelected(id),
                      style: TextButton.styleFrom(
                        foregroundColor: id == selected
                            ? palette.foreground
                            : palette.mutedText,
                        backgroundColor:
                            id == selected && kind == DesignKind.classic
                                ? palette.idleFill
                                : Colors.transparent,
                        minimumSize: Size(tv ? 140 : 100, tv ? 60 : 44),
                        padding: EdgeInsets.symmetric(horizontal: tv ? 20 : 14),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(
                                kind == DesignKind.classic ||
                                        kind == DesignKind.apple
                                    ? 12
                                    : 4)),
                      ),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        decoration: BoxDecoration(
                            border: kind == DesignKind.netflix
                                ? Border(
                                    top: BorderSide(
                                        color: id == selected
                                            ? accent
                                            : Colors.transparent,
                                        width: 3))
                                : Border(
                                    bottom: BorderSide(
                                        color: id == selected &&
                                                kind != DesignKind.classic
                                            ? palette.foreground
                                            : Colors.transparent,
                                        width: 2))),
                        child: Text(
                            kind == DesignKind.disney
                                ? label.toUpperCase()
                                : label,
                            style: TextStyle(
                                fontSize: tv ? 22 : 15,
                                fontWeight: id == selected
                                    ? FontWeight.w700
                                    : FontWeight.w500)),
                      ),
                    ),
                  ),
                )
            ]),
          ),
        ));
  }

  @override
  bool shouldRebuild(DesktopDetailsTabs oldDelegate) =>
      selected != oldDelegate.selected ||
      tv != oldDelegate.tv ||
      tabs != oldDelegate.tabs;
}
