import 'package:flutter/widgets.dart';

/// Pixels to decode an image at for [logical] dp on this screen, so a
/// 1280 px backdrop shown in a 300 dp tile is not kept in memory at full
/// size (decoding and uploading less per frame while rows scroll).
int decodeWidth(BuildContext context, double logical) =>
    (logical * MediaQuery.devicePixelRatioOf(context)).round().clamp(1, 4096);

/// [decodeWidth] for an image that spans [fraction] of the screen width.
int decodeScreenWidth(BuildContext context, [double fraction = 1]) =>
    decodeWidth(context, MediaQuery.sizeOf(context).width * fraction);
