import 'package:flutter/material.dart';
import '../../design/design_nav.dart';
import '../../design/app_design.dart';
import '../../mobile/app/mobile_tabs.dart';
import 'desktop_experience.dart';

class AzonneSidebar extends StatefulWidget {
  const AzonneSidebar({
    required this.current,
    required this.onSelect,
    super.key,
  });
  final MobileTab current;
  final ValueChanged<MobileTab> onSelect;
  @override
  State<AzonneSidebar> createState() => _AzonneSidebarState();
}

class _AzonneSidebarState extends State<AzonneSidebar> {
  bool _hover = false;
  bool _focus = false;
  @override
  Widget build(BuildContext context) {
    final mode = DesktopExperience.of(context);
    final expanded = !mode.isTv || _hover || _focus;
    final color = Theme.of(context).colorScheme;
    final destinations = DesignNav.destinations(AppDesign.of(context));
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Focus(
        onFocusChange: (value) => setState(() => _focus = value),
        child: AnimatedContainer(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : DesktopExperience.duration,
          curve: Curves.easeOutCubic,
          width: expanded ? (mode.isTv ? 300 : 224) : 80,
          decoration: BoxDecoration(
            color: color.surface,
            boxShadow: mode.isTv && expanded
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: .3),
                      blurRadius: 24,
                      offset: const Offset(8, 0),
                    ),
                  ]
                : null,
            border: Border(
              right: BorderSide(
                color: color.outlineVariant.withValues(alpha: .25),
              ),
            ),
          ),
          child: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: mode.isTv ? 92 : 72,
                  child: Center(
                    child: AnimatedSwitcher(
                      duration: DesktopExperience.duration,
                      child: Text(
                        expanded ? 'AZonne' : 'AZ',
                        key: ValueKey(expanded),
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: expanded ? 28 : 24,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -1,
                          color: color.primary,
                        ),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    children: [
                      for (final d in destinations) ...[
                        if (d.tab == MobileTab.mine ||
                            d.tab == MobileTab.settings)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Divider(
                              height: 1,
                              color: color.outlineVariant.withValues(
                                alpha: .35,
                              ),
                            ),
                          ),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Tooltip(
                            message: d.label,
                            child: Material(
                              color: d.tab == widget.current
                                  ? color.primaryContainer
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(12),
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                onTap: () => widget.onSelect(d.tab),
                                child: SizedBox(
                                  height: mode.isTv ? 64 : 44,
                                  child: Row(
                                    children: [
                                      SizedBox(
                                        width: expanded ? 48 : 58,
                                        child: Icon(
                                          d.tab == widget.current
                                              ? d.selectedIcon
                                              : d.icon,
                                          size: mode.isTv ? 28 : 22,
                                          color: d.tab == widget.current
                                              ? color.onPrimaryContainer
                                              : color.onSurfaceVariant,
                                        ),
                                      ),
                                      if (expanded)
                                        Expanded(
                                          child: Text(
                                            d.label,
                                            maxLines: 1,
                                            overflow: TextOverflow.fade,
                                            softWrap: false,
                                            style: TextStyle(
                                              fontSize: mode.isTv ? 21 : 14,
                                              fontWeight:
                                                  d.tab == widget.current
                                                      ? FontWeight.w700
                                                      : FontWeight.w500,
                                              color: d.tab == widget.current
                                                  ? color.onPrimaryContainer
                                                  : color.onSurface,
                                            ),
                                          ),
                                        ),
                                      // The border leaves 59 px while the TV
                                      // rail starts expanding. Keep the fixed
                                      // icon and end padding inside that width.
                                      if (expanded) const SizedBox(width: 8),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      expanded
                          ? (mode.isTv
                              ? 'TV · Controller & Fernbedienung'
                              : 'PC · Maus & Tastatur')
                          : '',
                      maxLines: 1,
                      overflow: TextOverflow.fade,
                      style: TextStyle(
                        fontSize: 11,
                        color: color.onSurfaceVariant,
                      ),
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
