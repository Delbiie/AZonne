import 'package:flutter/widgets.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../perf/settled_future.dart';

/// Reads the installed version once per mounted widget. Building a new
/// `PackageInfo.fromPlatform()` future on every build showed the fallback
/// version for a frame on each rebuild; a process-wide future would never
/// pick up a changed platform value (and leaks state between tests).
class AppVersionBuilder extends StatefulWidget {
  const AppVersionBuilder({super.key, required this.builder});

  /// [version] is null until the platform answers (or if it fails).
  final Widget Function(BuildContext context, String? version) builder;

  @override
  State<AppVersionBuilder> createState() => _AppVersionBuilderState();
}

class _AppVersionBuilderState extends State<AppVersionBuilder> {
  late final Future<PackageInfo> _info = PackageInfo.fromPlatform();

  @override
  Widget build(BuildContext context) => SettledFutureBuilder<PackageInfo>(
        future: _info,
        builder: (context, snapshot) =>
            widget.builder(context, snapshot.data?.version),
      );
}
