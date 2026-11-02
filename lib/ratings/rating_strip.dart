import 'package:flutter/material.dart';

import '../catalog/media_item.dart';
import '../design/app_design.dart';
import '../design/app_tokens.dart';
import 'ratings.dart';

import '../l10n/number_format.dart';
/// How ratings look, per design.
enum RatingLook {
  /// Dark translucent chips with coloured marks.
  classic,

  /// Netflix: no plates, bold white figures with small coloured marks.
  netflix,

  /// Prime Video: "IMDb 8.4" — the label in IMDb yellow on a deep blue plate.
  prime,

  /// Apple TV: monochrome marks in a light frosted capsule.
  apple,

  /// Disney+: navy plates with a fine light border.
  disney;

  static RatingLook of(AppDesign d) => switch (d.id) {
        'netflix' => RatingLook.netflix,
        'prime' => RatingLook.prime,
        'apple' => RatingLook.apple,
        'disney' => RatingLook.disney,
        _ => RatingLook.classic,
      };
}

String formatRating(RatingSource s, TitleRatings r) => switch (s) {
      RatingSource.imdb => r.imdb!.toLocalFixed(1),
      RatingSource.tmdb => '${(r.tmdb! * 10).round()}%',
      RatingSource.rottenTomatoes => '${r.rottenTomatoes}%',
      RatingSource.metacritic => '${r.metacritic}',
    };

/// The ratings for [item] the user chose to see, drawn in the active
/// design's style. Draws nothing while none are known.
class RatingStrip extends StatelessWidget {
  const RatingStrip({
    required this.item,
    this.dense = false,
    this.max,
    this.service,
    this.prefs,
    this.gapAfter = 0,
    super.key,
  });

  /// Space after the strip, only when it draws something.
  final double gapAfter;

  final MediaItem item;

  /// Smaller, for cards.
  final bool dense;
  final int? max;
  final RatingsService? service;
  final RatingsPrefs? prefs;

  @override
  Widget build(BuildContext context) {
    final svc = service ?? RatingsService.instance;
    final p = prefs ?? RatingsPrefs.instance;
    final look = RatingLook.of(AppDesign.of(context));
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[svc, p]),
      builder: (context, _) {
        if (!p.onCards) return const SizedBox.shrink();
        final r = svc.ratingsFor(item);
        final shown = <RatingSource>[
          for (final s in p.shown)
            if (r.has(s)) s,
        ].take(max ?? RatingsPrefs.maxShown).toList();
        if (shown.isEmpty) return const SizedBox.shrink();
        return Semantics(
          label:
              shown.map((s) => '${s.label} ${formatRating(s, r)}').join(', '),
          excludeSemantics: true,
          child: Padding(
            padding: EdgeInsetsDirectional.only(end: gapAfter),
            child: _Strip(look: look, dense: dense, ratings: r, sources: shown),
          ),
        );
      },
    );
  }
}

class _Strip extends StatelessWidget {
  const _Strip({
    required this.look,
    required this.dense,
    required this.ratings,
    required this.sources,
  });

  final RatingLook look;
  final bool dense;
  final TitleRatings ratings;
  final List<RatingSource> sources;

  @override
  Widget build(BuildContext context) {
    final size = dense ? 10.0 : 12.0;
    final gap = dense ? 4.0 : 6.0;
    final items = <Widget>[
      for (final s in sources) _item(s, size),
    ];
    final row = Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        for (var i = 0; i < items.length; i++) ...<Widget>[
          if (i > 0)
            look == RatingLook.netflix
                ? Padding(
                    padding: EdgeInsets.symmetric(horizontal: gap * .6),
                    child: Text('·',
                        style: TextStyle(
                            color: const Color(0xB3FFFFFF),
                            fontSize: size,
                            height: 1)),
                  )
                : SizedBox(width: gap),
          items[i],
        ],
      ],
    );
    return switch (look) {
      RatingLook.apple => Container(
          padding: EdgeInsets.symmetric(
              horizontal: dense ? 7 : 9, vertical: dense ? 3 : 4),
          decoration: BoxDecoration(
            color: const Color(0x52FFFFFF),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: const Color(0x33FFFFFF), width: .5),
          ),
          child: row),
      _ => row,
    };
  }

  Widget _item(RatingSource s, double size) {
    final value = formatRating(s, ratings);
    final mono = look == RatingLook.apple;
    final mark = _Mark(source: s, size: size, mono: mono, ratings: ratings);
    final text = Text(
      value,
      maxLines: 1,
      style: TextStyle(
        fontFamily: AppType.bold,
        fontSize: size,
        height: 1.1,
        color: const Color(0xFFFFFFFF),
        letterSpacing: look == RatingLook.apple ? .2 : 0,
        shadows: look == RatingLook.netflix
            ? const <Shadow>[Shadow(color: Color(0xCC000000), blurRadius: 4)]
            : null,
      ),
    );
    final content = Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
      mark,
      SizedBox(width: size * .35),
      text,
    ]);
    final pad =
        EdgeInsets.symmetric(horizontal: size * .45, vertical: size * .28);
    return switch (look) {
      RatingLook.classic => Container(
          padding: pad,
          decoration: BoxDecoration(
            color: const Color(0xB3000000),
            borderRadius: BorderRadius.circular(6),
          ),
          child: content),
      RatingLook.prime => Container(
          padding: pad,
          decoration: BoxDecoration(
            color: const Color(0xD90F171E),
            borderRadius: BorderRadius.circular(3),
          ),
          child: content),
      RatingLook.disney => Container(
          padding: pad,
          decoration: BoxDecoration(
            color: const Color(0xCC0B1433),
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: const Color(0x55E6EAF5), width: .7),
          ),
          child: content),
      _ => content,
    };
  }
}

/// A small, original mark for each rating source (drawn, not a logo file).
class _Mark extends StatelessWidget {
  const _Mark({
    required this.source,
    required this.size,
    required this.mono,
    required this.ratings,
  });

  final RatingSource source;
  final double size;
  final bool mono;
  final TitleRatings ratings;

  @override
  Widget build(BuildContext context) {
    const white = Color(0xFFFFFFFF);
    const ink = Color(0xFF000000);
    TextStyle label(Color c, double s) => TextStyle(
        fontFamily: AppType.bold,
        fontSize: s,
        height: 1,
        color: c,
        letterSpacing: -.2);
    switch (source) {
      case RatingSource.imdb:
        return Container(
          padding: EdgeInsets.symmetric(
              horizontal: size * .25, vertical: size * .12),
          decoration: BoxDecoration(
            color: mono ? null : const Color(0xFFF5C518),
            border: mono ? Border.all(color: white, width: .8) : null,
            borderRadius: BorderRadius.circular(size * .2),
          ),
          child: Text('IMDb', style: label(mono ? white : ink, size * .78)),
        );
      case RatingSource.tmdb:
        return Container(
          padding: EdgeInsets.symmetric(
              horizontal: size * .25, vertical: size * .12),
          decoration: BoxDecoration(
            gradient: mono
                ? null
                : const LinearGradient(
                    colors: <Color>[Color(0xFF90CEA1), Color(0xFF01B4E4)]),
            border: mono ? Border.all(color: white, width: .8) : null,
            borderRadius: BorderRadius.circular(size * .2),
          ),
          child: Text('TMDB',
              style: label(mono ? white : const Color(0xFF0D253F), size * .74)),
        );
      case RatingSource.rottenTomatoes:
        final fresh = (ratings.rottenTomatoes ?? 0) >= 60;
        return SizedBox.square(
          dimension: size * 1.05,
          child: CustomPaint(painter: _TomatoPainter(fresh: fresh, mono: mono)),
        );
      case RatingSource.metacritic:
        final v = ratings.metacritic ?? 0;
        final c = v >= 61
            ? const Color(0xFF66CC33)
            : v >= 40
                ? const Color(0xFFFFCC33)
                : const Color(0xFFFF0000);
        return Container(
          width: size * 1.05,
          height: size * 1.05,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: mono ? null : c,
            border: mono ? Border.all(color: white, width: .8) : null,
            borderRadius: BorderRadius.circular(size * .18),
          ),
          child: Text('M', style: label(mono ? white : ink, size * .66)),
        );
    }
  }
}

class _TomatoPainter extends CustomPainter {
  const _TomatoPainter({required this.fresh, required this.mono});
  final bool fresh;
  final bool mono;

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.width / 2;
    final c = Offset(r, r * 1.08);
    final fill = Paint()
      ..color = mono
          ? const Color(0xFFFFFFFF)
          : fresh
              ? const Color(0xFFFA320A)
              : const Color(0xFF0FB34B);
    if (fresh) {
      canvas.drawCircle(c, r * .86, fill);
      final leaf = Paint()
        ..color = mono ? const Color(0x99000000) : const Color(0xFF00912D);
      canvas.drawOval(
          Rect.fromCenter(
              center: Offset(r, r * .26), width: r * .9, height: r * .34),
          leaf);
    } else {
      // A splat: a ring of blobs.
      for (var i = 0; i < 7; i++) {
        final a = i * 6.2831853 / 7;
        canvas.drawCircle(c + Offset.fromDirection(a, r * .52), r * .34, fill);
      }
      canvas.drawCircle(c, r * .55, fill);
    }
  }

  @override
  bool shouldRepaint(_TomatoPainter old) =>
      old.fresh != fresh || old.mono != mono;
}
