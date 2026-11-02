import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../l10n/tx.dart';
import '../../mobile/widgets/settings_kit.dart';
import '../../services/addon_sync_service.dart';

/// "Sync add-ons" with its state, at the top of the add-on manager.
class AddonSyncTile extends StatelessWidget {
  const AddonSyncTile({this.service, super.key});

  /// Tests pass their own; the app uses [AddonSyncService.instance].
  final AddonSyncService? service;

  static String statusText(AddonSyncStatus status, DateTime? last) {
    switch (status) {
      case AddonSyncStatus.off:
        return tx('Off: add-ons stay on this device.');
      case AddonSyncStatus.signedOut:
        return tx('Sign in to your AZonne account to sync add-ons.');
      case AddonSyncStatus.syncing:
        return tx('Syncing…');
      case AddonSyncStatus.error:
        return tx('Could not sync; will try again.');
      case AddonSyncStatus.idle:
      case AddonSyncStatus.success:
        if (last == null) {
          return tx('Same add-ons, order and settings on all your devices.');
        }
        final t = TimeOfDay.fromDateTime(last);
        final hh = t.hour.toString().padLeft(2, '0');
        final mm = t.minute.toString().padLeft(2, '0');
        return tx('Synced at {0}', <Object>['$hh:$mm']);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = service ?? AddonSyncService.instance;
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        s.statusNotifier,
        s.lastSyncedNotifier,
        s.enabledNotifier,
      ]),
      builder: (context, _) => SwitchRow(
        icon: PhosphorIcons.arrowsClockwise(),
        label: tx('Sync add-ons'),
        subtitle:
            statusText(s.statusNotifier.value, s.lastSyncedNotifier.value),
        value: s.enabled,
        onChanged: (v) => s.setEnabled(v),
      ),
    );
  }
}
