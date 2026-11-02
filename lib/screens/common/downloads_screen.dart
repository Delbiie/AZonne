import 'package:cached_network_image/cached_network_image.dart';
import '../../mobile/widgets/decode_size.dart';
import '../../l10n/tx.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:provider/provider.dart';

import '../../models/offline_download.dart';
import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../mobile/widgets/page_kit.dart';
import '../../provider/offline_download_provider.dart';
import '../../services/offline_download_service.dart';
import '../../ui_components/app_ui_components.dart';
import 'offline_player_screen.dart';
import '../../widgets/playback_action.dart';

import '../../l10n/number_format.dart';
import '../../design/toast.dart';

class DownloadsScreen extends StatelessWidget {
  const DownloadsScreen({super.key, this.embedded = false});

  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<OfflineDownloadProvider>();
    final palette = AppPalette.of(context);
    final content = RefreshIndicator(
      color: palette.foreground,
      backgroundColor: palette.raisedSurface,
      onRefresh: provider.refresh,
      child: provider.downloads.isEmpty
          ? _EmptyDownloads(loading: provider.loading)
          : LayoutBuilder(builder: (context, box) {
              final gutter = AppSpace.gutter(context);
              final pad = EdgeInsets.fromLTRB(
                gutter,
                embedded ? 20 : 12,
                gutter,
                112 + MediaQuery.paddingOf(context).bottom,
              );
              final items = provider.downloads;
              // PC: cards in columns (about 620 px each) instead of one
              // readable-width list in the middle of the screen.
              final cols = box.maxWidth >= AppBreakpoints.wide
                  ? ((box.maxWidth - 2 * gutter + 16) / 636).floor().clamp(2, 4)
                  : 1;
              if (cols == 1) {
                return CustomScrollView(
                  slivers: <Widget>[
                    SliverReadableWidth(
                      slivers: <Widget>[
                        SliverPadding(
                          padding: pad,
                          sliver: SliverList.separated(
                            itemCount: items.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(height: 12),
                            itemBuilder: (context, index) =>
                                _DownloadCard(download: items[index]),
                          ),
                        ),
                      ],
                    ),
                  ],
                );
              }
              final rows = (items.length + cols - 1) ~/ cols;
              return ListView.separated(
                key: const ValueKey<String>('downloads-wide'),
                padding: pad,
                itemCount: rows,
                separatorBuilder: (_, __) => const SizedBox(height: 16),
                itemBuilder: (context, r) => Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    for (var c = 0; c < cols; c++) ...<Widget>[
                      if (c > 0) const SizedBox(width: 16),
                      Expanded(
                        child: r * cols + c < items.length
                            ? _DownloadCard(download: items[r * cols + c])
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ),
              );
            }),
    );

    if (embedded) {
      return SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
              child: Text(
                tr('downloads'),
                style: AppType.scaled(context, AppType.pageTitle)
                    .copyWith(color: palette.foreground),
              ),
            ),
            if (provider.error != null) _ErrorBanner(message: provider.error!),
            Expanded(child: content),
          ],
        ),
      );
    }

    return Scaffold(
      backgroundColor: palette.page,
      appBar: PageAppBar(title: tr('downloads')),
      body: Column(
        children: [
          if (provider.error != null) _ErrorBanner(message: provider.error!),
          Expanded(child: content),
        ],
      ),
    );
  }
}

class _EmptyDownloads extends StatelessWidget {
  const _EmptyDownloads({required this.loading});

  final bool loading;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(32),
      children: [
        SizedBox(height: MediaQuery.sizeOf(context).height * .18),
        Icon(
          loading ? PhosphorIcons.cloudArrowDown() : PhosphorIcons.download(),
          size: 48,
          color: palette.mutedText,
        ),
        const SizedBox(height: 20),
        Text(
          loading ? tr('loading_downloads') : tr('no_downloads_yet'),
          textAlign: TextAlign.center,
          style: AppType.sectionHeader.copyWith(color: palette.foreground),
        ),
        if (!loading) ...[
          const SizedBox(height: 8),
          Text(
            _localized(
              context,
              'downloads_empty_hint',
              tx('Download a movie or episode from its details page to watch it offline.'),
            ),
            textAlign: TextAlign.center,
            style: AppType.body.copyWith(color: palette.mutedText),
          ),
        ],
      ],
    );
  }
}

class _DownloadCard extends StatelessWidget {
  const _DownloadCard({required this.download});

  final OfflineDownload download;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final palette = AppPalette.of(context);
    final export =
        context.select<OfflineDownloadProvider, OfflineExportProgress?>(
      (provider) => provider.exportFor(download.id),
    );
    return Material(
      color: palette.surface,
      borderRadius: BorderRadius.circular(AppRadii.card),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: download.isComplete ? () => _playOffline(context) : null,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Poster(url: download.posterUrl),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      download.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                    ),
                    if (download.subtitle?.isNotEmpty == true) ...[
                      const SizedBox(height: 2),
                      Text(
                        download.subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 10,
                      runSpacing: 7,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        _StatusChip(download: download),
                        _DownloadMetadata(
                          icon: PhosphorIcons.gauge(),
                          label: download.quality,
                        ),
                        _DownloadMetadata(
                          icon: PhosphorIcons.hardDrive(),
                          label: _totalSizeText(download),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    if (export != null) ...[
                      Row(
                        children: [
                          Icon(
                            PhosphorIcons.filmReel(),
                            size: 14,
                            color: palette.mutedText,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            export.progress == null
                                ? tx('Preparing export…')
                                : tx(
                                    'Preparing export {0}%', [export.progress]),
                            style: Theme.of(context)
                                .textTheme
                                .labelSmall
                                ?.copyWith(
                                  color: palette.mutedText,
                                  fontWeight: FontWeight.w700,
                                ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                    ],
                    LinearProgressIndicator(
                      value: export != null
                          ? export.progress == null
                              ? null
                              : export.progress! / 100
                          : download.isComplete
                              ? 1
                              : download.progress > 0
                                  ? download.progress / 100
                                  : null,
                      minHeight: 5,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    const SizedBox(height: 5),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _progressText(download),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context)
                                .textTheme
                                .labelSmall
                                ?.copyWith(color: colors.onSurfaceVariant),
                          ),
                        ),
                        if (download.state ==
                            OfflineDownloadState.downloading) ...[
                          const SizedBox(width: 8),
                          Icon(
                            PhosphorIcons.speedometer(),
                            size: 14,
                            color: palette.mutedText,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            download.networkRateBytesPerSecond > 0
                                ? '${_formatBytes(download.networkRateBytesPerSecond.round())}/s'
                                : tx('Starting…'),
                            style: Theme.of(context)
                                .textTheme
                                .labelSmall
                                ?.copyWith(
                                  color: palette.mutedText,
                                  fontWeight: FontWeight.w700,
                                ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              _DownloadActions(download: download),
            ],
          ),
        ),
      ),
    );
  }

  String _progressText(OfflineDownload item) {
    final downloaded = _formatBytes(item.bytesDownloaded);
    if (item.isComplete) return downloaded;
    if (item.progress > 0) {
      return tx('{0}%  •  {1} downloaded',
          [item.progress.toLocalFixed(0), downloaded]);
    }
    return tx('{0} downloaded', [downloaded]);
  }

  Future<void> _playOffline(BuildContext context) =>
      PlaybackAction.run(context, () async {
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => OfflinePlayerScreen(download: download),
          ),
        );
      });
}

class _DownloadMetadata extends StatelessWidget {
  const _DownloadMetadata({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: colors.onSurfaceVariant),
        const SizedBox(width: 4),
        Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: colors.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
        ),
      ],
    );
  }
}

class _Poster extends StatelessWidget {
  const _Poster({required this.url});

  final String? url;

  @override
  Widget build(BuildContext context) {
    final fallback = ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Center(child: Icon(PhosphorIcons.filmSlate(), size: 28)),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadii.card),
      child: SizedBox(
        width: 76,
        height: 112,
        child: url == null || url!.isEmpty
            ? fallback
            : CachedNetworkImage(
                imageUrl: url!,
                fit: BoxFit.cover,
                memCacheWidth: decodeWidth(context, 76),
                placeholder: (_, __) => const AppCachedImagePlaceholder(),
                errorWidget: (_, __, ___) => fallback,
              ),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.download});

  final OfflineDownload download;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final error = Theme.of(context).colorScheme.error;
    final (label, color) = switch (download.state) {
      OfflineDownloadState.completed => (
          _localized(context, 'download_status_completed', tx('Downloaded')),
          palette.mutedText
        ),
      OfflineDownloadState.downloading => (
          _localized(context, 'download_status_downloading', tx('Downloading')),
          palette.mutedText
        ),
      OfflineDownloadState.queued => (
          _localized(context, 'download_status_queued', tx('Queued')),
          palette.mutedText
        ),
      OfflineDownloadState.stopped => (
          _localized(context, 'download_status_stopped', tx('Paused')),
          palette.mutedText
        ),
      OfflineDownloadState.failed => (
          _localized(context, 'download_status_failed', tx('Failed')),
          error
        ),
      OfflineDownloadState.removing => (
          _localized(context, 'download_status_removing', tx('Removing')),
          palette.mutedText
        ),
      OfflineDownloadState.restarting => (
          _localized(context, 'download_status_restarting', tx('Restarting')),
          palette.mutedText
        ),
      OfflineDownloadState.unknown => (
          _localized(context, 'download_status_unknown', tx('Unknown')),
          palette.mutedText
        ),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .13),
        borderRadius: BorderRadius.circular(AppRadii.chip),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: color),
      ),
    );
  }
}

/// The translation of [key], or [fallback] where no localization is loaded.
String _localized(BuildContext context, String key, String fallback) {
  if (EasyLocalization.of(context) == null) return fallback;
  final localized = context.tr(key);
  return localized == key ? fallback : localized;
}

class _DownloadActions extends StatelessWidget {
  const _DownloadActions({required this.download});

  final OfflineDownload download;

  @override
  Widget build(BuildContext context) {
    final provider = context.read<OfflineDownloadProvider>();
    final palette = AppPalette.of(context);
    return IconButton(
      key: ValueKey('download-actions-${download.id}'),
      tooltip: tx('Download options'),
      style: IconButton.styleFrom(
        backgroundColor: palette.idleFill,
        foregroundColor: palette.mutedText,
      ),
      icon: Icon(PhosphorIcons.dotsThreeVertical(PhosphorIconsStyle.bold)),
      onPressed: () async {
        final action = await showAppSheet<_DownloadAction>(
          context,
          builder: (_) => _DownloadActionsSheet(download: download),
        );
        switch (action) {
          case _DownloadAction.pause:
            await provider.pause(download.id);
          case _DownloadAction.resume:
            await provider.resume(download.id);
          case _DownloadAction.retry:
            await provider.retry(download.id);
          case _DownloadAction.openExternal:
            if (context.mounted) await _openExternal(context, provider);
          case _DownloadAction.saveCopy:
            if (context.mounted) await _saveCopy(context, provider);
          case _DownloadAction.delete:
            await provider.remove(download.id);
          case null:
            break;
        }
      },
    );
  }

  Future<void> _openExternal(
    BuildContext context,
    OfflineDownloadProvider provider,
  ) async {
    await _runExportAction(
      context,
      analyticsAction: 'open_external',
      operation: () async {
        await provider.openExternal(download.id);
        return false;
      },
    );
  }

  Future<void> _saveCopy(
    BuildContext context,
    OfflineDownloadProvider provider,
  ) async {
    await _runExportAction(
      context,
      analyticsAction: 'save_copy',
      operation: () => provider.saveCopy(download.id),
      successMessage: tx('Video copy saved'),
    );
  }

  Future<void> _runExportAction(
    BuildContext context, {
    required String analyticsAction,
    required Future<bool> Function() operation,
    String? successMessage,
  }) async {
    try {
      final completed = await operation();
      if (completed && successMessage != null && context.mounted) {
        showToast(context, successMessage);
      }
    } catch (error) {
      if (!context.mounted) return;
      showToast(context, _exportErrorMessage(error));
    }
  }
}

enum _DownloadAction { pause, resume, retry, openExternal, saveCopy, delete }

String _exportErrorMessage(Object error) => error is PlatformException
    ? error.message ?? tx('Could not prepare this video.')
    : tx('Could not prepare this video.');

class _DownloadActionsSheet extends StatelessWidget {
  const _DownloadActionsSheet({required this.download});

  final OfflineDownload download;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final palette = AppPalette.of(context);
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .82,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 2, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    color: palette.idleFill,
                    borderRadius: BorderRadius.circular(AppRadii.card),
                  ),
                  child: Icon(
                    PhosphorIcons.downloadSimple(PhosphorIconsStyle.bold),
                    color: palette.foreground,
                  ),
                ),
                const SizedBox(width: 13),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        download.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${download.quality}  •  ${_totalSizeText(download)}',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 22),
            if (download.isComplete) ...[
              _DownloadActionTile(
                icon: PhosphorIcons.playCircle(PhosphorIconsStyle.fill),
                title: tx('Open with another player'),
                subtitle:
                    tx('Choose any compatible video player on this device'),
                onTap: () =>
                    Navigator.pop(context, _DownloadAction.openExternal),
              ),
              const SizedBox(height: 10),
              _DownloadActionTile(
                icon: PhosphorIcons.folderOpen(PhosphorIconsStyle.bold),
                title: tx('Save a copy'),
                subtitle: tx('Choose a folder using your device file explorer'),
                onTap: () => Navigator.pop(context, _DownloadAction.saveCopy),
              ),
              const SizedBox(height: 10),
            ],
            if (download.isActive)
              _DownloadActionTile(
                icon: PhosphorIcons.pause(PhosphorIconsStyle.fill),
                title: tx('Pause download'),
                subtitle: tx('You can continue from the same point later'),
                onTap: () => Navigator.pop(context, _DownloadAction.pause),
              ),
            if (download.state == OfflineDownloadState.stopped)
              _DownloadActionTile(
                icon: PhosphorIcons.play(PhosphorIconsStyle.fill),
                title: tx('Resume download'),
                subtitle: tx('Continue saving this video'),
                onTap: () => Navigator.pop(context, _DownloadAction.resume),
              ),
            if (download.state == OfflineDownloadState.failed)
              _DownloadActionTile(
                icon: PhosphorIcons.arrowClockwise(PhosphorIconsStyle.bold),
                title: tx('Retry download'),
                subtitle: tx('Try downloading this video again'),
                onTap: () => Navigator.pop(context, _DownloadAction.retry),
              ),
            if (download.isActive ||
                download.state == OfflineDownloadState.stopped ||
                download.state == OfflineDownloadState.failed)
              const SizedBox(height: 10),
            _DownloadActionTile(
              icon: PhosphorIcons.trash(PhosphorIconsStyle.bold),
              title: tx('Delete download'),
              subtitle: download.isComplete
                  ? tx('Remove the saved video from this device')
                  : tx('Cancel and remove downloaded data'),
              destructive: true,
              onTap: () => Navigator.pop(context, _DownloadAction.delete),
            ),
            const SizedBox(height: 14),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(_localized(context, 'cancel', tx('Cancel'))),
            ),
          ],
        ),
      ),
    );
  }
}

class _DownloadActionTile extends StatelessWidget {
  const _DownloadActionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.destructive = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final palette = AppPalette.of(context);
    final accent = destructive ? colors.error : palette.foreground;
    return Material(
      color:
          destructive ? colors.error.withValues(alpha: .08) : palette.idleFill,
      borderRadius: BorderRadius.circular(AppRadii.card),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadii.card),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: destructive
                      ? colors.error.withValues(alpha: .13)
                      : palette.surface,
                  borderRadius: BorderRadius.circular(AppRadii.card),
                ),
                child: Icon(icon, size: 21, color: accent),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            color: destructive ? colors.error : null,
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                    ),
                  ],
                ),
              ),
              Icon(
                PhosphorIcons.caretRight(),
                size: 18,
                color: destructive ? colors.error : colors.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _totalSizeText(OfflineDownload download) {
  final total = download.totalBytes;
  if (total <= 0) return tx('Calculating size');
  final prefix = download.totalBytesIsEstimated ? '~' : '';
  return '$prefix${_formatBytes(total)}';
}

String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return tx('{0} KB', [kb.toLocalFixed(1)]);
  final mb = kb / 1024;
  if (mb < 1024) return tx('{0} MB', [mb.toLocalFixed(1)]);
  return tx('{0} GB', [(mb / 1024).toLocalFixed(2)]);
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return MaterialBanner(
      content: Text(message),
      leading: Icon(
        PhosphorIcons.warningCircle(),
        color: Theme.of(context).colorScheme.error,
      ),
      actions: [
        TextButton(
          onPressed: context.read<OfflineDownloadProvider>().refresh,
          child: Text(_localized(context, 'retry', tx('Retry'))),
        ),
      ],
    );
  }
}
