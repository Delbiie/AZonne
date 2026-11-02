// 4.7.0 A5: settings-style pages on a wide (PC) window use the width: a
// category list on the left (click or select to jump there, the one in view
// is highlighted) and the groups in two balanced columns. Below the wide
// breakpoint [WideSections.isWide] is false and pages keep their phone and
// tablet layout.
import 'package:flutter/material.dart';

import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import 'settings_kit.dart';

class WideSection {
  const WideSection({
    required this.title,
    required this.child,
    this.icon,
    this.weight = 4,
  });

  /// A settings group as a section, weighted by its row count.
  factory WideSection.group(SettingsGroup g, {IconData? icon}) => WideSection(
        title: g.title,
        icon: icon,
        weight: g.children.length + 1,
        child: g,
      );

  final String title;
  final IconData? icon;
  final Widget child;

  /// Roughly how tall the section is (rows), to balance the two columns.
  final int weight;
}

class WideSections extends StatefulWidget {
  const WideSections({
    required this.sections,
    this.header,
    this.navHeader,
    this.columns = 2,
    super.key,
  });

  final List<WideSection> sections;

  /// Above the groups, full content width (a search box, a hero).
  final Widget? header;

  /// Above the category list (a logo, a version line).
  final Widget? navHeader;

  /// 2: balanced columns when the content is wide enough (three on an
  /// ultrawide); 1: one readable column.
  final int columns;

  static const navWidth = 248.0;

  /// Whether pages should use the wide layout at [context].
  static bool isWide(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= AppBreakpoints.wide;

  /// Splits [weights] into [k] runs in reading order (left column first)
  /// with heights as even as possible. Returns where each column starts.
  static List<int> splitInto(List<int> weights, int k) {
    final n = weights.length;
    if (k <= 1 || n < 2) return <int>[0];
    k = k > n ? n : k;
    // Minimise the tallest column (n is small: a dozen groups at most).
    final pre = <int>[0];
    for (final w in weights) {
      pre.add(pre.last + w);
    }
    int sum(int a, int b) => pre[b] - pre[a];
    // best[j][i]: smallest max height putting the first i into j columns.
    const inf = 1 << 30;
    final best = List.generate(k + 1, (_) => List<int>.filled(n + 1, inf));
    final cut = List.generate(k + 1, (_) => List<int>.filled(n + 1, 0));
    best[0][0] = 0;
    for (var j = 1; j <= k; j++) {
      for (var i = 1; i <= n; i++) {
        for (var p = j - 1; p < i; p++) {
          if (best[j - 1][p] == inf) continue;
          final h = best[j - 1][p] > sum(p, i) ? best[j - 1][p] : sum(p, i);
          if (h < best[j][i]) {
            best[j][i] = h;
            cut[j][i] = p;
          }
        }
      }
    }
    final starts = <int>[];
    var i = n;
    for (var j = k; j >= 1; j--) {
      final p = cut[j][i];
      starts.insert(0, p);
      i = p;
    }
    return starts;
  }

  @override
  State<WideSections> createState() => _WideSectionsState();
}

class _WideSectionsState extends State<WideSections> {
  final ScrollController _scroll = ScrollController();
  final GlobalKey _viewport = GlobalKey();
  List<GlobalKey> _keys = <GlobalKey>[];
  int _active = 0;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _syncKeys() {
    if (_keys.length != widget.sections.length) {
      _keys = <GlobalKey>[
        for (var i = 0; i < widget.sections.length; i++) GlobalKey()
      ];
      if (_active >= _keys.length) _active = 0;
    }
  }

  Future<void> _jump(int i) async {
    setState(() => _active = i);
    final ctx = _keys[i].currentContext;
    if (ctx == null) return;
    await Scrollable.ensureVisible(ctx,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic);
  }

  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0 || n is! ScrollUpdateNotification) return false;
    final vp = _viewport.currentContext?.findRenderObject() as RenderBox?;
    if (vp == null) return false;
    final top = vp.localToGlobal(Offset.zero).dy;
    var best = _active;
    var bestY = double.negativeInfinity;
    for (var i = 0; i < _keys.length; i++) {
      final box = _keys[i].currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.attached) continue;
      final y = box.localToGlobal(Offset.zero).dy - top;
      // The section nearest above the top third of the view.
      if (y <= vp.size.height / 3 && y > bestY) {
        bestY = y;
        best = i;
      }
    }
    if (best != _active) setState(() => _active = best);
    return false;
  }

  @override
  Widget build(BuildContext context) {
    _syncKeys();
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    final bottom = MediaQuery.paddingOf(context).bottom;
    Widget section(int i) => Padding(
          key: _keys[i],
          padding: const EdgeInsets.only(bottom: AppSpace.lg),
          child: widget.sections[i].child,
        );
    return Row(
      key: const ValueKey<String>('wide-sections'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SizedBox(
          width: WideSections.navWidth,
          child: ListView(
            key: const ValueKey<String>('wide-sections-nav'),
            padding: EdgeInsets.fromLTRB(
                AppSpace.md, AppSpace.lg, AppSpace.sm, AppSpace.xl + bottom),
            children: <Widget>[
              if (widget.navHeader != null) ...<Widget>[
                widget.navHeader!,
                const SizedBox(height: AppSpace.md),
              ],
              for (var i = 0; i < widget.sections.length; i++)
                _NavItem(
                  key: ValueKey<String>('wide-nav-$i'),
                  section: widget.sections[i],
                  selected: i == _active,
                  onTap: () => _jump(i),
                ),
            ],
          ),
        ),
        Container(width: 1, color: palette.hairline),
        Expanded(
          child: LayoutBuilder(builder: (context, c) {
            final k = widget.columns < 2 || widget.sections.length < 2
                ? 1
                : c.maxWidth >= 2000
                    ? 3
                    : c.maxWidth >= 1040
                        ? 2
                        : 1;
            final starts = WideSections.splitInto(<int>[
              for (final s in widget.sections) s.weight,
            ], k);
            final cols = starts.length;
            final body = cols > 1
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      for (var ci = 0; ci < cols; ci++) ...<Widget>[
                        if (ci > 0) const SizedBox(width: AppSpace.xl),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              for (var i = starts[ci];
                                  i <
                                      (ci + 1 < cols
                                          ? starts[ci + 1]
                                          : widget.sections.length);
                                  i++)
                                section(i)
                            ],
                          ),
                        ),
                      ],
                    ],
                  )
                : Align(
                    alignment: AlignmentDirectional.topStart,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 960),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          for (var i = 0; i < widget.sections.length; i++)
                            section(i)
                        ],
                      ),
                    ),
                  );
            return NotificationListener<ScrollNotification>(
              onNotification: _onScroll,
              child: SingleChildScrollView(
                key: _viewport,
                controller: _scroll,
                primary: false,
                padding: EdgeInsets.fromLTRB(
                    gutter, AppSpace.lg, gutter, AppSpace.xxxl + bottom),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    if (widget.header != null) ...<Widget>[
                      widget.header!,
                      const SizedBox(height: AppSpace.lg),
                    ],
                    body,
                  ],
                ),
              ),
            );
          }),
        ),
      ],
    );
  }
}

class _NavItem extends StatefulWidget {
  const _NavItem({
    required this.section,
    required this.selected,
    required this.onTap,
    super.key,
  });

  final WideSection section;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_NavItem> createState() => _NavItemState();
}

class _NavItemState extends State<_NavItem> {
  bool _hover = false;
  bool _focus = false;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final focused = _focus;
    final bg = focused
        ? palette.focusFill
        : widget.selected
            ? palette.idleFillStrong
            : _hover
                ? palette.idleFillFaint
                : Colors.transparent;
    final fg = focused
        ? palette.onFocus
        : widget.selected
            ? palette.foreground
            : palette.secondaryText;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadii.button),
          onTap: widget.onTap,
          onHover: (v) => setState(() => _hover = v),
          onFocusChange: (v) => setState(() => _focus = v),
          focusColor: Colors.transparent,
          hoverColor: Colors.transparent,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            padding: const EdgeInsets.symmetric(
                horizontal: AppSpace.md, vertical: 10),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(AppRadii.button),
            ),
            child: Row(
              children: <Widget>[
                if (widget.section.icon != null) ...<Widget>[
                  Icon(widget.section.icon, size: 18, color: fg),
                  const SizedBox(width: AppSpace.md),
                ],
                Expanded(
                  child: Text(
                    widget.section.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.body.copyWith(
                      color: fg,
                      fontWeight: widget.selected || focused
                          ? FontWeight.w700
                          : FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
