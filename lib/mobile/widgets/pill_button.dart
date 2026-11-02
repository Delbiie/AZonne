import '../../desktop/platform.dart';
import '../../desktop/experience/desktop_experience.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../design/app_design.dart';
import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';

/// A touch button in the TV's language: the main action solid ink (Play),
/// others a soft fill (My List). Never the accent.
class PillButton extends StatelessWidget {
  const PillButton({
    required this.label,
    required this.onPressed,
    this.icon,
    this.primary = false,
    this.busy = false,
    this.height = 48,
    this.onArtwork = false,
    this.destructive = false,
    this.radius,
    this.background,
    this.foreground,
    super.key,
  }) : assert(height >= 48, 'A button is at least 48 dp tall');

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool primary;

  /// Shows a small spinner in place of the icon while the action starts.
  final bool busy;
  final double height;

  /// Over artwork, which is dark in every theme: a white main button and a
  /// translucent white one, as on the player.
  final bool onArtwork;

  /// Something that can't be undone (Delete account): the theme's error
  /// colour.
  final bool destructive;

  /// Corner radius; the design's, else the app's.
  final double? radius;

  /// Colours in place of the role colours, for a design's own buttons.
  final Color? background;
  final Color? foreground;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final tv = isDesktop && DesktopExperience.of(context).isTv;
    final kind = AppDesign.of(context).kind;
    // The Disney+ style sets its buttons in spaced capitals.
    final label =
        kind == DesignKind.disney ? this.label.toUpperCase() : this.label;
    final Color background;
    final Color foreground;
    if (destructive) {
      final colors = Theme.of(context).colorScheme;
      background = colors.error;
      foreground = colors.onError;
    } else if (onArtwork) {
      background = primary ? const Color(0xF2FFFFFF) : const Color(0x38FFFFFF);
      foreground = primary ? const Color(0xFF000000) : const Color(0xFFFFFFFF);
    } else if (primary && kind == DesignKind.prime) {
      // The Prime Video style's main button is its blue.
      background = const Color(0xFF1A98FF);
      foreground = Colors.white;
    } else {
      background = primary ? palette.focusFill : palette.idleFill;
      foreground = primary ? palette.onFocus : palette.foreground;
    }
    final bg = this.background ?? background;
    final fg = this.foreground ?? foreground;
    final corner =
        radius ?? AppDesign.of(context).buttonRadius ?? AppRadii.button;
    final icon = this.icon;
    return Semantics(
      button: true,
      enabled: onPressed != null && !busy,
      // Unavailable reads as such, without changing the button's shape.
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 160),
        opacity: onPressed == null ? .45 : 1,
        child: Material(
          color: bg,
          borderRadius: BorderRadius.circular(corner),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed == null || busy
                ? null
                : () {
                    HapticFeedback.lightImpact();
                    onPressed!();
                  },
            splashColor: fg.withValues(alpha: .12),
            highlightColor: fg.withValues(alpha: .06),
            child: ConstrainedBox(
              constraints:
                  BoxConstraints(minHeight: tv && height < 64 ? 64 : height),
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(14, 6, 16, 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    if (busy)
                      SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: fg,
                        ),
                      )
                    else if (icon != null)
                      PlaybackIcon.keeps(icon)
                          ? PlaybackIcon(icon, size: 20, color: fg)
                          : Icon(icon, size: 20, color: fg),
                    if (busy || icon != null) const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: AppType.semiBold,
                          fontSize:
                              tv ? 21 : (kind == DesignKind.disney ? 14 : 15),
                          height: 1.2,
                          letterSpacing: kind == DesignKind.disney
                              ? 1.2
                              : (AppType.tracking == 0
                                  ? null
                                  : AppType.tracking),
                          color: fg,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Play, which points the same way in every language. Phosphor mirrors all
/// of its icons in right-to-left layouts, and a mirrored Play reads as
/// rewind.
class PlaybackIcon extends StatelessWidget {
  const PlaybackIcon(this.icon, {this.size, this.color, super.key});

  final IconData icon;
  final double? size;
  final Color? color;

  static final Set<IconData> _playback = <IconData>{
    PhosphorIcons.play(),
    PhosphorIcons.play(PhosphorIconsStyle.fill),
    PhosphorIcons.playCircle(),
    PhosphorIcons.playCircle(PhosphorIconsStyle.fill),
  };

  /// Whether [icon] is a playback icon that mustn't mirror.
  static bool keeps(IconData icon) => _playback.contains(icon);

  @override
  Widget build(BuildContext context) => Directionality(
        textDirection: TextDirection.ltr,
        child: Icon(icon, size: size, color: color),
      );
}
