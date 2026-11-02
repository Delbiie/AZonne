# AZonne add-ons

AZonne has two kinds of add-ons. You manage both in **My AZonne › Add-ons**, or from the **Add-ons** tab (the sliders icon). The **Add-ons** tab in the bottom bar is the Add-on Browser.

| Kind | What it does | How to add |
|---|---|---|
| **Stremio add-on** | Catalogs (home rows, search), metadata, streams, subtitles | By URL (`…/manifest.json` or `stremio://…`), or one tap from **Discover** |
| **AZonne add-on** | Themes, UI sounds, home layout, add-on bundles | By URL, or paste the JSON |

## Add-ons manager

- **Installed**: every add-on, with a switch to turn it on or off. Drag the handle to change the **load order**. Tap an add-on to see its details, copy its URL or delete it. The refresh button fetches every manifest again.
- **Load order**: the add-on at the top wins.
  - Home rows from add-ons appear in this order.
  - The stream picker lists add-ons in this order.
  - When two AZonne add-ons set the same theme or sound field, the higher one wins. Each field is decided separately.
- **Discover**: one list built from every source below, grouped by what each add-on does (see *Categories*). Use the chips to show one category, or the search field to find an add-on by name. Tap the download icon to install, or tap a row to see a preview first (themes show their colours). Add-ons marked *needs setup on its website* have to be configured in a browser first; then install the URL the website gives you. The line under the chips shows how many sources answered. Tap **Sources** there to see each source's add-on count or error, and to add or remove your own source URLs.
- **Storage**: everything is kept in the app's shared preferences. Add-ons are under `fqpro_addons_v1`, custom sources under `fqpro_sources_v1`, and resume positions under `fqpro_resume_*`. Records that fail to parse are kept as they are, not thrown away.

## Categories

Discover sorts every add-on into one **primary** category and also gives it **tags** for the other things it does. A mixed add-on is listed once, under its primary category, and its tags are shown next to it (for example "Playlists · Plugins"). Filtering by a chip shows every add-on with that tag.

| Category | Meaning |
|---|---|
| **Playlists** | Stremio add-ons with catalogs (rows you can browse) |
| **Designs** | AZonne add-ons with a `theme` |
| **Plugins** | Stremio add-ons that provide streams, subtitles or metadata |
| **Features** | AZonne sounds, layouts and bundles, and Stremio add-ons that list other add-ons (`addon_catalog`) |

The rule (`lib/addons/addon_classify.dart`):

- **Stremio add-ons**
  - Tags:
    - Playlists if it has at least one catalog.
    - Plugins if it has `stream`, `subtitles` or `meta`.
    - Features if it has `addon_catalog`.
  - Primary category, first match wins:
    1. Playlists, if at least one catalog can be browsed (needs no required extra such as `search`).
    2. Plugins, if it provides `stream`, `subtitles` or `meta`.
    3. Playlists, if it has catalogs (search-only catalogs, for example).
    4. Features.
- **AZonne add-ons**
  - Designs if it has a theme.
  - Otherwise Features (sounds, layout or `stremioAddons` bundle).
  - The other sections it has are added as tags.

## Discover groups (4.3.0)

Discover groups add-ons by what they actually do. The groups come from the manifest and, once the background check has run, from what the add-on actually answered (`lib/addons/addon_taxonomy.dart`). An add-on is listed once, under its primary group; it also shows up under any other group it belongs to.

| Group | Rule |
|---|---|
| Catalogs | has a browsable catalog **and** (once checked) it returned metas |
| Streams | serves `stream` with direct http(s)/HLS links |
| Torrents | serves `stream` with raw info-hashes (or the check saw mostly torrents) |
| Needs debrid | known debrid-only ids (Comet ElfHosted, Jackettio, StremThru Store, Statusio, Easynews+) or stream add-ons that only talk about RD/AD/PM/TorBox; **hidden unless "Show add-ons that require debrid" is on** |
| Subtitles | serves `subtitles` |
| Info | serves `meta` only |
| Search | only search catalogs (a required `search` extra) |
| Designs / Layouts / Sounds / Tools | AZonne add-ons and bundles; `addon_catalog` add-ons are Tools |
| TV & live | types `tv`/`channel` |
| Anime | anime in the name, or kitsu/mal/anilist id prefixes |
| Regional | a language found in the name or description (names, native names, flags) |

The built-in add-ons give a `pro.category` hint in their manifest.

**Checks.** `AddonChecker` asks each add-on, six at a time and at most once every 3 days, for:
- its first browsable catalog;
- streams for two public-domain titles (tt0063350, tt1254207);
- subtitles;
- a meta.

Results are saved under `pro.addons.checks.v1`.

**"Verified"** means the add-on answered with real content. A "configure me" or "needs API key" pseudo-stream, or a 401/403, marks the add-on as **Needs setup**. Such placeholder streams are also dropped from every source list.

**Filters.**
- Type: movie / series / anime / TV.
- Language.
- Setup: ready / needs setup.
- Works without debrid.
- Show add-ons that require debrid.
- Verified only.

**Sort:** Popular (lists that carry it, built-ins and hosted first), Name, Recently verified.

**Search** covers name, description, id, catalog names and group names.

**Caching.** The merged discovery list is cached under `pro.addons.discovery.v1` and shown at once, then refreshed in the background (stale-while-revalidate). Built-ins always come from the running build.

## Built-in add-ons (4.3.0)

There are 18 add-ons written in Dart and served in-process at `flixquest-local://<key>/manifest.json`, with the normal Stremio routes (`lib/addons/local/`). They are all free and legal.

| Group | Add-ons |
|---|---|
| Catalogs | TMDB Trending, TMDB Genres (need the app's TMDB key) |
| Streams | Archive.org Films (public-domain feature films, direct MP4), Open Movies (Blender open movies over webtorrent.io HTTP seeds) |
| Torrents | Archive.org Torrents (`{id}_archive.torrent`), Open Movies Torrents (webtorrent.io). Both also send `behaviorHints.torrentUrl`, so the engine gets metadata over HTTPS and https web seeds play even with no peers |
| Subtitles | OpenSubtitles (free REST, no key; ≤3 per language), Archive & Open Movies captions |
| Info | TMDB Info (full metas and episodes), Wikipedia (Wikidata P345 → summary) |
| Search | TMDB Search, Kitsu Search |
| TV & live | iptv-org (news, documentary, movies, kids, music, classic; geo-blocked and not-24/7 channels removed), Free-TV (by country) |
| Anime | Kitsu Anime, TMDB Anime |
| Regional | TMDB Asia, TMDB World |

Bundles in `assets/addons/flixquest_catalog.json` install groups of them in one tap: Public domain, Subtitles, Free TV.

The live audit (curl plus our torrent engine) is in `/workspace/probe/audit_430.md`.

## Add-on Browser (bottom-bar tab)

- Each installed, enabled add-on that has catalogs gets its own section, with one row per catalog. **See all** opens the whole catalog as a paged grid with a genre filter.
- The chips at the top show a single add-on. The search field searches every add-on's search catalogs, or only the chosen add-on's.
- **Plugins** lists the stream, subtitle and metadata add-ons; they work on every title's details page.
- **Designs, sounds & layouts** apply to the whole app, so they appear here only as on/off switches.
- The icons at the top open Discover and the add-ons manager.

### Discovery sources (checked 2026-10-17 with curl)

| Source | URL | Status | Kept |
|---|---|---|---|
| AZonne picks | `assets/addons/flixquest_catalog.json`, bundled in the app | 18 add-ons, works offline | yes |
| Stremio official | `https://api.strem.io/addonsofficialcollection.json` | 200, JSON array | yes |
| Stremio community | `https://api.strem.io/addonscollection.json` | 200, 96 add-ons | yes |
| stremio-addons.net | `https://stremio-addons.net/api/addon_catalog/all/stremio-addons.net.json` | 200, about 700 add-ons | yes |
| Stremio official-addons (GitHub) | `https://raw.githubusercontent.com/Stremio/stremio-official-addons/master/index.json` | 200, descriptor array | yes (new) |
| Cinemeta registry | `https://v3-cinemeta.strem.io/manifest.json` (`addon_catalog`: official and community) | 200, about 100 add-ons | yes (new) |
| Any installed add-on with `addon_catalog` | its own URL | n/a | yes (automatic) |
| stremio-addons.com/catalog.json | n/a | no answer | dropped |
| www.stremio-addons.com/api/addons | n/a | 530 | dropped |
| stremio-addons-list on GitHub, raw file and Pages | n/a | 404 | dropped |
| stremio-addons.netlify.app | n/a | 404 | dropped |
| addons.strem.io | n/a | HTML page, no JSON | dropped |
| `api.strem.io/api/addonCollectionGet` | n/a | 405 (needs a logged-in POST) | dropped |

- If a source fails, Discover says so and shows results from the others.
- Add-ons served only on localhost, such as Stremio's local streaming server, are skipped.
- Duplicates are merged by manifest URL, and the row shows every source that listed the add-on.

### Custom sources

Under **Discover › Sources**, add any http(s) URL that returns one of these:

- a Stremio collection: `[{transportUrl, manifest}]`;
- `{addons:[…]}` (the `addon_catalog` answer shape);
- a AZonne catalog: `{"flixquestCatalog":1, "addons":[<AZonne add-on objects> | {"url": "…"} | {transportUrl, manifest}]}`;
- a Stremio manifest that has `addonCatalogs`.

Custom sources are kept across restarts.

## Stremio protocol support

- **Resources**:
  - `catalog`, with the extras `search`, `genre` and `skip`.
  - `meta`, including `videos` for series.
  - `stream`.
  - `subtitles`.
  - Both the short resource form and the `{name, types, idPrefixes}` form are understood.
- **Catalogs**: catalogs with no required extra become home rows. Each row's *See all* opens a grid that pages with `skip` and can filter by `genre`.
  - Under *Movies*, only `movie` catalogs show. Under *Series*, only `series`. Under *All*, every type shows.
  - Catalogs that support `search` show up as result rows in the Search tab.
- **Details**: tapping an add-on title opens its add-on details page: metadata, a season picker, and episodes. If it has an IMDb id, *Open in AZonne details* jumps to the native TMDB page.
- **Native details pages**: an **Add-ons** button asks your stream add-ons for streams for that title. It sends the IMDb id, plus `tmdb:<id>` for add-ons that declare that prefix. Series ask which episode first; the episode id looks like `tt…:S:E`.
- **Streams**:
  - **http(s)**: plays in AZonne's Better Player engine, with the stream's `behaviorHints.proxyHeaders.request` headers and subtitles from your subtitle add-ons and from the stream itself.
  - **Torrents** (`infoHash` or magnet): opened as a `magnet:` link in whatever torrent app is installed. If none is installed, the magnet link is copied.
  - **YouTube** (`ytId`) and **`externalUrl`**: opened in the matching app or browser.
  - Long-press any stream to copy its link.

## Setting up configurable add-ons

Many Stremio add-ons are *configurable*: their plain `manifest.json` lists no
resources or catalogs (or sets `behaviorHints.configurationRequired`), and the
real manifest lives at a configured URL such as
`https://host/<config>/manifest.json`. Installing the plain URL used to give
"manifest offers no resources"; now the app sets them up itself:

- **In-app form.** When the manifest has an SDK `config` array (`text`,
  `number`, `password`, `checkbox`, `select`; `default`, `required`,
  `options`), AZonne draws a form and builds the URL the way the
  Stremio SDK landing page does: `encodeURIComponent(JSON.stringify(answers))`
  before `/manifest.json`, ticked boxes as `"on"`, unticked left out. An
  add-on whose URL already carries base64 JSON keeps that encoding.
- **Its own setup page.** Otherwise (or on request) its `/configure` page,
  or `behaviorHints.configurationURL`, opens in an in-app web view. Its
  install link (`stremio://…/manifest.json`, an `https://…/manifest.json`
  link, Stremio Web's `#/addons?addon=…`, or a copied link) is caught and
  installed. A paste bar is there as a fallback.
- **Change settings later.** Add-ons ▸ the add-on ▸ *Change settings* opens
  the form again, filled in, and replaces the add-on in place (same position
  and on/off state).
- **Secrets.** Password fields, fields named like a key or token, and any
  setup done on a web page are secret: the configured URL and answers go to
  the Android keystore (flutter_secure_storage), not preferences. If the
  keystore is lost (new phone, cleared data) the add-on shows *Set up again*.
- Pasting a `/configure` URL, a `stremio://` link or an `addon=` link into
  *Add by URL* works too.

### Hosted instances

Discover starts with **Hosted instances**: free public servers for popular
add-ons (ElfHosted free tier, strem.fun, Vercel/Render community hosts…),
checked with curl on 2026-10-17 and bundled in
`assets/addons/hosted_instances.json` (`{transportUrl, hosted: {by, note,
checked, configure}, manifest}`). Those that need setup carry a
**Needs setup** badge and a *Set up* button.

## AZonne add-on format (v1)

A AZonne add-on is one JSON object. The `flixquest` field marks the format. Every section is optional, and unknown or invalid values are ignored.

```jsonc
{
  "flixquest": 1,                    // required: format version (1.x)
  "id": "dev.you.my-addon",          // required: unique id; reinstalling replaces it
  "name": "My Add-on",
  "version": "1.0.0",
  "description": "…",
  "author": "…",
  "logo": "https://…/logo.png",

  "theme": {
    "mode": "dark",                  // "dark" | "light" | "amoled"; overrides the app setting
    "accent": "#FF2E88",             // #RGB, #RRGGBB, #AARRGGBB, 0x…
    "background": "#07070B",         // page colour; AZonne derives its surfaces from it
    "surface": "#14141C",            // Material surfaces (sheets, dialogs, cards)
    "text": "#F5F5FA",               // Material text colour
    "fontFamily": "serif",           // one of: sans-serif, serif, monospace,
                                     //   sans-serif-condensed, cursive, Figtree
    "cardStyle": {
      "radius": 12,                  // poster corner radius, 0–40
      "border": "#33FFFFFF",         // poster border colour
      "borderWidth": 1,              // 0–6
      "showTitles": true             // title over the bottom of each poster
    }
  },

  "sounds": {                        // http(s) URLs to mp3/ogg/wav/aac
    "intro": "https://…/intro.ogg",  // once when the app starts
    "tap": "https://…/tap.ogg",      // every tap
    "navigate": "https://…/nav.ogg", // every page open and back
    "volume": 0.6                    // 0–1
  },

  "layout": {
    "home": ["hero", "continue_watching", "addon:com.linvo.cinemeta", "*", "categories"],
    "hide": ["ads", "top_10"],
    "hideFeatures": ["live_tv_chip"],
    "strict": false
  },

  "design": {                        // whole-app layout: a preset plus overrides
    "preset": "netflix",             // classic | netflix | prime | apple | disney
    "nav": "bottom",                 // bottom | iconsOnly | floating | top
    "hero": "card",                  // card | wide | fullBleed
    "heroMotion": true,              // slow pan/zoom on the hero art
    "heroProgress": false,           // progress bars over a full-bleed hero
    "cards": "portrait",             // portrait | landscape
    "cardScale": 1.0,                // 0.7–1.4
    "cardRadius": 4,                 // 0–24
    "rowTitle": "bold",              // classic | bold | small
    "topTen": "tall",                // tall numerals | badge ribbon
    "brandTiles": false,             // streaming services as glowing tiles
    "details": "billboard",          // classic | billboard | banner | cinematic | brand
    "typeface": "roboto",            // figtree | roboto | inter
    "tracking": -0.3,                // letter spacing, -1–1
    "rowGap": 0.85,                  // 0.6–1.6
    "wash": ["#1F1414", "#141414"],  // page gradient, top to bottom
    "buttonRadius": 4,               // 0–99
    "motion": "fade",                // page transitions: material | fade | slide | zoom
    "intro": "zoom",                 // none | zoom | fade | slide | sweep
    "introColor": "#E50914"
  },                                 // a plain string is a preset id; the top enabled add-on with a design wins

  "stremioAddons": [                 // installed along with this add-on (a bundle)
    "https://v3-cinemeta.strem.io/manifest.json"
  ]
}
```

### Layout ids

Built-in rows, in their default order:

| Id | Row |
|---|---|
| `hero` | the featured carousel |
| `continue_watching` | Continue Watching |
| `top_10` | Top 10 today |
| `trending` | Trending this week |
| `addon_rows` | where add-on rows go if the layout doesn't place them |
| `my_list` | My List |
| `new_releases` | New releases |
| `popular` | Popular |
| `service_shelves` | Popular on each streaming service |
| `streaming_services` | Streaming services |
| `top_rated` | Top rated |
| `upcoming` | Upcoming |
| `categories` | Genre rows |
| `ads` | ad slots; works only in `hide` |

Add-on rows:

- `addon:<addonId>/<type>/<catalogId>` is one catalog row, for example `addon:com.linvo.cinemeta/movie/top`.
- `addon:<addonId>` means all of that add-on's rows, in `home` or in `hide`.

How the fields work:

- `home`: the ids listed here come first, in this order. `*` marks where every other row goes. Without `*`, the other rows follow after, unless `strict` is true, in which case only the listed rows are shown.
- `hide`: removes rows. Hides from all enabled layout add-ons are combined.
- `hideFeatures`: hides built-in controls: `live_tv_chip`, `categories_chip`, `downloads_button`.
- If several layout add-ons are enabled, `home` order comes from the highest one that sets it.

### Limits

- `fontFamily` changes Material text: dialogs, sheets, buttons and the add-on pages. AZonne's own Figtree text styles are fixed in code and stay as they are.
- Sounds can be `https://` URLs, which are streamed when played, or `asset:addons/sounds/<file>`, which uses the sounds bundled with the app (soft, retro and cinema packs). A sound that fails to load is simply silent.

## Examples

- **Built-in picks**: `assets/addons/flixquest_catalog.json`, also in Discover.
  - 9 designs: Crimson Night, Neon Noir, Midnight Blue, Amber Cinema, Forest, AMOLED Mono, Dracula, Nord, Paper (light, serif).
  - 4 sound packs: Soft, Retro and Cinema (bundled), plus Cartoon (Google's public sound library).
  - 5 layouts: Minimal, Binge, Add-ons first, Clean, and a Cinemeta starter bundle.
- [`docs/addons/neon-noir.flixquest.json`](docs/addons/neon-noir.flixquest.json): a theme.
- [`docs/addons/minimal-home.flixquest.json`](docs/addons/minimal-home.flixquest.json): a layout.
- [`docs/addons/cinemeta-starter-bundle.flixquest.json`](docs/addons/cinemeta-starter-bundle.flixquest.json): a bundle with Cinemeta and OpenSubtitles.
- [`docs/addons/cartoon-sounds.flixquest.json`](docs/addons/cartoon-sounds.flixquest.json): sounds from URLs.

## Layout & design presets

Settings ▸ Appearance ▸ **Layout & design** (also Designs in Discover and the
Add-on Browser) switches the whole app between five presets. Each is a
AZonne add-on with a `design` section plus a matching theme and home order;
choosing one puts it on top and turns the other presets off.

| Preset | Tabs | Home | Details | Type | Motion |
|---|---|---|---|---|---|
| AZonne classic | bottom bar | poster hero card, portrait rows | classic | Figtree | Material |
| Netflix-style | bottom bar | moving billboard card, sharp portrait posters, tall top-10 numerals | billboard | Roboto | fade, red zoom intro |
| Prime Video-style | tabs across the top | wide peeking carousel, landscape cards, top-10 ribbon, brand tiles | banner | Roboto | slide |
| Apple TV-style | floating pill | edge-to-edge moving hero with progress bars, Up Next first, large landscape cards | cinematic | Inter | slide, fade intro |
| Disney+-style | icon-only bar | navy wash, wide carousel, brand tiles, small row titles | brand | Figtree | zoom, sweep intro |

The labels describe a style; no trademarked logos or names are used in the
app's art. The Android splash itself is fixed at build time, so each preset's
"splash" is a short intro played over it.

## Resume

Playback of an add-on stream saves its position every 5 seconds and on pause or exit. Positions are saved per title (per episode for series). Starting the same title again picks up from there, with a **Start over** button. Nothing is saved for the first 30 seconds or the last minute.

## Sources & torrents (pro.4)

### Play picks the best source

Every Play button (movies, episodes, add-on titles) now asks **all** built-in servers and **all** enabled stream add-ons at the same time. Each source has its own timeout (Settings › Sources & torrents › *Wait for each source*, 15 s by default); results show up as they arrive. Earlier versions stopped at the first built-in server that answered and never asked add-ons; that was the "not all sources were searched" bug.

Each stream's name, title, description, filename and add-on hints are parsed for resolution, HDR / HDR10+ / Dolby Vision, codec, release type (CAM, TS, WEBRip, WEB-DL, BluRay, REMUX…), size, seeders, languages and debrid cache state. Ranking:

1. highest resolution first, within the quality limit (a separate, lower limit applies on mobile data);
2. CAM / TS / TC are never auto-played;
3. at equal quality a direct or debrid link beats a torrent;
4. torrents below the seeders minimum are not auto-picked;
5. streams the device cannot decode (HEVC/AV1/DV per MediaCodec) and HDR on an SDR screen are moved down;
6. preferred audio languages break ties.

The best one plays after a countdown (5 s), with **Choose another** for the full ranked list. If playback fails, does not start in time, or buffers too long, the next source starts at the same position.

### Built-in torrent engine

Torrent streams (`infoHash` + `fileIdx` + `sources`, or magnet links) play inside the app without a debrid service. The engine is [anacrolix/torrent](https://github.com/anacrolix/torrent) compiled into `libfqtorrent.so` (Go, arm64) and driven through `dart:ffi`. It serves the selected file on `http://127.0.0.1:<port>/<token>/stream/<infohash>` with HTTP Range support; the first and last pieces are fetched first and reading follows the player's position, so seeking works. While the start buffer fills, a screen shows peers, speed and percent. When playback ends the torrent is stopped and (with *Clear after watching*) its data deleted.

Settings: on/off, Wi-Fi only, upload limit (including no upload), keep sharing after the download completes (off by default: upload stops at 100%), connections per torrent, cache location (internal / external app cache), cache size (oldest removed first), clear after watching, and clear now. A one-time notice explains that torrents share data with other peers and that you are responsible for what you stream.

Source: `native/fqtorrent` (`./build.sh` builds the Android lib, `./build.sh host` the desktop one for tests).

## Tests

```
flutter test test/addons/addon_core_test.dart   # offline: parsing, store, load order, layout, discovery parsers
flutter test test/addons/addon_ui_test.dart     # widgets: manager, add sheet, stream picker, home rows, theme
flutter test test/addons/addon_screens_test.dart # widgets + goldens: Add-on Browser, Discover, hosted, sources, About, resume
flutter test test/addons/addon_setup_test.dart  # config fields, SDK URL building, vault, setup form, hosted list, designs
flutter test test/design_presets_golden_test.dart # home + details goldens per preset, design picker
flutter test test/addons/addon_live_test.dart   # live (tag "live"): Cinemeta, OpenSubtitles v3, every discovery source,
                                                # sampled add-ons per source, addon_catalog, curated sounds, streams
flutter test test/sources                       # quality parser (incl. 1243 real streams), ranking, gatherer, chooser/host/settings
flutter test test/torrent                       # real engine via dart:ffi: local web-seeded torrent, Range answers, ffprobe
flutter test --tags live test/sources test/torrent # fresh add-on answers; Big Buck Bunny through the engine
(cd native/fqtorrent && go test ./...)          # Go: loopback peer seeder, Range/HEAD/416, cache trim
```
