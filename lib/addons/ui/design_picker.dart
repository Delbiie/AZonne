import 'package:flutter/material.dart';
import '../../desktop/platform.dart';
import '../../desktop/experience/desktop_experience.dart';
import 'addon_kit.dart';
import '../../l10n/tx.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../design/app_design.dart';
import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../design/design_presets.dart';
import '../../mobile/widgets/page_kit.dart';
import '../addon_runtime.dart';
import '../addon_store.dart';

/// Turns on [design]: its preset add-on goes on top, the other presets off.
Future<void> chooseDesign(AppDesign design, {AddonStore? store}) =>
    (store ?? addonStore)
        .chooseDesign(DesignPresets.addonJson(design), DesignPresets.keys);

/// Settings ▸ Layout & design: the whole-app presets, each drawn as a small
/// sketch of its home page.
class DesignPickerScreen extends StatelessWidget {
  const DesignPickerScreen({this.store, super.key});
  final AddonStore? store;

  @override
  Widget build(BuildContext context) {
    final s = store ?? addonStore;
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    return Scaffold(
      backgroundColor: palette.page,
      appBar:
          PageAppBar(title: tx('Layout & design'), kicker: tx('Appearance')),
      body: ListenableBuilder(
        listenable: s,
        builder: (context, _) {
          final current = s.design;
          final top = s.enabled.where((a) => a.flixquest?.design != null);
          final fromOther =
              top.isNotEmpty && !DesignPresets.keys.contains(top.first.key);
          return ListView(
            padding: EdgeInsets.fromLTRB(gutter, AppSpace.md, gutter,
                MediaQuery.paddingOf(context).bottom + AppSpace.xxl),
            children: <Widget>[
              Text(
                tx('Each preset changes the whole app: tabs, the home page, cards, the details page, type, colours and motion. Presets are add-ons too: find them under Designs in Discover, and reorder or turn them off in Add-ons.'),
                style: AppType.metadata.copyWith(color: palette.mutedText),
              ),
              if (fromOther) ...<Widget>[
                const SizedBox(height: AppSpace.sm),
                Text(
                  tx('Now set by the add-on "{0}". Choosing a preset turns it off; it stays installed for Revert.',
                      [top.first.name]),
                  style:
                      AppType.metadata.copyWith(color: palette.secondaryText),
                ),
              ],
              if (s.previousFor(LookSlot.design) case final prev?) ...[
                const SizedBox(height: AppSpace.sm),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    key: const ValueKey<String>('design-revert'),
                    onPressed: () => s.revert(LookSlot.design),
                    icon: const Icon(Icons.undo_rounded),
                    label: Text(
                        tx('Revert to {0}', [addonDisplayName(prev.name)])),
                  ),
                ),
              ],
              const SizedBox(height: AppSpace.lg),
              for (final d in AppDesign.presets)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpace.md),
                  child: DesignPresetTile(
                    design: d,
                    selected: current.id == d.id,
                    onTap: () => chooseDesign(d, store: s),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class DesignPresetTile extends StatelessWidget {
  const DesignPresetTile({
    super.key,
    required this.design,
    required this.selected,
    required this.onTap,
  });

  final AppDesign design;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final accent = Theme.of(context).colorScheme.primary;
    return Semantics(
      button: true,
      selected: selected,
      label: design.labelText,
      child: Material(
        color: palette.raisedSurface,
        borderRadius: BorderRadius.circular(AppRadii.hero),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey<String>('design-${design.id}'),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(AppSpace.md),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadii.hero),
              border: Border.all(
                color: selected ? accent : Colors.transparent,
                width: 2,
              ),
            ),
            child: Row(
              children: <Widget>[
                DesignSketch(
                    design: design,
                    width: isDesktop
                        ? (DesktopExperience.of(context).isTv ? 280 : 210)
                        : 92),
                const SizedBox(width: AppSpace.lg),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(design.labelText,
                          style: AppType.cardTitle.copyWith(
                              color: palette.foreground,
                              fontSize: isDesktop &&
                                      DesktopExperience.of(context).isTv
                                  ? 24
                                  : 16)),
                      const SizedBox(height: 4),
                      Text(design.descriptionText,
                          style: AppType.metadata
                              .copyWith(color: palette.mutedText)),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpace.sm),
                Icon(
                  selected
                      ? PhosphorIcons.checkCircle(PhosphorIconsStyle.fill)
                      : PhosphorIcons.circle(),
                  color: selected ? accent : palette.mutedText,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A tiny phone drawing of a preset's home: its colours, hero, card shape
/// and tabs. Drawn, so no artwork or marks of anyone's.
class DesignSketch extends StatelessWidget {
  const DesignSketch({required this.design, this.width = 92, super.key});
  final AppDesign design;
  final double width;

  static const _colors = <String, (Color, Color, Color)>{
    'classic': (Color(0xFF161716), Color(0xFF2A2B2A), Color(0xFFF27C00)),
    'netflix': (Color(0xFF141414), Color(0xFF2F2F2F), Color(0xFFE50914)),
    'prime': (Color(0xFF0F171E), Color(0xFF1B2530), Color(0xFF1A98FF)),
    'apple': (Color(0xFF000000), Color(0xFF1C1C1E), Color(0xFFFFFFFF)),
    'disney': (Color(0xFF1A1D29), Color(0xFF353A4D), Color(0xFF0072D2)),
  };

  @override
  Widget build(BuildContext context) {
    final (bg, card, accent) = _colors[design.id] ?? _colors['classic']!;
    if (isDesktop) return _desktop(context, bg, card, accent);
    final h = width * 1.9;
    final r = (design.cardRadius ?? 4) / 3;
    Widget block(double w, double hh, Color c, [double rad = 2]) => Container(
          width: w,
          height: hh,
          decoration:
              BoxDecoration(color: c, borderRadius: BorderRadius.circular(rad)),
        );
    final pad = width * .07;
    final inner = width - pad * 2;
    final landscape = design.cards == CardShape.landscape;
    final cardW = landscape ? inner * .46 : inner * .3;
    final cardH = landscape ? cardW * 9 / 16 : cardW * 1.5;
    final heroH = switch (design.hero) {
      HeroStyle.card => inner * 1.1,
      HeroStyle.wide => inner * .56,
      HeroStyle.fullBleed => width * 1.0,
    };
    Widget row() => Padding(
          padding: EdgeInsets.only(left: pad, top: pad * .8),
          child: Row(children: <Widget>[
            for (var i = 0; i < 4; i++)
              Padding(
                padding: EdgeInsets.only(right: pad * .5),
                child: block(cardW, cardH, card, r),
              ),
          ]),
        );
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: width,
        height: h,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: <Color>[design.wash?.$1 ?? bg, design.wash?.$2 ?? bg],
          ),
          border: Border.all(color: const Color(0x33FFFFFF)),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Stack(children: <Widget>[
          // A sketch: the hero and rows run past the edges, as they do on
          // the real page; the rounded clip above cuts them off.
          OverflowBox(
            alignment: AlignmentDirectional.topStart,
            maxWidth: double.infinity,
            maxHeight: double.infinity,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                if (design.nav == NavStyle.top)
                  Padding(
                    padding: EdgeInsets.fromLTRB(pad, pad, pad, 0),
                    child: Row(children: <Widget>[
                      block(inner * .2, 3, Colors.white),
                      SizedBox(width: pad * .6),
                      block(inner * .16, 3, const Color(0x80FFFFFF)),
                      SizedBox(width: pad * .6),
                      block(inner * .16, 3, const Color(0x80FFFFFF)),
                    ]),
                  ),
                if (design.hero == HeroStyle.fullBleed)
                  Container(
                    width: width,
                    height: heroH,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: <Color>[const Color(0xFF5A5F6A), bg],
                      ),
                    ),
                    alignment: Alignment.bottomLeft,
                    padding: EdgeInsets.all(pad),
                    child: block(inner * .4, 6, Colors.white, 3),
                  )
                else
                  Padding(
                    padding: EdgeInsets.fromLTRB(pad, pad, 0, 0),
                    child: Row(children: <Widget>[
                      block(design.hero == HeroStyle.wide ? inner * .88 : inner,
                          heroH, const Color(0xFF4A4E58), r * 1.5),
                      if (design.hero == HeroStyle.wide) ...<Widget>[
                        SizedBox(width: pad * .5),
                        block(inner * .2, heroH, const Color(0xFF3A3E48), r),
                      ],
                    ]),
                  ),
                if (design.brandTiles)
                  Padding(
                    padding: EdgeInsets.only(left: pad, top: pad * .8),
                    child: Row(children: <Widget>[
                      for (var i = 0; i < 4; i++)
                        Padding(
                          padding: EdgeInsets.only(right: pad * .4),
                          child: Container(
                            width: inner * .22,
                            height: inner * .13,
                            decoration: BoxDecoration(
                              color: card,
                              borderRadius: BorderRadius.circular(2),
                              border: Border.all(
                                  color: const Color(0x66FFFFFF), width: .6),
                            ),
                          ),
                        ),
                    ]),
                  ),
                row(),
                row(),
              ],
            ),
          ),
          if (design.nav != NavStyle.top)
            Positioned(
              left: design.nav == NavStyle.floating ? pad : 0,
              right: design.nav == NavStyle.floating ? pad : 0,
              bottom: design.nav == NavStyle.floating ? pad : 0,
              child: Container(
                height: width * .13,
                decoration: BoxDecoration(
                  color: design.nav == NavStyle.floating
                      ? const Color(0xCC2C2C2E)
                      : bg.withValues(alpha: .95),
                  borderRadius: BorderRadius.circular(
                      design.nav == NavStyle.floating ? 99 : 0),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: <Widget>[
                    for (var i = 0; i < 5; i++)
                      Container(
                        width: 5,
                        height: 5,
                        decoration: BoxDecoration(
                          color: i == 0 ? accent : const Color(0x80FFFFFF),
                          shape: design.nav == NavStyle.iconsOnly
                              ? BoxShape.circle
                              : BoxShape.rectangle,
                        ),
                      ),
                  ],
                ),
              ),
            ),
        ]),
      ),
    );
  }

  Widget _desktop(BuildContext context, Color bg, Color card, Color accent) {
    final tv = DesktopExperience.of(context).isTv;
    return Semantics(
        label: '${design.labelText}, Vorschau für ${tv ? 'TV' : 'PC'}',
        child: SizedBox(
            width: width,
            height: width * 9 / 16,
            child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: ColoredBox(
                    color: bg,
                    child: Row(children: [
                      Container(
                          width: width * (tv ? .08 : .18),
                          color: card.withValues(alpha: .6),
                          padding: EdgeInsets.symmetric(vertical: width * .06),
                          child: Column(
                              mainAxisAlignment: MainAxisAlignment.spaceAround,
                              children: [
                                for (var i = 0; i < 6; i++)
                                  Container(
                                      height: 3,
                                      width: width * (tv ? .025 : .10),
                                      color: i == 0 ? accent : Colors.white38)
                              ])),
                      Expanded(
                          child: Padding(
                              padding: EdgeInsets.all(width * .035),
                              child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Expanded(
                                        flex: 5,
                                        child: DecoratedBox(
                                            decoration: BoxDecoration(
                                                borderRadius:
                                                    BorderRadius.circular(
                                                        design.cardRadius == null
                                                            ? 4
                                                            : design.cardRadius! /
                                                                2),
                                                gradient:
                                                    LinearGradient(colors: [
                                                  bg,
                                                  Color.lerp(card, accent, .25)!
                                                ])),
                                            child: Align(
                                                alignment: Alignment.bottomLeft,
                                                child: Padding(
                                                    padding: EdgeInsets.all(
                                                        width * .035),
                                                    child: Column(
                                                        mainAxisSize:
                                                            MainAxisSize.min,
                                                        crossAxisAlignment:
                                                            CrossAxisAlignment
                                                                .start,
                                                        children: [
                                                          Container(
                                                              width:
                                                                  width * .25,
                                                              height: 4,
                                                              color:
                                                                  Colors.white),
                                                          const SizedBox(
                                                              height: 5),
                                                          Container(
                                                              width:
                                                                  width * .12,
                                                              height: 9,
                                                              decoration: BoxDecoration(
                                                                  color: design.id ==
                                                                              'netflix' ||
                                                                          design.id ==
                                                                              'prime'
                                                                      ? Colors
                                                                          .white
                                                                      : accent,
                                                                  borderRadius:
                                                                      BorderRadius
                                                                          .circular(
                                                                              2)))
                                                        ]))))),
                                    if (design.brandTiles)
                                      Padding(
                                          padding:
                                              const EdgeInsets.only(top: 4),
                                          child: Row(children: [
                                            for (var i = 0; i < 5; i++)
                                              Expanded(
                                                  child: Container(
                                                      height: 8,
                                                      margin: const EdgeInsets
                                                          .symmetric(
                                                          horizontal: 1),
                                                      color: card))
                                          ])),
                                    const SizedBox(height: 5),
                                    for (var row = 0; row < (tv ? 1 : 2); row++)
                                      Expanded(
                                          flex: 2,
                                          child: Padding(
                                              padding: const EdgeInsets.only(
                                                  bottom: 3),
                                              child: Row(children: [
                                                for (var i = 0;
                                                    i < (tv ? 8 : 12);
                                                    i++)
                                                  Expanded(
                                                      child: Container(
                                                          margin:
                                                              const EdgeInsets.only(
                                                                  right: 2),
                                                          decoration: BoxDecoration(
                                                              color: i == 1 && tv
                                                                  ? Color.lerp(
                                                                      card,
                                                                      accent,
                                                                      .35)
                                                                  : card,
                                                              borderRadius:
                                                                  BorderRadius.circular(
                                                                      2),
                                                              border: i == 1 && tv
                                                                  ? Border.all(
                                                                      color: Colors
                                                                          .white,
                                                                      width: 1)
                                                                  : null)))
                                              ]))),
                                  ]))),
                    ])))));
  }
}
