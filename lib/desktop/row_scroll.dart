// PC: horizontal rows get hover arrows (a mouse wheel scrolls the page, and
// Flutter does not drag lists with a mouse), so every horizontal list stays
// reachable with a plain mouse.
import 'package:flutter/material.dart';

import 'platform.dart';

class DesktopScrollBehavior extends MaterialScrollBehavior {
  const DesktopScrollBehavior();

  @override
  Widget buildScrollbar(
      BuildContext context, Widget child, ScrollableDetails details) {
    final c = details.controller;
    if (isDesktop &&
        c != null &&
        axisDirectionToAxis(details.direction) == Axis.horizontal) {
      return RowArrows(
          controller: c, child: super.buildScrollbar(context, child, details));
    }
    return super.buildScrollbar(context, child, details);
  }
}

/// Left/right chevrons over a horizontal scrollable, shown on hover when
/// the list can move that way. Rows shorter than [minHeight] (chips, tabs)
/// stay plain.
class RowArrows extends StatefulWidget {
  const RowArrows(
      {super.key,
      required this.controller,
      required this.child,
      this.minHeight = 90});
  final ScrollController controller;
  final Widget child;
  final double minHeight;

  @override
  State<RowArrows> createState() => _RowArrowsState();
}

class _RowArrowsState extends State<RowArrows> {
  bool _hover = false;

  void _page(int dir) {
    final c = widget.controller;
    if (!c.hasClients || c.positions.length != 1) return;
    final p = c.position;
    final to = (p.pixels + dir * p.viewportDimension * .8)
        .clamp(p.minScrollExtent, p.maxScrollExtent);
    c.animateTo(to,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOutCubic);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      if (!box.hasBoundedHeight || box.maxHeight < widget.minHeight) {
        return widget.child;
      }
      return MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Stack(children: [
          widget.child,
          if (_hover)
            ListenableBuilder(
              listenable: widget.controller,
              builder: (context, _) {
                final c = widget.controller;
                if (!c.hasClients || c.positions.length != 1) {
                  return const SizedBox.shrink();
                }
                final p = c.position;
                if (!p.hasContentDimensions) return const SizedBox.shrink();
                final canBack = p.pixels > p.minScrollExtent + 1;
                final canFwd = p.pixels < p.maxScrollExtent - 1;
                return Positioned.fill(
                  child: Row(children: [
                    if (canBack)
                      _arrow(Icons.chevron_left_rounded, -1, 'row_back'),
                    const Spacer(),
                    if (canFwd)
                      _arrow(Icons.chevron_right_rounded, 1, 'row_forward'),
                  ]),
                );
              },
            ),
        ]),
      );
    });
  }

  Widget _arrow(IconData icon, int dir, String key) => Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Material(
            key: ValueKey(key),
            color: Colors.black.withValues(alpha: .62),
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              canRequestFocus: false,
              onTap: () => _page(dir),
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Icon(icon, color: Colors.white, size: 32),
              ),
            ),
          ),
        ),
      );
}
