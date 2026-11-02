import 'dart:math' as math;
import '../l10n/tx.dart';

import 'package:flutter/material.dart';

import '../widgets/app_logo.dart' show ProBadge;
import 'app_design.dart';
import 'app_tokens.dart';
import 'design_theme.dart';

/// [theme] with [design]'s page transitions.
ThemeData applyDesign(ThemeData theme, AppDesign design) {
  DesignHost.apply(design);
  final transitions = pageTransitionsFor(design.motion);
  final themed = withSymbolFallback(applyDesignComponents(theme, design));
  return transitions == null
      ? themed
      : themed.copyWith(pageTransitionsTheme: transitions);
}

/// Puts [design] in effect under it: the type, the scope widgets read, and
/// the design's opening animation, played at launch and when the design
/// changes. A change rebuilds the whole tree once, so even widgets built
/// as constants pick up the new type.
class DesignHost extends StatefulWidget {
  const DesignHost({
    required this.design,
    required this.child,
    this.playIntro = true,
    super.key,
  });

  final AppDesign design;
  final Widget child;
  final bool playIntro;

  /// Sets the globals [design] needs; also used by tests.
  static void apply(AppDesign design) {
    AppDesign.current = design;
    AppType.face = design.typeface;
    AppType.tracking = design.tracking;
  }

  @override
  State<DesignHost> createState() => _DesignHostState();
}

class _DesignHostState extends State<DesignHost> {
  int _intro = 0;

  @override
  void initState() {
    super.initState();
    DesignHost.apply(widget.design);
    if (widget.playIntro && widget.design.intro != IntroStyle.none) _intro++;
  }

  @override
  void didUpdateWidget(DesignHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.design == widget.design) return;
    DesignHost.apply(widget.design);
    if (widget.playIntro &&
        widget.design.intro != IntroStyle.none &&
        oldWidget.design.id != widget.design.id) {
      _intro++;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      void mark(Element e) {
        e.markNeedsBuild();
        e.visitChildren(mark);
      }

      (context as Element).visitChildren(mark);
    });
  }

  @override
  Widget build(BuildContext context) {
    return _WideToasts(
        child: DesignScope(
      design: widget.design,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          widget.child,
          if (_intro > 0)
            DesignIntro(
              key: ValueKey<int>(_intro),
              design: widget.design,
              onDone: () {
                if (mounted) setState(() => _intro = 0);
              },
            ),
        ],
      ),
    ));
  }
}

/// On wide windows a floating toast is at most [maxWidth] wide and
/// centred, instead of stretching across a 2560px screen (4.6.0).
class _WideToasts extends StatelessWidget {
  const _WideToasts({required this.child});

  static const double maxWidth = 480;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (MediaQuery.sizeOf(context).width < AppBreakpoints.tablet ||
        theme.snackBarTheme.behavior != SnackBarBehavior.floating) {
      return child;
    }
    return Theme(
      data: theme.copyWith(
          snackBarTheme: theme.snackBarTheme.copyWith(width: maxWidth)),
      child: child,
    );
  }
}

/// A design's opening: the AZonne wordmark animated its way (zoom
/// with a glow, a soft fade, a slide with a swoosh, an arc sweep), then the
/// overlay fades away. Skipped when the system asks for less motion.
class DesignIntro extends StatefulWidget {
  const DesignIntro({
    required this.design,
    this.onDone,
    this.progress,
    super.key,
  });

  final AppDesign design;
  final VoidCallback? onDone;

  /// Holds the animation at this point, for previews and tests.
  final double? progress;

  static const duration = Duration(milliseconds: 1500);

  @override
  State<DesignIntro> createState() => _DesignIntroState();
}

class _DesignIntroState extends State<DesignIntro>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: DesignIntro.duration);

  @override
  void initState() {
    super.initState();
    if (widget.progress != null) {
      _c.value = widget.progress!;
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
        widget.onDone?.call();
        return;
      }
      _c.forward().whenComplete(() => widget.onDone?.call());
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.design;
    final color = d.introColor ?? Theme.of(context).colorScheme.primary;
    final page = d.wash?.$2 ?? Theme.of(context).scaffoldBackgroundColor;
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          final t = _c.value;
          // Out over the last quarter.
          final out = t < .75 ? 1.0 : 1 - (t - .75) / .25;
          final inT = Curves.easeOutCubic.transform((t / .55).clamp(0, 1));
          Widget mark = const _Wordmark();
          switch (d.intro) {
            case IntroStyle.none:
              return const SizedBox.shrink();
            case IntroStyle.zoom:
              final scale = .55 + .55 * inT + (t > .55 ? (t - .55) * .9 : 0);
              mark = Transform.scale(
                scale: scale,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    boxShadow: <BoxShadow>[
                      BoxShadow(
                        color: color.withValues(alpha: .55 * inT),
                        blurRadius: 60,
                        spreadRadius: 6,
                      ),
                    ],
                  ),
                  child: mark,
                ),
              );
            case IntroStyle.fade:
              mark = Opacity(opacity: inT, child: mark);
            case IntroStyle.slide:
              mark = Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Transform.translate(
                    offset: Offset(-60 * (1 - inT), 0),
                    child: Opacity(opacity: inT, child: mark),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    width: 180 * inT,
                    height: 4,
                    decoration: BoxDecoration(
                      color: color,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ],
              );
            case IntroStyle.sweep:
              mark = SizedBox(
                width: 260,
                height: 150,
                child: CustomPaint(
                  painter: _ArcPainter(progress: inT, color: color),
                  child: Center(child: Opacity(opacity: inT, child: mark)),
                ),
              );
          }
          return Opacity(
            opacity: out.clamp(0, 1),
            child: ColoredBox(color: page, child: Center(child: mark)),
          );
        },
      ),
    );
  }
}

class _Wordmark extends StatelessWidget {
  const _Wordmark();

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            tx('AZONNE'),
            textScaler: TextScaler.noScaling,
            style: const TextStyle(
              color: Colors.white,
              fontFamily: 'FigtreeBlack',
              fontSize: 30,
              height: 1,
              letterSpacing: 1.6,
            ),
          ),
          const SizedBox(width: 8),
          const ProBadge(height: 22),
        ],
      );
}

class _ArcPainter extends CustomPainter {
  _ArcPainter({required this.progress, required this.color});
  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromCenter(
      center: Offset(size.width / 2, size.height * .95),
      width: size.width,
      height: size.height * 1.5,
    );
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round
      ..shader = LinearGradient(
        colors: <Color>[color.withValues(alpha: 0), color, Colors.white],
      ).createShader(rect);
    canvas.drawArc(rect, math.pi, math.pi * progress, false, paint);
  }

  @override
  bool shouldRepaint(_ArcPainter old) =>
      old.progress != progress || old.color != color;
}

ThemeData withSymbolFallback(ThemeData theme) => theme.copyWith(
      textTheme: theme.textTheme.apply(fontFamilyFallback: symbolFallback),
      primaryTextTheme:
          theme.primaryTextTheme.apply(fontFamilyFallback: symbolFallback),
    );
