import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../catalog/catalog_controller.dart';
import '../../catalog/media_item.dart';
import '../../design/app_design.dart';
import '../../mobile/widgets/media_art.dart';
import '../../mobile/widgets/media_rows.dart';
import '../../provider/app_dependency_provider.dart';
import '../../provider/settings_provider.dart';
import '../../widgets/common_widgets.dart'
    show AppStreamingService, appStreamingServices;
import 'desktop_experience.dart';

/// Provider navigation changes the collection in place, without discarding the
/// Home scroll/focus state. Catalog membership never implies a subscription.
class StreamingProviderHub extends StatefulWidget {
  const StreamingProviderHub({super.key, required this.onOpen});
  final ValueChanged<AppStreamingService> onOpen;
  @override
  State<StreamingProviderHub> createState() => _StreamingProviderHubState();
}

class _StreamingProviderHubState extends State<StreamingProviderHub> {
  AppStreamingService? _selected;
  String? _language;
  final _loads = <int, Future<Map<MediaKind, List<MediaItem>>>>{};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _selected ??= appStreamingServices.firstWhere(
      (s) =>
          s.providerId ==
          (AppDesign.of(context).kind == DesignKind.disney ? 337 : 9),
    );
    final language = context.watch<SettingsProvider>().appLanguage;
    if (_language != language) {
      _language = language;
      _loads.clear();
    }
  }

  Future<Map<MediaKind, List<MediaItem>>> _load(AppStreamingService service) =>
      _loads.putIfAbsent(service.providerId, () async {
        final settings = context.read<SettingsProvider>();
        final dependencies = context.read<AppDependencyProvider>();
        final kinds = MediaKind.values;
        final rows = await Future.wait([
          for (final kind in kinds)
            const CatalogController()
                .serviceCollection(
                  kind: kind,
                  service: service,
                  settings: settings,
                  dependencies: dependencies,
                )
                .loadPage(1),
        ]);
        return {for (var i = 0; i < kinds.length; i++) kinds[i]: rows[i]};
      });

  @override
  Widget build(BuildContext context) {
    final service = _selected!;
    final mode = DesktopExperience.of(context);
    final design = AppDesign.of(context);
    final colors = Theme.of(context).colorScheme;
    final disney = design.kind == DesignKind.disney;
    final tileHeight = mode.isTv ? 76.0 : 48.0;
    final selectors = [
      for (final provider in appStreamingServices)
        Padding(
          padding: const EdgeInsets.only(right: 10, bottom: 10),
          child: SizedBox(
            height: tileHeight,
            child: ChoiceChip(
              selected: service.providerId == provider.providerId,
              showCheckmark: false,
              label: Text(
                provider.name,
                style: TextStyle(
                  fontSize: mode.isTv ? 20 : 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              padding: EdgeInsets.symmetric(
                horizontal: mode.isTv ? 22 : 14,
                vertical: disney ? 12 : 8,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(disney ? 8 : 48),
              ),
              onSelected: (_) => setState(() => _selected = provider),
            ),
          ),
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(28, 8, 28, 16),
          child: Text(
            disney ? 'Deine Filmwelten' : 'Entdecken nach Anbieter',
            style: Theme.of(
              context,
            ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: mode.isTv
              ? SizedBox(
                  height: tileHeight + 10,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: selectors,
                  ),
                )
              : Wrap(children: selectors),
        ),
        FutureBuilder<Map<MediaKind, List<MediaItem>>>(
          future: _load(service),
          builder: (context, snapshot) {
            // Do not show the previous provider's titles under the new heading.
            final data = snapshot.connectionState == ConnectionState.done
                ? snapshot.data
                : null;
            final titles =
                data?.values.expand((items) => items).toList() ?? <MediaItem>[];
            final featured =
                titles.where((item) => item.backdropPath != null).firstOrNull;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AnimatedContainer(
                  duration: DesktopExperience.duration,
                  height: mode.isTv ? 260 : 180,
                  margin: const EdgeInsets.fromLTRB(28, 6, 28, 20),
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(disney ? 12 : 8),
                    color: colors.surfaceContainerHighest,
                  ),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (featured != null)
                        MediaArt(
                          item: featured,
                          path: featured.backdropPath,
                          width: MediaQuery.sizeOf(context).width,
                          size: ArtSize.backdrop,
                          alignment: Alignment.centerRight,
                        ),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: featured == null
                                ? [
                                    colors.surfaceContainerHighest,
                                    colors.primary.withValues(alpha: .12),
                                  ]
                                : [
                                    const Color(0xF5080A0F),
                                    const Color(0xAA080A0F),
                                    Colors.transparent,
                                  ],
                            stops: featured == null ? null : const [0, .45, 1],
                          ),
                        ),
                      ),
                      Padding(
                        padding: EdgeInsets.all(mode.isTv ? 32 : 22),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              service.name,
                              style: TextStyle(
                                fontSize: mode.isTv ? 34 : 26,
                                fontWeight: FontWeight.w800,
                                color: featured == null
                                    ? colors.onSurface
                                    : Colors.white,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Text(
                              'Filme und Serien entdecken',
                              style: TextStyle(
                                fontSize: mode.isTv ? 19 : 14,
                                color: featured == null
                                    ? colors.onSurfaceVariant
                                    : Colors.white70,
                              ),
                            ),
                            const SizedBox(height: 16),
                            FilledButton.tonalIcon(
                              onPressed: () => widget.onOpen(service),
                              icon: const Icon(Icons.arrow_forward_rounded),
                              label: const Text('Katalog öffnen'),
                            ),
                          ],
                        ),
                      ),
                      if (snapshot.connectionState != ConnectionState.done)
                        const Align(
                          alignment: Alignment.bottomCenter,
                          child: LinearProgressIndicator(minHeight: 2),
                        ),
                    ],
                  ),
                ),
                if (snapshot.hasError)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 28),
                    child: TextButton.icon(
                      onPressed: () =>
                          setState(() => _loads.remove(service.providerId)),
                      icon: const Icon(Icons.refresh),
                      label: const Text('Katalog erneut laden'),
                    ),
                  ),
                if (data != null)
                  for (final kind in MediaKind.values)
                    if (data[kind]?.isNotEmpty == true)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 24),
                        child: PosterRow(
                          title:
                              '${kind == MediaKind.movie ? 'Filme' : 'Serien'} · ${service.name}',
                          items: data[kind]!,
                          onSeeAll: () => widget.onOpen(service),
                        ),
                      ),
              ],
            );
          },
        ),
      ],
    );
  }
}
