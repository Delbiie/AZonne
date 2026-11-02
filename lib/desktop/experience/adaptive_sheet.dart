import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/material.dart';
import '../platform.dart';
import 'desktop_experience.dart';

/// Mouse/TV dialogs replace bottom-anchored mobile action sheets. Builders
/// still receive their own route context, so returned selections are unchanged.
Future<T?> showAdaptiveSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = false,
  bool useSafeArea = false,
  bool useRootNavigator = false,
  bool isDismissible = true,
  bool enableDrag = true,
  bool? showDragHandle,
  Color? backgroundColor,
  Color? barrierColor,
  ShapeBorder? shape,
  BoxConstraints? constraints,
  RouteSettings? routeSettings,
}) {
  if (!isDesktop)
    return showModalBottomSheet<T>(
      context: context,
      builder: builder,
      isScrollControlled: isScrollControlled,
      useSafeArea: useSafeArea,
      useRootNavigator: useRootNavigator,
      isDismissible: isDismissible,
      enableDrag: enableDrag,
      showDragHandle: showDragHandle,
      backgroundColor: backgroundColor,
      barrierColor: barrierColor,
      shape: shape,
      constraints: constraints,
      routeSettings: routeSettings,
    );
  final tv = DesktopExperience.of(context).isTv;
  return showGeneralDialog<T>(
    context: context,
    useRootNavigator: useRootNavigator,
    barrierDismissible: isDismissible,
    barrierLabel: 'Schließen',
    barrierColor: barrierColor ?? Colors.black.withValues(alpha: .4),
    routeSettings: routeSettings,
    transitionDuration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : DesktopExperience.duration,
    pageBuilder: (dialogContext, _, __) => Center(
        child: ConstrainedBox(
      constraints: BoxConstraints(
        minWidth: math.min(
            MediaQuery.sizeOf(dialogContext).width * .84, tv ? 1560 : 1000),
        maxWidth: math.min(
            MediaQuery.sizeOf(dialogContext).width * .84, tv ? 1560 : 1000),
        maxHeight: MediaQuery.sizeOf(dialogContext).height * .84,
      ),
      child: Material(
        color: backgroundColor ?? Theme.of(dialogContext).colorScheme.surface,
        borderRadius: BorderRadius.circular(tv ? 24 : 16),
        clipBehavior: Clip.antiAlias,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding:
                EdgeInsets.symmetric(horizontal: 16, vertical: tv ? 12 : 6),
            child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              TextButton.icon(
                  style: TextButton.styleFrom(
                    minimumSize: Size(64, tv ? 64 : 36),
                    textStyle: TextStyle(fontSize: tv ? 22 : 14),
                  ),
                  icon: Icon(Icons.close, size: tv ? 28 : 20),
                  label: const Text('Schließen'),
                  onPressed: () => Navigator.of(dialogContext).pop()),
            ]),
          ),
          const Divider(height: 1),
          Flexible(fit: FlexFit.loose, child: DialogViewport(builder: builder)),
        ]),
      ),
    )),
    transitionBuilder: (context, animation, _, child) {
      final motion = animation.drive(CurveTween(
          curve: animation.status == AnimationStatus.reverse
              ? Curves.easeInCubic
              : Curves.easeOutCubic));
      return AnimatedBuilder(
          animation: motion,
          builder: (_, __) => BackdropFilter(
                filter: ImageFilter.blur(
                    sigmaX: 12 * motion.value, sigmaY: 12 * motion.value),
                child: FadeTransition(
                    opacity: motion,
                    child: ScaleTransition(
                        scale:
                            Tween<double>(begin: .94, end: 1).animate(motion),
                        child: child)),
              ));
    },
  );
}

/// Inner pages must lay out against the dialog's actual content area,
/// not the entire window behind it (including its header/sidebar).
class DialogViewport extends StatelessWidget {
  const DialogViewport({required this.builder, super.key});
  final WidgetBuilder builder;
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final parent = MediaQuery.of(context);
        return MediaQuery(
          data: parent.copyWith(
            size: Size(box.maxWidth, box.maxHeight),
            padding: EdgeInsets.zero,
            viewPadding: EdgeInsets.zero,
          ),
          child: Builder(builder: builder),
        );
      });
}

/// Desktop content has a stable viewport and scrollbar; no draggable sheet
/// handle or touch-only resizing is needed inside a centered dialog.
class AdaptiveSheetBody extends StatefulWidget {
  const AdaptiveSheetBody(
      {super.key,
      required this.builder,
      this.initialChildSize = .5,
      this.minChildSize = .25,
      this.maxChildSize = 1,
      this.expand = true,
      this.snap = false,
      this.snapSizes});
  final ScrollableWidgetBuilder builder;
  final double initialChildSize, minChildSize, maxChildSize;
  final bool expand;
  final bool snap;
  final List<double>? snapSizes;
  @override
  State<AdaptiveSheetBody> createState() => _AdaptiveSheetBodyState();
}

class _AdaptiveSheetBodyState extends State<AdaptiveSheetBody> {
  final _scroll = ScrollController();
  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => isDesktop
      ? Scrollbar(controller: _scroll, child: widget.builder(context, _scroll))
      : DraggableScrollableSheet(
          builder: widget.builder,
          initialChildSize: widget.initialChildSize,
          minChildSize: widget.minChildSize,
          maxChildSize: widget.maxChildSize,
          snap: widget.snap,
          snapSizes: widget.snapSizes,
          expand: widget.expand);
}
