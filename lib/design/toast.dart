import 'package:flutter/material.dart';

/// A short message at the foot of the screen, in the design's toast style.
///
/// Replaces whatever toast is up instead of queueing behind it, so tapping
/// a button three times doesn't leave three messages to sit through.
/// [icon] leads the text; [actionLabel] and [onAction] add one button.
void showToast(
  BuildContext context,
  String message, {
  IconData? icon,
  String? actionLabel,
  VoidCallback? onAction,
  Duration duration = const Duration(seconds: 3),
}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  toastVia(messenger, message,
      icon: icon,
      actionLabel: actionLabel,
      onAction: onAction,
      duration: duration);
}

/// [showToast] through a messenger captured before an `await`, for code
/// that may have lost its context by the time the message is ready.
void toastVia(
  ScaffoldMessengerState messenger,
  String message, {
  IconData? icon,
  String? actionLabel,
  VoidCallback? onAction,
  Duration duration = const Duration(seconds: 3),
}) {
  if (!messenger.mounted) return;
  final style = Theme.of(messenger.context).snackBarTheme.contentTextStyle;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      duration: duration,
      content: icon == null
          ? Text(message, maxLines: 3, overflow: TextOverflow.ellipsis)
          : Row(children: <Widget>[
              Icon(icon, size: 20, color: style?.color),
              const SizedBox(width: 12),
              Expanded(
                  child: Text(message,
                      maxLines: 3, overflow: TextOverflow.ellipsis)),
            ]),
      action: actionLabel == null || onAction == null
          ? null
          : SnackBarAction(label: actionLabel, onPressed: onAction),
    ));
}
