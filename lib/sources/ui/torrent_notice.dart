import 'package:flutter/material.dart';
import '../../l10n/tx.dart';

import '../playback_prefs.dart';

String get torrentNoticeText => tx(
    'Torrent streams are downloaded from other people\'s devices, and while one plays, the parts already downloaded are shared (uploaded) with other viewers. Your IP address is visible to the peers you connect to.\n\nYou are responsible for what you stream: only play content you have the right to watch where you live.\n\nUpload limits, Wi-Fi only and the cache are under Settings › Sources & torrents.');

/// Shows the one-time torrent notice. Returns whether torrents may play.
Future<bool> ensureTorrentNotice(
    BuildContext context, PlaybackPrefs prefs) async {
  if (prefs.torrentNoticeAccepted) return true;
  final ok = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (context) => const TorrentNoticeDialog(),
  );
  if (ok == true) {
    await prefs.update((p) => p.torrentNoticeAccepted = true);
    return true;
  }
  return false;
}

class TorrentNoticeDialog extends StatelessWidget {
  const TorrentNoticeDialog({super.key});

  @override
  Widget build(BuildContext context) => AlertDialog(
        icon: const Icon(Icons.hub_outlined),
        title: Text(tx('Before your first torrent')),
        content: SingleChildScrollView(child: Text(torrentNoticeText)),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tx('Not now')),
          ),
          FilledButton(
            key: const ValueKey<String>('torrent-notice-accept'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(tx('I understand')),
          ),
        ],
      );
}
