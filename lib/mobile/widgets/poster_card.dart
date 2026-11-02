import '../../desktop/experience/desktop_experience.dart';
import '../../desktop/experience/streaming_tokens.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../addons/addon_store.dart';
import '../../addons/ui/addon_widgets.dart' show PosterTitleOverlay;
import 'package:flutter/services.dart';

import '../../catalog/media_item.dart';
import '../../design/app_design.dart';
import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../design/media_badge.dart';
import '../../desktop/platform.dart';
import '../../gamepad/pad_core.dart';
import '../playback.dart';
import 'media_art.dart';
import 'title_sheet.dart';

import '../../l10n/number_format.dart';

/// What a screen reader says for a card: "Dune, 2024, movie, 7.6 rating".
String mediaSemanticLabel(MediaItem item) => <String>[
      item.title,
      if (item.year case final year?) year,
      tr(item.kind == MediaKind.movie ? 'movie' : 'series_one'),
      if (item.rating case final rating? when rating > 0)
        '${rating.toLocalFixed(1)} ★',
    ].join(', ');

/// Something a thumb can press: it sinks a touch while held, and a long press
/// gives a light tick. With a mouse it lifts a little under the pointer; on
/// PC it also takes keyboard focus (Tab), draws a focus ring, and Enter or
/// Space presses it.
class Pressable extends StatefulWidget {
  const Pressable({
    required this.child,
    required this.onTap,
    this.onLongPress,
    this.semanticLabel,
    this.focusable,
    this.radius,
    this.onFocusChanged,
    this.onHoverChanged,
    super.key,
  });

  final ValueChanged<bool>? onFocusChanged;
  final ValueChanged<bool>? onHoverChanged;
  final Widget child;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final String? semanticLabel;

  /// Takes keyboard focus; on PC unless set.
  final bool? focusable;

  /// The focus ring's corners; the design's card corners unless set.
  final double? radius;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _down = false;
  bool _hover = false;
  bool _focus = false;

  void _press(bool down) {
    if (down != _down) setState(() => _down = down);
  }

  late final Map<Type, Action<Intent>> _actions = <Type, Action<Intent>>{
    ActivateIntent: CallbackAction<ActivateIntent>(
      onInvoke: (_) {
        widget.onTap();
        return null;
      },
    ),
    // Controller: Options and Triangle open the same sheet as a long press.
    PadMenuIntent: _LongPressAction<PadMenuIntent>(() => widget.onLongPress),
    PadInfoIntent: _LongPressAction<PadInfoIntent>(() => widget.onLongPress),
  };

  // With a controller connected, cards take focus on phones too, and the
  // controller layer draws the ring.
  final GamepadInput _pad = GamepadInput.instance;

  @override
  void initState() {
    super.initState();
    _pad.controllers.addListener(_padChanged);
    _pad.active.addListener(_padChanged);
  }

  @override
  void dispose() {
    _pad.controllers.removeListener(_padChanged);
    _pad.active.removeListener(_padChanged);
    super.dispose();
  }

  void _padChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final onLongPress = widget.onLongPress;
    final focusable = widget.focusable ?? (isDesktop || _pad.present);
    final ownRing = _focus && !_pad.active.value;
    final tokens = StreamingTokens.of(AppDesign.of(context));
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final scale = _down
        ? 0.97
        : _hover || _focus
            ? tokens.focusScale
            : 1.0;
    Widget body = AnimatedScale(
      scale: reduceMotion ? 1 : scale,
      duration: reduceMotion ? Duration.zero : DesktopExperience.duration,
      curve: Curves.easeOut,
      child: widget.child,
    );
    if (focusable) {
      body = DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(
            widget.radius ?? tokens.cardRadius,
          ),
          border: ownRing
              ? Border.all(
                  color: tokens.focusColor(Theme.of(context)),
                  width: tokens.focusWidth,
                  strokeAlign: BorderSide.strokeAlignOutside,
                )
              : null,
        ),
        child: body,
      );
    }
    return Semantics(
      button: true,
      label: widget.semanticLabel,
      excludeSemantics: widget.semanticLabel != null,
      onLongPressHint: onLongPress == null ? null : tr('details'),
      child: FocusableActionDetector(
        enabled: focusable,
        mouseCursor: SystemMouseCursors.click,
        actions: _actions,
        onShowHoverHighlight: (v) {
          widget.onHoverChanged?.call(v);
          if (v != _hover) setState(() => _hover = v);
        },
        onShowFocusHighlight: (v) {
          widget.onFocusChanged?.call(v);
          if (v != _focus) setState(() => _focus = v);
          // 4.7.9: on the PC the pad / keyboard navigator reveals the item
          // itself (just enough, clear of headers); centring it here too
          // fought that scroll.
          if (v && !isDesktop) {
            Scrollable.ensureVisible(
              context,
              alignment: .5,
              duration: AppMotion.quick,
            );
          }
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => _press(true),
          onTapUp: (_) => _press(false),
          onTapCancel: () => _press(false),
          onTap: widget.onTap,
          onLongPress: onLongPress == null
              ? null
              : () {
                  _press(false);
                  HapticFeedback.lightImpact();
                  onLongPress();
                },
          // PC: right-click opens the same context sheet as a long press.
          onSecondaryTap: onLongPress,
          child: body,
        ),
      ),
    );
  }
}

class _LongPressAction<T extends Intent> extends Action<T> {
  _LongPressAction(this.target);
  final VoidCallback? Function() target;

  @override
  bool isEnabled(T intent) => target() != null;

  @override
  Object? invoke(T intent) {
    target()?.call();
    return null;
  }
}

/// A 2:3 poster on a browse row: artwork only, with a corner badge.
/// Tap opens details; a long press offers Play, My List and Details.
class PosterCard extends StatelessWidget {
  const PosterCard({
    required this.item,
    required this.width,
    this.badge,
    this.onTap,
    super.key,
  });

  final MediaItem item;
  final double width;
  final String? badge;
  final VoidCallback? onTap;

  static const aspectRatio = 2 / 3;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final badge = this.badge;
    final style = Provider.of<AddonStore?>(context)?.theme.card;
    final radius = BorderRadius.circular(
      style?.radius ?? AppDesign.of(context).cardRadius ?? AppRadii.card,
    );
    return Pressable(
      semanticLabel: mediaSemanticLabel(item),
      onTap: onTap ?? () => MobilePlayback.openDetails(context, item),
      onLongPress: item.hasTmdbId ? () => showTitleSheet(context, item) : null,
      child: SizedBox(
        width: width,
        height: width / aspectRatio,
        child: ClipRRect(
          borderRadius: radius,
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              MediaArt(
                item: item,
                labelled: true,
                path: item.posterPath ?? item.backdropPath,
                width: width,
              ),
              if (style?.showTitles ?? false)
                PosterTitleOverlay(title: item.title),
              DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(
                    color: style?.borderColor != null
                        ? Color(style!.borderColor!)
                        : palette.hairline,
                    width: style?.borderWidth ?? .5,
                  ),
                  borderRadius: radius,
                ),
              ),
              if (badge != null)
                PositionedDirectional(
                  top: 6,
                  start: 6,
                  end: 6,
                  child: Align(
                    alignment: AlignmentDirectional.topStart,
                    child: MediaBadge(label: badge),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
