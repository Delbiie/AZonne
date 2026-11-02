import 'package:flutter/material.dart';

import '../../design/app_design.dart';
import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../widgets/common_widgets.dart' show AppStreamingService;
import 'poster_card.dart' show Pressable;

/// A streaming service as text: a monogram over its name, in the design's
/// own colours. No service logos (they are other companies' brands).
class ServiceTile extends StatelessWidget {
  const ServiceTile({
    required this.service,
    required this.width,
    required this.onTap,
    super.key,
  });

  final AppStreamingService service;
  final double width;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final design = AppDesign.of(context);
    final palette = AppPalette.of(context);
    final accent = Theme.of(context).colorScheme.primary;
    final radius = BorderRadius.circular(design.cardRadius ?? AppRadii.card);
    final height = width * 9 / 16;
    return Pressable(
      semanticLabel: service.name,
      onTap: onTap,
      child: Container(
        key: ValueKey<String>('service-${service.providerId}'),
        width: width,
        height: height,
        decoration: BoxDecoration(
          borderRadius: radius,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: <Color>[
              Color.lerp(palette.raisedSurface, accent, .16)!,
              palette.raisedSurface,
            ],
          ),
          border: design.brandTiles
              ? Border.all(color: const Color(0x3DFFFFFF), width: 1.5)
              : null,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                service.monogram,
                maxLines: 1,
                style: TextStyle(
                  fontFamily: AppType.bold,
                  fontSize: height * .34,
                  height: 1.05,
                  letterSpacing: -.5,
                  color: palette.foreground,
                ),
              ),
              Text(
                service.name,
                maxLines: 1,
                style: AppType.metadata.copyWith(color: palette.mutedText),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
