import '../../local/ui/local_files_screen.dart';
import '../../sources/ui/sources_settings_screen.dart';
import '../../desktop/desktop_settings_screen.dart';
import '../../desktop/platform.dart';
import '../../l10n/tx.dart';
import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import '../../addons/ui/addons_screen.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../catalog/continue_watching.dart';
import '../../catalog/media_item.dart';
import '../../design/app_design.dart';
import '../../design/app_palette.dart';
import '../../design/design_nav.dart';
import '../app/mobile_tabs.dart';
import '../widgets/settings_kit.dart';
import '../../design/app_tokens.dart';
import '../../models/offline_download.dart';
import '../../provider/bookmark_provider.dart';
import '../../provider/offline_download_provider.dart';
import '../../provider/recently_watched_provider.dart';
import '../../screens/common/about.dart';
import '../../screens/common/bookmark_screen.dart';
import '../../screens/common/downloads_screen.dart';
import '../../screens/common/server_status_screen.dart';
import '../../screens/common/settings.dart' as app_settings;
import '../../screens/common/language_choose.dart';
import '../../provider/settings_provider.dart';
import '../../screens/common/sync_screen.dart';
import '../../screens/user/edit_profile.dart';
import '../../screens/wellness/wellness_screen.dart';
import '../../services/auth_navigation_service.dart';
import '../../services/flixquest_auth_service.dart';
import '../widgets/media_rows.dart';
import '../widgets/page_kit.dart';
import '../widgets/pill_button.dart';
import '../widgets/section_header.dart';

/// The phone library and account tab. Local media is useful immediately and
/// remote profile data only enhances the header when it is available.
class MyAZonneScreen extends StatefulWidget {
  const MyAZonneScreen({super.key});

  @override
  State<MyAZonneScreen> createState() => _MyAZonneScreenState();
}

class _MyAZonneScreenState extends State<MyAZonneScreen> {
  User? _user;

  /// Leaving the guest session waits on the network; the pill spins until
  /// the sign-in page takes over.
  bool _signingIn = false;

  @override
  void initState() {
    super.initState();
    try {
      _user = FirebaseAuth.instance.currentUser;
    } catch (_) {
      _user = null;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_loadLocalLibrary());
    });
  }

  Future<void> _loadLocalLibrary() async {
    final downloads = context.read<OfflineDownloadProvider>();
    final bookmarks = context.read<BookmarkProvider>();
    final recent = context.read<RecentProvider>();
    if (downloads.downloads.isEmpty && !downloads.loading) {
      try {
        await downloads.refresh();
      } catch (_) {
        // The existing local snapshot, even an empty one, is still usable.
      }
    }
    await Future.wait<void>(<Future<void>>[
      _quietly(bookmarks.fetchBookmarks),
      _quietly(recent.fetchMovies),
      _quietly(recent.fetchEpisodes),
    ]);
  }

  Future<void> _quietly(Future<void> Function() load) async {
    try {
      await load();
    } catch (_) {
      // My AZonne is an offline-first surface. A stale local section is
      // preferable to an error replacing the whole page.
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final recent = context.watch<RecentProvider>();
    final bookmarks = context.watch<BookmarkProvider>();
    final downloads = context.watch<OfflineDownloadProvider>().downloads;
    final continueWatching = continueWatchingItems(
      movies: recent.movies,
      episodes: recent.episodes,
      upNext: recent.upNext,
    );
    final saved = <MediaItem>[
      ...bookmarks.movies.map(MediaItem.fromMovie),
      ...bookmarks.tvShows.map(MediaItem.fromSeries),
    ];

    final design = AppDesign.of(context);
    final kind = design.kind;
    final gutter = AppSpace.gutter(context);
    final title = DesignNav.destinations(design)
        .firstWhere((d) => d.tab == MobileTab.mine,
            orElse: () => NavDestination(MobileTab.mine, tr('my_flixquest'),
                PhosphorIcons.user(), PhosphorIcons.user()))
        .label;
    final listTitle = switch (kind) {
      DesignKind.prime || DesignKind.disney => tx('Watchlist'),
      DesignKind.apple => tx('Up Next'),
      _ => tr('my_list'),
    };
    final tabs = MobileTabScope.maybeOf(context);
    final more = DesignNav.overflow(design);
    Widget group(String heading, List<Widget> rows) => Padding(
          padding: EdgeInsets.fromLTRB(gutter, AppSpace.xxl, gutter, 0),
          child: SettingsGroup(title: heading, children: rows),
        );
    // The account block: the app's row (avatar, name, pill); the Netflix
    // and Disney+ styles' centred profile, as on their profile pages.
    final profile = Padding(
      padding: EdgeInsets.symmetric(horizontal: gutter),
      child: _ProfileHeader(
        user: _user,
        centered: kind == DesignKind.netflix || kind == DesignKind.disney,
        onProfile: () => _push(const ProfileEdit()),
        onSignIn: _leaveGuestSession,
        signingIn: _signingIn,
      ),
    );
    final library = <Widget>[
      if (kind == DesignKind.apple)
        group(tx('Library'), <Widget>[
          ListRow(
            icon: PhosphorIcons.bookmarkSimple(),
            label: listTitle,
            value: '${saved.length}',
            onTap: () => _push(const BookmarkScreen()),
          ),
          ListRow(
            icon: PhosphorIcons.downloadSimple(),
            label: tx('Downloaded'),
            value: '${downloads.length}',
            onTap: () => _push(const DownloadsScreen()),
          ),
        ]),
      if (continueWatching.isNotEmpty) ...<Widget>[
        const SizedBox(height: AppSpace.xxl),
        ContinueRow(
          title: tr('continue_watching'),
          items: continueWatching,
        ),
      ],
      if (saved.isNotEmpty) ...<Widget>[
        const SizedBox(height: AppSpace.xxl),
        PosterRow(
          title: listTitle,
          items: saved,
          onSeeAll: () => _push(const BookmarkScreen()),
        ),
      ],
      if (kind != DesignKind.apple) ...<Widget>[
        const SizedBox(height: AppSpace.xxl),
        SectionHeader(
          title: tr('downloads'),
          onSeeAll: () => _push(const DownloadsScreen()),
        ),
        if (downloads.isEmpty)
          Padding(
            padding: EdgeInsets.symmetric(
              horizontal: gutter,
              vertical: AppSpace.md,
            ),
            child: Text(
              tr('no_downloads_yet'),
              style: AppType.body.copyWith(color: palette.mutedText),
            ),
          )
        else
          for (final download in downloads.take(3))
            _DownloadSummaryRow(
              download: download,
              onTap: () => _push(const DownloadsScreen()),
            ),
      ],
    ];

    return ColoredBox(
      color: palette.page,
      child: SafeArea(
        bottom: false,
        child: ListView(
          padding: EdgeInsets.only(
            top: AppSpace.md,
            bottom: 112 + MediaQuery.paddingOf(context).bottom,
          ),
          children: <Widget>[
            Padding(
              padding: EdgeInsets.symmetric(horizontal: gutter),
              child: Text(
                title,
                textAlign: kind == DesignKind.disney
                    ? TextAlign.center
                    : TextAlign.start,
                style: AppType.scaled(context, AppType.pageTitle).copyWith(
                  color: palette.foreground,
                ),
              ),
            ),
            const SizedBox(height: AppSpace.xl),
            // The Prime Video style opens on the viewer's lists; the account
            // comes after them.
            if (kind != DesignKind.prime) profile,
            ...library,
            if (kind == DesignKind.prime) ...<Widget>[
              const SizedBox(height: AppSpace.xxl),
              profile,
            ],
            const SizedBox(height: AppSpace.xxl),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: gutter),
              child: WellnessPreviewCard(
                onTap: () => _push(const WellnessScreen()),
              ),
            ),
            // Pages this design's tab bar leaves out.
            if (more.isNotEmpty && tabs != null)
              group(tx('More'), <Widget>[
                for (final d in more)
                  ListRow(
                    key: ValueKey<String>('more-${d.tab.id}'),
                    icon: d.icon,
                    label: d.label,
                    onTap: () => tabs.select(d.tab),
                  ),
              ]),
            group(tx('Add-ons & sources'), <Widget>[
              ListRow(
                icon: PhosphorIcons.puzzlePiece(),
                label: tx('Add-ons'),
                onTap: () => _push(const AddonsScreen()),
              ),
              ListRow(
                icon: PhosphorIcons.magnet(),
                label: tx('Torrent streaming'),
                onTap: () => _push(const SourcesSettingsScreen.torrent()),
              ),
            ]),
            group(tr('settings'), <Widget>[
              ListRow(
                icon: PhosphorIcons.slidersHorizontal(),
                label: tr('settings'),
                onTap: () => _push(const app_settings.Settings()),
              ),
              if (isDesktop)
                ListRow(
                  key: const ValueKey<String>('mine-pc-settings'),
                  icon: PhosphorIcons.desktop(),
                  label: tx('PC'),
                  subtitle: tx('Player, HDR, tray, external player, downloads'),
                  onTap: () => _push(const DesktopSettingsScreen()),
                ),
              if (isDesktop)
                ListRow(
                  key: const ValueKey<String>('mine-local-files'),
                  icon: PhosphorIcons.hardDrives(),
                  label: tx('Local files'),
                  subtitle: tx('Your own movies and series on this PC'),
                  onTap: () => _push(const LocalFilesScreen()),
                ),
              // 4.5.1 item 3: the app language one tap from here in every
              // design, not only inside Settings.
              ListRow(
                key: const ValueKey<String>('mine-app-language'),
                icon: PhosphorIcons.translate(),
                label: tr('app_language'),
                trailing: Text(_appLanguageName(context)),
                onTap: () => _push(const AppLanguageChoose()),
              ),
              ListRow(
                icon: PhosphorIcons.arrowsDownUp(),
                label: tr('sync'),
                onTap: () => _push(const SyncScreen()),
              ),
              ListRow(
                icon: PhosphorIcons.database(),
                label: tr('check_server'),
                onTap: () => _push(const ServerStatusScreen()),
              ),
              ListRow(
                icon: PhosphorIcons.shareNetwork(),
                label: tr('shared_the_app'),
                showsNext: false,
                onTap: _shareApp,
              ),
              ListRow(
                icon: PhosphorIcons.info(),
                label: tr('about'),
                onTap: () => _push(const AboutPage()),
              ),
              // A guest has nothing to sign out of; the header offers
              // sign-in.
              if (_isSignedIn)
                ListRow(
                  icon: PhosphorIcons.signOut(),
                  label: tr('sign_out'),
                  destructive: true,
                  showsNext: false,
                  onTap: _confirmSignOut,
                ),
            ]),
          ],
        ),
      ),
    );
  }

  bool get _isSignedIn {
    final user = _user;
    return user != null && !user.isAnonymous;
  }

  Future<void> _shareApp() async {
    await Share.share(tr('share_text'));
  }

  Future<void> _confirmSignOut() async {
    final confirmed = await showConfirmDialog(
      context,
      icon: PhosphorIcons.signOut(),
      title: tr('sign_out'),
      message: tr('want_to_sign_out'),
      confirmLabel: tr('sign_out'),
      destructive: true,
    );
    if (confirmed != true || !mounted) return;
    await _signOut();
  }

  /// Guests sign in by discarding the anonymous account, as the old profile
  /// page did.
  Future<void> _leaveGuestSession() async {
    if (_signingIn) return;
    setState(() => _signingIn = true);
    try {
      try {
        await FirebaseAuth.instance.currentUser?.delete().timeout(
              const Duration(seconds: 10),
            );
      } catch (_) {
        // A guest session can still be cleared locally when offline.
      }
      await _signOut();
    } finally {
      if (mounted) setState(() => _signingIn = false);
    }
  }

  Future<void> _signOut() async {
    await AZonneAuthService.signOutGoogle();
    await FirebaseAuth.instance.signOut();
    if (!mounted) return;
    await AuthNavigationService.returnToSignedOutRoot(context);
  }

  void _push(Widget page) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => page),
    );
  }
}

class _ProfileHeader extends StatelessWidget {
  const _ProfileHeader({
    required this.user,
    required this.onProfile,
    required this.onSignIn,
    this.signingIn = false,
    this.centered = false,
  });

  final bool centered;
  final User? user;
  final VoidCallback onProfile;
  final VoidCallback onSignIn;
  final bool signingIn;

  @override
  Widget build(BuildContext context) {
    final user = this.user;
    final guest = user == null || user.isAnonymous;
    final fallback = _ProfileSnapshot(
      name: guest ? tr('guest') : _fallbackName(user),
      photoUrl: guest ? '' : user.photoURL ?? '',
      profileId: 0,
    );
    if (guest) {
      return _ProfileHeaderContent(
        centered: centered,
        profile: fallback,
        status: tr('guest'),
        actionLabel: tr('login_signup'),
        actionIcon: PhosphorIcons.signIn(),
        onAction: onSignIn,
        busy: signingIn,
      );
    }
    return StreamBuilder<_ProfileSnapshot>(
      initialData: fallback,
      stream: _profileUpdates(user.uid, fallback),
      builder: (context, snapshot) => _ProfileHeaderContent(
        centered: centered,
        profile: snapshot.data ?? fallback,
        status: tr('signed_in'),
        actionLabel: tr('profile'),
        actionIcon: PhosphorIcons.user(),
        onAction: onProfile,
      ),
    );
  }

  static String _fallbackName(User user) {
    final displayName = user.displayName?.trim();
    if (displayName != null && displayName.isNotEmpty) return displayName;
    final email = user.email ?? '';
    final localPart = email.split('@').first.trim();
    return localPart.isEmpty ? tr('not_available') : localPart;
  }

  Stream<_ProfileSnapshot> _profileUpdates(
    String uid,
    _ProfileSnapshot fallback,
  ) async* {
    try {
      await for (final document in FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .snapshots()) {
        final data = document.data();
        if (data == null) continue;
        yield _ProfileSnapshot(
          name: data['name']?.toString().trim().isNotEmpty == true
              ? data['name'].toString()
              : fallback.name,
          photoUrl: data['photoUrl']?.toString() ?? fallback.photoUrl,
          profileId: data['profileId'] ?? fallback.profileId,
        );
      }
    } catch (_) {
      // Keep the Firebase Auth fallback when profile metadata is unavailable.
    }
  }
}

class _ProfileHeaderContent extends StatelessWidget {
  const _ProfileHeaderContent({
    required this.profile,
    this.centered = false,
    required this.status,
    required this.actionLabel,
    required this.actionIcon,
    required this.onAction,
    this.busy = false,
  });

  final _ProfileSnapshot profile;
  final String status;
  final String actionLabel;
  final IconData actionIcon;
  final VoidCallback onAction;
  final bool busy;
  final bool centered;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    if (centered) {
      return Column(
        children: <Widget>[
          _ProfileAvatar(profile: profile, size: 84),
          const SizedBox(height: AppSpace.md),
          Text(
            profile.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppType.sectionHeader.copyWith(color: palette.foreground),
          ),
          const SizedBox(height: 2),
          Text(
            status,
            style: AppType.metadata.copyWith(color: palette.mutedText),
          ),
          const SizedBox(height: AppSpace.md),
          PillButton(
            label: actionLabel,
            icon: actionIcon,
            busy: busy,
            onPressed: onAction,
          ),
        ],
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        // The pill may take everything but the avatar and its gaps, so it
        // stays against the far end and gives way only when it must.
        final maxPill = (constraints.maxWidth -
                _ProfileAvatar.defaultSize -
                AppSpace.lg -
                AppSpace.md)
            .clamp(0.0, double.infinity);
        return Row(
          children: <Widget>[
            _ProfileAvatar(profile: profile),
            const SizedBox(width: AppSpace.lg),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    profile.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.sectionHeader.copyWith(
                      color: palette.foreground,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    status,
                    style: AppType.metadata.copyWith(color: palette.mutedText),
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppSpace.md),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxPill),
              child: PillButton(
                label: actionLabel,
                icon: actionIcon,
                busy: busy,
                onPressed: onAction,
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ProfileAvatar extends StatelessWidget {
  const _ProfileAvatar({required this.profile, this.size = defaultSize});

  static const defaultSize = 64.0;
  final double size;

  final _ProfileSnapshot profile;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    Widget asset() => Image.asset(
          'assets/images/profiles/${profile.profileId}.png',
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => Image.asset(
            'assets/images/profiles/0.png',
            fit: BoxFit.cover,
          ),
        );
    return Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: palette.hairline),
      ),
      // A person silhouette under the picture, so the circle is never an
      // empty ring while the image decodes or when it fails.
      child: ClipOval(
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            ColoredBox(
              color: palette.raisedSurface,
              child: Icon(
                PhosphorIcons.user(PhosphorIconsStyle.fill),
                size: size * .5,
                color: palette.mutedText,
              ),
            ),
            profile.photoUrl.trim().isEmpty
                ? asset()
                : Image.network(
                    profile.photoUrl,
                    fit: BoxFit.cover,
                    cacheWidth:
                        (size * MediaQuery.devicePixelRatioOf(context)).round(),
                    errorBuilder: (_, __, ___) => asset(),
                  ),
          ],
        ),
      ),
    );
  }
}

class _ProfileSnapshot {
  const _ProfileSnapshot({
    required this.name,
    required this.photoUrl,
    required this.profileId,
  });

  final String name;
  final String photoUrl;
  final Object profileId;
}

class _DownloadSummaryRow extends StatelessWidget {
  const _DownloadSummaryRow({required this.download, required this.onTap});

  final OfflineDownload download;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final failed = download.state == OfflineDownloadState.failed;
    // Always determinate: a failed or queued item must not look busy.
    final progress = download.isComplete
        ? 1.0
        : (download.progress / 100).clamp(0.0, 1.0).toDouble();
    return ListRow(
      icon: PhosphorIcons.downloadSimple(),
      label: download.title,
      subtitle: tr('download_status_${download.state.name}'),
      onTap: onTap,
      trailing: SizedBox(
        width: 76,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: <Widget>[
            Text(
              download.isComplete ? '100%' : '${download.progress.round()}%',
              style: AppType.metadata.copyWith(
                color: failed
                    ? Theme.of(context).colorScheme.error
                    : palette.mutedText,
              ),
            ),
            const SizedBox(height: 5),
            LinearProgressIndicator(
              value: progress,
              minHeight: 3,
              borderRadius: BorderRadius.circular(AppRadii.chip),
              backgroundColor: palette.idleFill,
            ),
          ],
        ),
      ),
    );
  }
}

/// The app language, named as the language picker names it.
String _appLanguageName(BuildContext context) {
  final code = context.watch<SettingsProvider>().appLanguage;
  for (final l in appLanguageChoices()) {
    if (l.languageCode == code) return l.languageName;
  }
  return code;
}
