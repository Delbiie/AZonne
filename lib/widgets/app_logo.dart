import '../desktop/platform.dart';
import 'dart:convert';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';
import 'package:xml/xml.dart';

import '../provider/app_dependency_provider.dart';
import 'package:flixquest/perf/settled_future.dart';

@visibleForTesting
bool isValidRemoteLogoSvg(String source) {
  if (source.isEmpty) return false;
  try {
    final document = XmlDocument.parse(source);
    return document.rootElement.name.local.toLowerCase() == 'svg';
  } catch (_) {
    return false;
  }
}

/// Displays the Remote Config logo when available and a bundled asset when it
/// is not. Seasonal theme logos take precedence over the general app logo.
class AppLogo extends StatelessWidget {
  const AppLogo({
    super.key,
    this.width,
    this.height,
    this.fit = BoxFit.contain,
    this.fallbackAsset = 'assets/images/logo.png',
    this.fallbackColor,
    this.pro = true,
  });

  /// Adds the PRO pill; off where the caller places its own.
  final bool pro;

  final double? width;
  final double? height;
  final BoxFit fit;
  final String fallbackAsset;
  final Color? fallbackColor;

  /// AZonne: the logo (remote or bundled) with a "PRO" pill.
  @override
  Widget build(BuildContext context) {
    if (isDesktop || !pro) return _logo(context);
    final h = height ?? (width == null ? 40 : width! / 3.2);
    return Semantics(
      label: 'AZonne',
      child: ExcludeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Flexible(child: _logo(context)),
            SizedBox(width: h * .14),
            ProBadge(height: (h * .46).clamp(14, 30)),
          ],
        ),
      ),
    );
  }

  Widget _logo(BuildContext context) {
    if (isDesktop) return _fallback();
    final logoUrl = context.select<AppDependencyProvider, String>(
      (provider) => provider.effectiveLogoUrl,
    );
    final uri = Uri.tryParse(logoUrl);
    final canLoadRemote = uri != null &&
        (uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.host.isNotEmpty;

    if (!canLoadRemote) return _fallback();

    final path = uri.path.toLowerCase();
    if (path.endsWith('.svg')) {
      return _SafeRemoteSvg(
        uri: uri,
        width: width,
        height: height,
        fit: fit,
        fallback: _fallback,
      );
    }

    // Decode at the size shown: add-on logos are often 512-1024 px.
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2;
    final side = width ?? height;
    return CachedNetworkImage(
      imageUrl: logoUrl,
      width: width,
      height: height,
      fit: fit,
      memCacheWidth:
          side == null || !side.isFinite ? null : (side * dpr).round(),
      placeholder: (_, __) => _fallback(),
      errorWidget: (_, __, ___) => _fallback(),
    );
  }

  Widget _fallback() {
    if (fallbackAsset.toLowerCase().endsWith('.svg')) {
      return SvgPicture.asset(
        fallbackAsset,
        width: width,
        height: height,
        fit: fit,
        colorFilter: fallbackColor == null
            ? null
            : ColorFilter.mode(fallbackColor!, BlendMode.srcIn),
      );
    }
    return Image.asset(
      fallbackAsset,
      width: width,
      height: height,
      fit: fit,
      color: fallbackColor,
    );
  }
}

/// Downloads and validates remote SVG XML before handing it to flutter_svg.
/// This prevents HTML error pages, placeholder values, and malformed files
/// from reaching the asynchronous vector compiler as uncaught exceptions.
class _SafeRemoteSvg extends StatefulWidget {
  const _SafeRemoteSvg({
    required this.uri,
    required this.fit,
    required this.fallback,
    this.width,
    this.height,
  });

  final Uri uri;
  final double? width;
  final double? height;
  final BoxFit fit;
  final Widget Function() fallback;

  @override
  State<_SafeRemoteSvg> createState() => _SafeRemoteSvgState();
}

class _SafeRemoteSvgState extends State<_SafeRemoteSvg> {
  static const _maximumLogoBytes = 1024 * 1024;
  static final Map<Uri, Future<String?>> _cache = <Uri, Future<String?>>{};
  late Future<String?> _svg;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_SafeRemoteSvg oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.uri != widget.uri) _load();
  }

  void _load() {
    final uri = widget.uri;
    _svg = _cache.putIfAbsent(uri, () {
      final request = _fetchSvg(uri);
      request.then((value) {
        if (value == null && identical(_cache[uri], request)) {
          _cache.remove(uri);
        }
      });
      return request;
    });
  }

  static Future<String?> _fetchSvg(Uri uri) async {
    try {
      final response = await http.get(uri).timeout(const Duration(seconds: 12));
      if (response.statusCode < 200 || response.statusCode >= 300) return null;
      final bytes = response.bodyBytes;
      if (bytes.isEmpty || bytes.length > _maximumLogoBytes) return null;
      final source = utf8.decode(bytes, allowMalformed: false).trim();
      return isValidRemoteLogoSvg(source) ? source : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return SettledFutureBuilder<String?>(
      future: _svg,
      builder: (context, snapshot) {
        final source = snapshot.data;
        if (source == null) return widget.fallback();
        return SvgPicture.string(
          source,
          width: widget.width,
          height: widget.height,
          fit: widget.fit,
          placeholderBuilder: (_) => widget.fallback(),
          errorBuilder: (_, __, ___) => widget.fallback(),
        );
      },
    );
  }
}

/// The orange "PRO" pill of AZonne.
class ProBadge extends StatelessWidget {
  const ProBadge({this.height = 18, super.key});
  final double height;

  @override
  Widget build(BuildContext context) => isDesktop ? const SizedBox.shrink() : Container(
        height: height,
        padding: EdgeInsets.symmetric(horizontal: height * .42),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: const Color(0xFFF27C00),
          borderRadius: BorderRadius.circular(height),
        ),
        child: Text(
          'PRO',
          style: TextStyle(
            fontFamily: 'FigtreeBold',
            fontSize: height * .62,
            height: 1,
            letterSpacing: .5,
            color: Colors.white,
          ),
        ),
      );
}
