import 'package:flutter/foundation.dart';
import '../../l10n/tx.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../mobile/widgets/page_kit.dart';
import '../../mobile/widgets/settings_kit.dart';

/// AZonne's product version. The Windows executable also carries its build ID.
const String proVersion = '5.0.0-azonne.preview';

/// A getter, so switching the app language re-reads it.
String get proCopyright => tx(
    'AZonne modifications © 2026 Winston.\nUpstream software © 2018–2026 Beamlak Aschalew. GNU GPL v3.');

const String upstreamRepo = 'https://github.com/beamlakaschalew/cinemax';
const String gplUrl = 'https://www.gnu.org/licenses/gpl-3.0.html';

/// Adds the licences of the fonts the layout presets bring and of the
/// player's FFmpeg audio decoders to the app's Open source licences page.
void registerProFontLicenses() {
  LicenseRegistry.addLicense(() async* {
    for (final (package, file) in <(String, String)>[
      (tx('Roboto font'), 'assets/fonts/Roboto/LICENSE.txt'),
      (tx('Inter font'), 'assets/fonts/Inter/LICENSE.txt'),
      // The player's FFmpeg audio decoders (LGPL v2.1+, packaged GPL v3).
      ('FFmpeg', 'assets/licenses/FFMPEG_LICENSE.txt'),
    ]) {
      try {
        yield LicenseEntryWithLineBreaks(
            <String>[package], await rootBundle.loadString(file));
      } catch (_) {}
    }
  });
}

/// What AZonne changes, one line each. A getter, so the About page
/// follows a language switch (a variable kept the first language read).
List<(String, String)> get proChanges => <(String, String)>[
      (
        tx('AZonne for Windows'),
        tx('Compact desktop browsing and a full-screen TV experience, with local mode and theme preferences, controller navigation and an on-screen keyboard.')
      ),
      (
        tx('Independent accounts'),
        tx('AZonne accounts keep viewer profiles, devices, viewing history, add-ons and personal preferences together. Guest use remains local. Email and Google sign-in depend on the configured authentication providers.')
      ),
      (
        tx('Compact title details'),
        tx('Movie, series, season and episode pages keep navigation, playback and information close together. Statistics use clean posters and episode images without rating overlays.')
      ),
      (
        tx('RPDB posters'),
        tx('Optional Rating Poster DB covers (free tier) for movies and series, falling back to TMDB artwork.')
      ),
      (
        tx('Stremio add-ons'),
        tx('Install Stremio add-ons by URL: catalog rows, details pages, streams (played in-app or handed to another app), subtitles and search.')
      ),
      (
        tx('AZonne add-ons'),
        tx('A JSON add-on format for designs (themes), sound packs and home layouts, plus bundles of Stremio add-ons.')
      ),
      (
        tx('Discover'),
        tx('Add-ons from several public sources, grouped by what they really do (checked in the background): catalogs, streams, torrents, subtitles, info, search, TV, anime, regional, designs and tools. Filters, sorting and search; add-ons that need a debrid account are hidden unless you ask for them.')
      ),
      (
        tx('Add-on Browser'),
        tx('A tab to browse every installed add-on\'s playlists, with see-all pages and search within an add-on.')
      ),
      (tx('Resume'), tx('Add-on playback carries on where you stopped.')),
      (
        tx('Built-in add-ons'),
        tx('18 free, legal add-ons built into the app: Internet Archive films and torrents, Blender open movies, OpenSubtitles, captions, Wikipedia, TMDB catalogs, Kitsu anime, iptv-org and Free-TV channels.')
      ),
      (
        tx('Ratings'),
        tx('IMDb, Rotten Tomatoes, Metacritic and TMDB ratings on cards and details in every layout, styled to match it; choose which to show.')
      ),
      (
        tx('Source list'),
        tx('Sort and filter streams by quality, HDR and Dolby Vision, codec, audio, language (flags), add-on and kind (direct, torrent, debrid), with badges in your layout\'s style and a bitrate estimate.')
      ),
      (
        tx('Smarter auto-play'),
        tx('Picks the best stream your connection or the torrent swarm can play without buffering, warms it up during the countdown, and moves to a lighter stream at the same spot when playback keeps buffering.')
      ),
      (
        tx('No ads or tracking'),
        tx('No ads, pop-ups, update prompts or analytics; your own TMDB key can be set in Settings.')
      ),
      (
        tx('Torrent streaming'),
        tx('A built-in torrent engine streams torrents from add-ons without a debrid service: buffering with peers, speed and progress, then the app\'s player; data is removed when playback ends. Upload, cache, Wi-Fi only and connection settings.')
      ),
      (
        tx('Best source on Play'),
        tx('Play asks every built-in server and every stream add-on at once, ranks what they find by quality and plays the best after a countdown, with Choose another; when a source fails or stalls the next one starts.')
      ),
      (
        tx('Layout presets'),
        tx('Netflix-style, Prime Video-style, Apple TV-style and Disney+-style layouts besides AZonne classic: tabs, home rows, cards, details page, type, colours and motion. In Settings and as Design add-ons.')
      ),
      (
        tx('Add-on setup'),
        tx('Configurable Stremio add-ons are set up in the app, with a form built from the add-on\'s settings or its own setup page; change the settings later. Keys stay in secure storage.')
      ),
      (
        tx('Hosted instances'),
        tx('Checked free public servers for popular add-ons in Discover, marked when they need setup.')
      ),
      (
        tx('Fonts'),
        tx('Roboto (Apache License 2.0) and Inter (SIL Open Font License 1.1) for the presets; licences under Open source licences.')
      ),
      (
        tx('Streaming-app designs'),
        tx('Each preset redone in depth: its own tab bar, home header and scrolling, cards (add-on titles too), details, search, library, add-ons screens, source chooser, player accents, settings, dialogs, sheets and snackbars.')
      ),
      (
        tx('Language-aware playback'),
        tx('Play prefers streams in the app language, then English, also when it moves to a better source. Every player opens full screen.')
      ),
      (
        tx('German'),
        tx('The whole app in German, switchable without a restart.')
      ),
      (
        tx('Simpler settings'),
        tx('Grouped into Account, Appearance, Playback, Sources & add-ons, Torrent, Downloads, Storage and About; duplicate settings removed, your choices carried over.')
      ),
      (
        tx('Player per design'),
        tx('The player controls are laid out like each app: Netflix\'s labelled action row, Prime Video\'s X-Ray facts on pause, Apple TV\'s glass panel and Disney+\'s ringed play button, with the time left.')
      ),
      (
        tx('Screens per design'),
        tx('The source chooser, Discover and the add-on manager and setup are drawn as each app\'s own sheets, browse and settings pages.')
      ),
      (
        tx('Streaming services row'),
        tx('Services shown as monogram tiles instead of brand logos.')
      ),
      (
        tx('TV settings and fixes'),
        tx('TV settings grouped as on phones, the doubled Torrent streaming heading removed, German labels fitted on narrow phones.')
      ),
      (
        tx('Audio language'),
        tx('Pick the audio track in the player. It starts in the app language, else English, for torrents (MKV, MP4) and HLS streams alike.')
      ),
      (
        tx('Built-in first, then better'),
        tx('Play starts the built-in AZonne stream at once, then moves at the same spot to a better torrent in the same language once enough of it is downloaded, keeping audio and subtitles. If the torrent slows down, the built-in stream takes over again.')
      ),
      (
        tx('Subtitles by audio'),
        tx('Subtitles stay off for English or German audio. For other languages (e.g. Japanese anime) they turn on in the app language, else English or German.')
      ),
      (
        tx('Mini player'),
        tx('Swipe down on the full-screen video to keep watching in a small window while you browse. Drag it to a corner, tap it to go back, swipe it away or tap X to close.')
      ),
      (
        tx('Resume cache'),
        tx('Continue Watching under 8 days old plays the same source again, torrents straight from storage. Up to 50 GB (adjustable in Storage), nothing reserved, 2 GB always stay free.')
      ),
      (
        tx('Faster search'),
        tx('All sources are asked at once with shorter deadlines, and Play decides as soon as a good stream in your language is in.')
      ),
      (
        tx('Language switch'),
        tx('Changing the app language updates every screen at once.')
      ),
      (
        tx('Language button'),
        tx('The player has its own Language sheet in every design: the audio tracks, plus the best source in each other language, which plays from the same spot. Auto-play keeps to the app language, then English, also with few seeders.')
      ),
      (
        tx('Play all'),
        tx('Playlists and add-on catalogs can be played one title after another; titles without a playable stream are skipped.')
      ),
      (
        tx('Decimal comma'),
        tx('Numbers such as ratings and sizes use a decimal comma in German.')
      ),
      (
        tx('Audio tracks in the file'),
        tx('Torrents with several languages in one file list every audio track by language, format and channels (e.g. German, Dolby Digital 5.1) and switch at once at the same spot. Dolby Digital, Dolby Digital Plus, DTS and TrueHD play through a built-in FFmpeg decoder; a track the device still cannot play is greyed out. Your pick is kept for the whole series.')
      ),
      (
        tx('Fresh look'),
        tx('Every screen reworked in each design: Continue Watching right under the top title, tab markers next to their label, a wide details page on PC, loading shimmers instead of spinners, and readable titles on cards without artwork.')
      ),
      (
        tx('Settings search'),
        tx('Find any setting by typing. Poster quality now reads Original, High or Standard, and the accent colours are fewer and clearly different.')
      ),
      (
        tx('Welcome'),
        tx('A short welcome on first start to pick the language and the look; skip it any time.')
      ),
      (
        tx('Clearer add-on setup'),
        tx('Install waits until every required field is filled in and says which one is missing.')
      ),
      (
        tx('Fixes'),
        tx('Language names instead of flag symbols in the source list, the rating star everywhere, one message at a time instead of a queue, and the profile picture placeholder.')
      ),
      (
        tx('Live TV'),
        tx('German and international free-to-air channels straight from the broadcasters (Das Erste, ZDF, arte, DW, France 24 and more), your language first, with now and next and a TV guide. Some German channels only play in Germany.')
      ),
      (
        tx('Content in your language'),
        tx('Titles, overviews, seasons and episodes always follow the app language and change with it at once; English fills in where a text is missing.')
      ),
      (
        tx('Play on every page'),
        tx('A Play button on every movie and series page, also for titles without a date or seasons.')
      ),
      (
        tx('Reliable torrents'),
        tx('No more giving up after 30 seconds: each torrent is checked for a few seconds first (peers and speed against what the video needs), slow ones make way for the next in your language, and “Checking source…” shows peers and speed. The source list shows a health badge.')
      ),
      (
        tx('Speed test'),
        tx('A short speed test in the background picks streams your connection plays without buffering (“Limit quality to my connection”); on mobile data it uses at most 25 MB.')
      ),
      (
        tx('Skip intro and credits'),
        tx('Intros and credits come from TheIntroDB, AniSkip, chapters and your own skips. The first episode of a season you watch shows the intro with a Skip button, the following ones skip it; the credits count down to the next episode. Both can be turned off.')
      ),
      (
        tx('Controllers'),
        tx('PS5 DualSense, PS4 and Xbox controllers on Windows and Android: the D-pad moves through every screen, an on-screen keyboard for text, and the player on the buttons.')
      ),
      (
        tx('PC window'),
        tx('A borderless window with its own title bar that starts in full screen (F11, Esc), and a mini player outside the app (Ctrl+P): always on top, resizable, back where you left it.')
      ),
      (
        tx('Big screens'),
        tx('On monitors 1920 to 3440 pixels wide, details, settings, About, add-ons, downloads, search and New & Hot use the whole width with columns and a side menu; arrows on rows on hover, right-click for the title menu.')
      ),
      (
        tx('Add-on sync'),
        tx('Installed add-ons follow you to your other devices with your account.')
      ),
      (
        tx('Card buttons'),
        tx('The Play button on cards no longer covers ratings or titles.')
      ),
      (
        tx('German keyboard'),
        tx('On the PC, AltGr+Q types @ and never closes the app, so e-mail addresses can be typed at sign-in.')
      ),
      (
        tx('Fixes in 4.7.1'),
        tx('German labels for source sorting and types, title status, spoken languages, design names and playlist counts; the top carousel no longer moves on while a controller is on it.')
      ),
      (
        tx('Languages at a glance'),
        tx('Flags show the audio languages of every source. Torrentio is asked for your language, names like [ger eng], German.DL or Multi-Sub are read correctly, and once a file has played its real audio tracks count.')
      ),
      (
        tx('Patience with torrents'),
        tx('Before a torrent plays, its live peers and speed are checked. It gets a generous warm-up (about 35 s, longer while speed or peers are still rising) and only counts as without peers after 60 s.')
      ),
      (
        tx('Playback without buffering'),
        tx('From the measured speed and the video bitrate the app works out how much to load first so the video plays to the end without stopping, also from a Continue Watching spot; progress, time left, peers and speed are shown.')
      ),
      (
        tx('Fast start'),
        tx('If the best torrent needs long, a lighter source in the same language starts at once while the best one keeps loading, then playback moves over at the same spot and in the same audio language (English only to your language).')
      ),
      (
        tx('Only real video files'),
        tx('Torrents with only samples, archives or programs are skipped before anything is downloaded, and in season packs the right episode is picked.')
      ),
      (
        tx('Fixes in 4.7.5'),
        tx('On the PC a failed switch to the better source keeps the current one playing, and the HDR window, external player and copied link use the source that is playing; prepared next torrents are removed when you leave.')
      ),
      (
        tx('Fixes in 4.7.6'),
        tx('Torrents now load the start of the video first, so a fast swarm starts playing within seconds instead of sitting at 0 %; the buffering progress counts every byte that arrives, and less is buffered first when the download is much faster than the video.')
      ),
      (
        tx('Fixes in 4.7.7'),
        tx('On the PC the window now reflows instead of zooming when you resize it, keeps its page and layout in every state (maximised, full screen, snapped, small player window), remembers being maximised, fits 800 × 500 up to 4K screens, and "/" opens the search on German keyboards.')
      ),
      (
        tx('Fixes in 4.7.8'),
        tx('Controllers: a PS5 DualSense or PS4 controller over Bluetooth or USB is now read directly on the PC, so buttons, triggers and sticks respond reliably and keep working after sleep, reconnecting or switching windows; held directions speed up, the D-pad no longer gets stuck where a page has nothing to select, and on Android the D-pad and L2 / R2 also work when the phone reports them as axes.')
      ),
      (
        tx('Fixes in 4.7.9'),
        tx('On the PC the controller and the arrow keys now move row by row through every page and design, the hero and the end of a page are always reachable, the focus ring sits on what is selected, and the right stick scrolls smoothly.')
      ),
      (
        tx('New in 4.8.0: local files'),
        tx('On the PC, AZonne finds the films and episodes in folders you choose (or files you add), recognises them from the file name, TMDB and the running time, and if you like with AI frame recognition (OpenAI, xAI Grok, Anthropic Claude or a local OpenAI-compatible server such as OmniRoute), with a confidence for every file. Matches of 90 % and more are added on their own; the rest wait for your review. Wherever you press Play, a title or episode you have on this PC plays from the file at once; everything else uses the normal sources.')
      ),
      (
        tx('Local files'),
        tx('Under Local files you manage the watch folders, see every file with poster and confidence, filter what needs review, link a file to a film or episode by hand, re-run the recognition, remove a file from the library or (after a separate confirmation) delete it from the disk. API keys and sign-ins are stored encrypted with Windows (DPAPI) and never synced.')
      ),
      (
        tx('Fixes in 4.8.1'),
        tx('On the PC every common video type plays and is recognised (MKV, MP4, AVI, WebM, TS/M2TS, MPG/VOB, WMV, FLV, OGV, 3GP, RMVB and more); ffmpeg is found also when installed with WinGet; "Test file" shows what works. The AI frame recognition now really starts, also for files with meaningless names, shows its progress and the best guess, and explains provider errors. Minimising, restoring and resizing the window work again, also from full screen.')
      ),
      (
        tx('New in 4.8.1: names and metadata'),
        tx('Once a file is identified (from 90 % on, or by you), AZonne renames it to "Title (Year)" or "Show (Year) - S02E03 - Episode title", with subtitles and other files of the same name, optionally sorted into Movies and Series folders, and writes a .nfo for Kodi and Jellyfin. Nothing is overwritten, playing files wait, and every rename can be undone, one file or the whole last run. Files with a .nfo are recognised at once.')
      ),
      (
        tx('Branding'),
        tx('AZonne has its own Windows name, icons and portable launcher. Existing local data can be imported without replacing the original installation.')
      ),
    ];

/// The About page's AZonne part: what changed, credit and licence.
class ProAboutSection extends StatelessWidget {
  const ProAboutSection({super.key});

  @override
  Widget build(BuildContext context) {
    final g = groups(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[g[0], const SizedBox(height: AppSpace.xxl), g[1]],
    );
  }

  /// The two groups (what changed, licence), also laid out side by side on
  /// a PC.
  static List<SettingsGroup> groups(BuildContext context) {
    final palette = AppPalette.of(context);
    return <SettingsGroup>[
      SettingsGroup(
        title: tx('AZonne'),
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.all(AppSpace.lg),
            child: Text(
              tx('AZonne is an independent Windows adaptation of the open-source project by Beamlak Aschalew. It is maintained by Winston and is not endorsed by the original developers. Please report AZonne-specific issues to its maintainer.'),
              style: AppType.body.copyWith(color: palette.secondaryText),
            ),
          ),
          for (final (title, line) in proChanges)
            ListRow(
              icon: PhosphorIcons.sparkle(),
              label: title,
              subtitle: line,
              showsNext: false,
            ),
        ],
      ),
      SettingsGroup(
        title: tx('Licence'),
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.all(AppSpace.lg),
            child: Text(
              tx('AZonne is free software, licensed under the GNU General Public License version 3. AZonne is distributed under the same licence. This program comes with ABSOLUTELY NO WARRANTY, to the extent permitted by law. You may redistribute and modify it under the terms of the GPL v3.\n\nSource: the original source is at the upstream repository below; the complete corresponding source of AZonne (upstream plus the Pro changes as a patch) is available from whoever gave you this app, on request, under the GPL v3.'),
              style: AppType.body.copyWith(color: palette.secondaryText),
            ),
          ),
          _Link(PhosphorIcons.githubLogo(), tx('Upstream source code'),
              upstreamRepo),
          _Link(PhosphorIcons.scales(), tx('GNU GPL v3 full text'), gplUrl),
          ListRow(
            icon: PhosphorIcons.fileText(),
            label: tx('Licences of included software'),
            onTap: () => showLicensePage(
              context: context,
              applicationName: tx('AZonne'),
              applicationVersion: proVersion,
              applicationLegalese: proCopyright,
            ),
          ),
        ],
      ),
    ];
  }
}

class _Link extends StatelessWidget {
  const _Link(this.icon, this.label, this.uri);
  final IconData icon;
  final String label;
  final String uri;

  @override
  Widget build(BuildContext context) => ListRow(
        icon: icon,
        label: label,
        subtitle: uri,
        showsNext: false,
        trailing: Icon(PhosphorIcons.arrowSquareOut(),
            size: 18, color: AppPalette.of(context).mutedText),
        onTap: () =>
            launchUrl(Uri.parse(uri), mode: LaunchMode.externalApplication),
      );
}
