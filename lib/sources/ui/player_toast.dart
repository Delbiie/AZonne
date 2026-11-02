import 'dart:async';

import 'package:flutter/material.dart';

OverlayEntry? _shownPlayerToast;

/// A short message over everything, the full-screen player route included
/// (a snack bar would sit under it): "Upgraded to 4K". A new one replaces
/// the one showing, so two never sit on top of each other.
OverlayEntry? showPlayerToast(BuildContext context, String text,
    {IconData icon = Icons.high_quality_rounded,
    Duration duration = const Duration(seconds: 3)}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return null;
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (context) => Positioned(
      top: MediaQuery.paddingOf(context).top + 18,
      // Long German messages wrap inside the screen instead of overflowing.
      left: MediaQuery.paddingOf(context).left + 16,
      right: MediaQuery.paddingOf(context).right + 16,
      child: IgnorePointer(
        child: Center(
          child: PlayerToast(text: text, icon: icon),
        ),
      ),
    ),
  );
  // `mounted` stays false until the entry's first frame, so the one
  // showing is tracked here: two toasts in one frame still replace.
  _shownPlayerToast?.remove();
  _shownPlayerToast = entry;
  overlay.insert(entry);
  Timer(duration, () {
    if (identical(_shownPlayerToast, entry)) {
      _shownPlayerToast = null;
      entry.remove();
    }
  });
  return entry;
}

class PlayerToast extends StatelessWidget {
  const PlayerToast({required this.text, required this.icon, super.key});
  final String text;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Material(
        type: MaterialType.transparency,
        child: DecoratedBox(
          key: const ValueKey<String>('player-toast'),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: .72),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
              Icon(icon, color: Colors.white, size: 18),
              const SizedBox(width: 8),
              Flexible(
                child: Text(text,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w600)),
              ),
            ]),
          ),
        ),
      );
}
