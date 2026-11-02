import 'package:flutter/painting.dart';

/// Decoded-image cache for poster grids. Posters are decoded at card size
/// (memCacheWidth), about 0.25 MB each, so 128 MB holds the ~500 a long
/// browse touches and scrolling back does not decode them again. The
/// default (1000 images / 100 MB) evicts big backdrops first and keeps
/// stale tiny ones.
const imageCacheMaxEntries = 500;
const imageCacheMaxBytes = 128 << 20;

void applyImageCacheTuning([ImageCache? cache]) {
  final c = cache ?? PaintingBinding.instance.imageCache;
  c
    ..maximumSize = imageCacheMaxEntries
    ..maximumSizeBytes = imageCacheMaxBytes;
}
