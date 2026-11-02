import 'package:flutter/material.dart';
import 'addon_kit.dart';
import '../../design/app_design.dart';
import '../../l10n/tx.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../mobile/widgets/page_kit.dart';
import '../addon_store.dart';
import '../../mobile/widgets/settings_kit.dart';

IconData lookSlotIcon(LookSlot s) => switch (s) {
      LookSlot.design => PhosphorIcons.palette(),
      LookSlot.layout => PhosphorIcons.layout(),
      LookSlot.sounds => PhosphorIcons.speakerHigh(),
    };

/// After turning on a look add-on: "X is now your design" with Undo.
void announceLookSwitch(BuildContext context, AddonStore store,
    InstalledAddon now, List<InstalledAddon> replaced) {
  final slot = now.lookSlot;
  if (slot == null) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(SnackBar(
    content: Text(replaced.isEmpty
        ? tx('{0} is now your {1}.',
            [addonDisplayName(now.name), slot.label.toLowerCase()])
        : tx('{0} replaces {1}.', [
            addonDisplayName(now.name),
            addonDisplayName(replaced.first.name)
          ])),
    action: replaced.isEmpty
        ? null
        : SnackBarAction(
            label: tx('Undo'),
            onPressed: () => store.activate(replaced.first.key),
          ),
  ));
}

/// The three exclusive slots: which design, layout and sound pack is on,
/// with one-tap Revert and a switcher among the installed ones.
class ActiveLookPanel extends StatelessWidget {
  const ActiveLookPanel({required this.store, super.key});
  final AddonStore store;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final slots = <LookSlot>[
      for (final s in LookSlot.values)
        if (store.activeFor(s) != null || store.inactiveFor(s).isNotEmpty) s,
    ];
    if (slots.isEmpty) return const SizedBox.shrink();
    final note = tx(
        'Your look: one design, one layout and one sound pack are on at a time. Others stay installed for a quick switch.');
    if (!AppDesign.of(context).isClassic) {
      // Each app's settings page: the slots as a group, the note as its
      // footer.
      final apple = AppDesign.of(context).kind == DesignKind.apple;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SettingsGroup(
            title: tx('Your look'),
            children: <Widget>[
              for (final s in slots)
                Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 4, 4),
                  child: _SlotRow(store: store, slot: s),
                ),
            ],
          ),
          Padding(
            padding: EdgeInsetsDirectional.fromSTEB(apple ? 16 : 4, 8, 4, 0),
            child: Text(note,
                style: AppType.metadata.copyWith(color: palette.mutedText)),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
            tx('Your look: one design, one layout and one sound pack are on at a time. Others stay installed for a quick switch.'),
            style: AppType.metadata.copyWith(color: palette.mutedText)),
        const SizedBox(height: AppSpace.sm),
        for (final s in slots) _SlotRow(store: store, slot: s),
      ],
    );
  }
}

class _SlotRow extends StatelessWidget {
  const _SlotRow({required this.store, required this.slot});
  final AddonStore store;
  final LookSlot slot;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final active = store.activeFor(slot);
    final previous = store.previousFor(slot);
    return Padding(
      key: ValueKey<String>('look-${slot.name}'),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: <Widget>[
          Icon(lookSlotIcon(slot), color: palette.secondaryText, size: 22),
          const SizedBox(width: AppSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(slot.label,
                    style: AppType.metadata.copyWith(color: palette.mutedText)),
                Text(
                    active == null
                        ? tx('Built-in')
                        : addonDisplayName(active.name),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.body.copyWith(color: palette.foreground)),
              ],
            ),
          ),
          if (previous != null)
            TextButton(
              key: ValueKey<String>('look-revert-${slot.name}'),
              onPressed: () => store.revert(slot),
              child: Text(tx(
                  'Revert to {0}', [_short(addonDisplayName(previous.name))])),
            ),
          IconButton(
            key: ValueKey<String>('look-switch-${slot.name}'),
            tooltip: tx('Switch {0}', [slot.label.toLowerCase()]),
            icon: Icon(PhosphorIcons.swap()),
            onPressed: () => _pick(context),
          ),
        ],
      ),
    );
  }

  static String _short(String name) =>
      name.length > 16 ? '${name.substring(0, 15)}…' : name;

  Future<void> _pick(BuildContext context) async {
    final active = store.activeFor(slot);
    final options = <InstalledAddon?>[
      null,
      if (active != null) active,
      ...store.inactiveFor(slot),
    ];
    final chosen = await showAppSheet<Object>(context, builder: (sheet) {
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            SheetTitle(tx('Choose {0}', [slot.label.toLowerCase()])),
            for (final o in options)
              ListTile(
                key: ValueKey<String>('look-option-${o?.key ?? 'builtin'}'),
                title:
                    Text(o == null ? tx('Built-in') : addonDisplayName(o.name)),
                trailing: (o?.key ?? '') == (active?.key ?? '')
                    ? Icon(PhosphorIcons.check())
                    : null,
                onTap: () => Navigator.pop(sheet, o ?? 'builtin'),
              ),
          ],
        ),
      );
    });
    if (chosen == null) return;
    if (chosen == 'builtin') {
      await store.deactivateSlot(slot);
    } else if (chosen is InstalledAddon && chosen != active) {
      await store.activate(chosen.key);
    }
  }
}
