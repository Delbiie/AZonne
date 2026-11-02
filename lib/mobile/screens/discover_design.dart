part of 'discover_screen.dart';

// 4.4.1: Discover laid out after each app's own browse page. The Netflix
// style's outlined chips under bold headings; Prime Video's Find page with
// its genre tiles and blue choices; the Apple TV app's category tiles and
// iOS inset lists with checkmarks; Disney+'s Explore tiles under spaced
// capitals. The classic look keeps the 4.3 page.

/// One choice in the design's own pill.
class _Choice extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.selected,
    required this.onTap,
    this.check = true,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool check;

  @override
  Widget build(BuildContext context) {
    final kind = AppDesign.of(context).kind;
    if (kind == DesignKind.classic) {
      return TogglePill(
          label: label, selected: selected, onTap: onTap, check: check);
    }
    final palette = AppPalette.of(context);
    final accent = Theme.of(context).colorScheme.primary;
    final (Color fill, Color ink, BorderSide side, double radius) =
        switch (kind) {
      DesignKind.prime => (
          selected ? accent : palette.raisedSurface,
          selected ? Colors.white : palette.foreground,
          BorderSide.none,
          8.0,
        ),
      DesignKind.apple => (
          selected ? palette.foreground : palette.raisedSurface,
          selected ? palette.page : palette.foreground,
          BorderSide.none,
          99.0,
        ),
      _ => (
          selected ? palette.foreground : const Color(0x00000000),
          selected ? palette.page : palette.foreground,
          selected
              ? BorderSide.none
              : BorderSide(color: palette.foreground.withValues(alpha: .45)),
          kind == DesignKind.disney ? 6.0 : 99.0,
        ),
    };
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
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 8),
              decoration: ShapeDecoration(
                color: fill,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(radius), side: side),
              ),
              child: Text(
                label,
                style: AppType.cardTitle.copyWith(fontSize: 14, color: ink),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A section's heading in the design's own voice.
class _Heading extends StatelessWidget {
  const _Heading(this.title);
  final String title;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final kind = AppDesign.of(context).kind;
    final (String text, TextStyle style) = switch (kind) {
      DesignKind.netflix || DesignKind.prime => (
          title,
          AppType.sectionHeader
              .copyWith(fontSize: 18, color: palette.foreground),
        ),
      DesignKind.apple => (
          title,
          AppType.sectionHeader
              .copyWith(fontSize: 20, color: palette.foreground),
        ),
      DesignKind.disney => (
          title.toUpperCase(),
          AppType.kicker.copyWith(
              color: palette.secondaryText, letterSpacing: 1.6, fontSize: 12),
        ),
      DesignKind.classic => (
          title.toUpperCase(),
          AppType.kicker.copyWith(color: palette.mutedText),
        ),
    };
    return Semantics(header: true, child: Text(text, style: style));
  }
}

/// Genres as tiles, as Prime Video's Find, the Apple TV app's categories
/// and Disney+'s Explore show them.
class _GenreTiles extends StatelessWidget {
  const _GenreTiles(
      {required this.options, required this.selected, required this.onToggle});

  final List<DiscoverOption> options;
  final Set<String> selected;
  final ValueChanged<String> onToggle;

  @override
  Widget build(BuildContext context) {
    final kind = AppDesign.of(context).kind;
    final palette = AppPalette.of(context);
    final accent = Theme.of(context).colorScheme.primary;
    final wide = MediaQuery.sizeOf(context).width >= AppBreakpoints.tablet;
    final columns = wide ? 4 : 2;
    final height = switch (kind) {
      DesignKind.apple => 84.0,
      DesignKind.disney => 64.0,
      _ => 60.0,
    };
    final radius = switch (kind) {
      DesignKind.apple => 12.0,
      DesignKind.disney => 8.0,
      _ => 6.0,
    };
    return LayoutBuilder(builder: (context, constraints) {
      const spacing = 10.0;
      final width = (constraints.maxWidth - spacing * (columns - 1)) / columns;
      return Wrap(
        spacing: spacing,
        runSpacing: spacing,
        children: <Widget>[
          for (var i = 0; i < options.length; i++)
            Builder(builder: (context) {
              final option = options[i];
              final on = selected.contains(option.value);
              final label = tr(option.label);
              // A colour per genre (iOS), the page's blue-grey (Prime
              // Video), a deep gradient (Disney+).
              final tint =
                  HSLColor.fromAHSL(1, (i * 47) % 360.0, .42, .30).toColor();
              final Decoration plate = switch (kind) {
                DesignKind.apple => BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: <Color>[
                        tint,
                        Color.lerp(tint, Colors.black, .45)!
                      ],
                    ),
                  ),
                DesignKind.disney => BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: <Color>[
                        Color.lerp(palette.raisedSurface, tint, .35)!,
                        palette.surface,
                      ],
                    ),
                  ),
                _ => BoxDecoration(color: palette.raisedSurface),
              };
              final ring =
                  kind == DesignKind.prime ? accent : palette.foreground;
              return Semantics(
                button: true,
                selected: on,
                label: label,
                excludeSemantics: true,
                child: PadGestureDetector(
                  key: ValueKey<String>('genre-${option.value}'),
                  onTap: () {
                    HapticFeedback.selectionClick();
                    onToggle(option.value);
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    width: width,
                    height: height,
                    foregroundDecoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(radius),
                      border: Border.all(
                          color: on ? ring : const Color(0x00000000), width: 2),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(radius),
                      child: DecoratedBox(
                        decoration: plate,
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Stack(children: <Widget>[
                            Align(
                              alignment: switch (kind) {
                                DesignKind.apple =>
                                  AlignmentDirectional.bottomStart,
                                DesignKind.disney => Alignment.center,
                                _ => AlignmentDirectional.centerStart,
                              },
                              child: Text(
                                kind == DesignKind.disney
                                    ? label.toUpperCase()
                                    : label,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                textAlign: kind == DesignKind.disney
                                    ? TextAlign.center
                                    : TextAlign.start,
                                style: AppType.cardTitle.copyWith(
                                  fontSize:
                                      kind == DesignKind.disney ? 12.5 : 15,
                                  letterSpacing:
                                      kind == DesignKind.disney ? 1.2 : null,
                                  color: kind == DesignKind.apple
                                      ? Colors.white
                                      : palette.foreground,
                                ),
                              ),
                            ),
                            if (on)
                              PositionedDirectional(
                                top: 0,
                                end: 0,
                                child: Icon(
                                  PhosphorIcons.checkCircle(
                                      PhosphorIconsStyle.fill),
                                  size: 18,
                                  color: ring,
                                ),
                              ),
                          ]),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }),
        ],
      );
    });
  }
}

/// One-of-many choices as an iOS inset list with a checkmark.
class _CheckList extends StatelessWidget {
  const _CheckList(
      {required this.title,
      required this.labels,
      required this.selected,
      required this.onSelect});

  final String title;
  final List<String> labels;
  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) => SettingsGroup(
        title: title,
        children: <Widget>[
          for (var i = 0; i < labels.length; i++)
            SelectableRow(
              key: ValueKey<String>('check-$title-$i'),
              label: labels[i],
              selected: i == selected,
              onTap: () => onSelect(i),
            ),
        ],
      );
}
