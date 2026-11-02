# 4.6.1 progress (branch wip/461 from wip/460 8c76999, repo /workspace/flixquest-win)
- [x] S0 branch created
- [x] S1 AltGr/Ctrl shortcut fix + tests
- [x] S2 Play button always visible + tests
- [x] S3 TMDB language + per-field fallback + tests
- [x] S3b Fix 4: add-on sync via account (Firestore + REST on desktop), tombstones, LWW, settings toggle EN/DE, merge tests
- [~] S4 SKIPPED (Winston: no separate 4.6.1 release; ships in 4.7.1) version bump 4.6.1-pro+2018, About notes
- [~] S5 SKIPPED (Winston: no separate 4.6.1 release; ships in 4.7.1) tests + analyze
- [~] S6 SKIPPED (Winston: no separate 4.6.1 release; ships in 4.7.1) APK build + archive + sign verify
- [~] S7 SKIPPED (Winston: no separate 4.6.1 release; ships in 4.7.1) windows pack
## Notes
- S1: lib/desktop/key_mods.dart (KeyMods, resolveDesktopShortcut); desktop_app + desktop_player use it; test/pro461/altgr_shortcuts_test.dart
- S2 root cause: title_details_screen _playButton hid movies when DateTime.tryParse(releaseDate)==null; add-on/IMDb lookup/Continue-watching items carry year only ('2001') or null. Series hid when season list empty. Also remote config enable_stream could hide. Fixed; test/pro461/details_play_always_test.dart (5 designs x phone/pc x 3 cases), screenshot /workspace/461-shots/play_button_netflix_de.png
- S3 root cause: details synopsis showed _item.overview = text the card arrived with (English Stremio add-on description copied by nativeItemFor; '' from Continue watching/IMDb lookup), while title/genres came from TMDB in app language -> mixed. Details models had no overview. Also TMDB returns '' for untranslated overview/tagline and 'Folge N' for episode names.
  Fix: lib/functions/tmdb_localize.dart (tmdbLanguage de->de-DE, applyEnglishFallback over append_to_response=translations en-US, mergeEpisodeFallback, pickText); endpoints movie/tv/season/episode/collection add translations when not en; MovieDetails.overview/title, TVDetails.overview/name; TitleDetailsScreen synopsis+title from details; TmdbTitleDetailsSource + MediaDetailsController (Android TV) use app language & merge en-US season episodes; TV details overview/title; AddonMetaScreen shows TMDB overview (app lang) via IMDb id; tmdbItemForImdb keeps overview; caches keyed by language (title logos, home categories). Stremio meta has no standard language param (only per add-on config) - noted.
  Tests: test/pro461/localized_details_test.dart (12). Screenshot /workspace/461-shots/german_overview_netflix_de.png
- S3b: lib/addons/addon_sync_merge.dart (records, mergeAddonRecords: union, LWW by updatedAt, tombstones, tie->cloud), lib/services/addon_sync_service.dart (Firestore addons-v1/{uid}/items, REST Firestore on Windows; push 3s after change, pull every 10 min + on resume, offline dirty meta pushed later; first sync on an account: cloud wins conflicts, local-only pushed; look on/off stays per device; secrets only inside per-add-on setup, never logged), AddonStore.isSyncable/applySync, lib/addons/ui/addon_sync_tile.dart ('Your devices' > 'Sync add-ons' toggle+status at the bottom of Installed, default ON), delete account wipes cloud add-ons, docs/addons_firestore_rules.md (rules must be deployed). Tests: test/pro461/addon_sync_test.dart (17: 8 merge + 9 two-device). Addon goldens updated (pro440 audit, pro441, addons manager). analyze clean.
