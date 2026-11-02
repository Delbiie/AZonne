import 'package:easy_localization/easy_localization.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/models/wellness.dart';
import 'package:flixquest/mobile/widgets/media_art.dart';
import 'package:flixquest/mobile/widgets/poster_card.dart';
import 'package:flixquest/screens/wellness/widgets/statistics_artwork.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'pro440/harness.dart';

WellnessViewingSession session(
        {bool episode = false, String? poster, String id = '42'}) =>
    WellnessViewingSession(
      id: 'session',
      ownerId: 'guest',
      deviceId: 'qa',
      mediaType: episode ? WellnessMediaType.episode : WellnessMediaType.movie,
      source: WellnessPlaybackSource.streaming,
      contentId: id,
      seriesId: episode ? '63926' : null,
      title: 'QA title',
      subtitle: episode ? 'The Strongest Man' : null,
      seasonNumber: episode ? 1 : null,
      episodeNumber: episode ? 1 : null,
      posterPath: poster ?? '/clean-poster.jpg',
      episodeStillPath: episode ? '/episode-still.jpg' : null,
      startedAtUtc: DateTime.utc(2026, 11, 2),
      endedAtUtc: DateTime.utc(2026, 11, 2, 1),
      timezoneOffsetMinutes: 0,
      watchedMs: 60000,
      durationMs: 3600000,
      progressEndMs: 60000,
      completed: false,
      segments: const [],
      updatedAtUtc: DateTime.utc(2026, 11, 2, 1),
    );

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    sharedPrefsSingleton = await SharedPreferences.getInstance();
    dotenv.testLoad(
        fileInput: 'TMDB_API_KEY=test\nFLIXQUEST_API_URL=https://x.invalid');
    MediaArt.offline = true;
    await EasyLocalization.ensureInitialized();
  });
  tearDown(() => MediaArt.offline = false);

  for (final episodic in [false, true]) {
    for (final overview in [false, true]) {
      testWidgets('clean artwork episode=$episodic seriesOverview=$overview',
          (tester) async {
        await tester.pumpWidget(testApp(
            AppDesign.classic,
            Scaffold(
                body: StatisticsArtwork(
              session: session(episode: episodic),
              seriesOverview: overview,
              height: 90,
            ))));
        await tester.pumpAndSettle();
        final art = tester.widget<MediaArt>(find.byType(MediaArt));
        final still = episodic && !overview;
        expect(art.allowRatingsPoster, isFalse);
        expect(art.path, still ? '/episode-still.jpg' : '/clean-poster.jpg');
        expect(art.size, still ? ArtSize.still : null);
        expect(art.width, closeTo(still ? 160 : 60, .01));
        expect(find.byType(Pressable), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }
  testWidgets('legacy rating poster URLs never leak into statistics',
      (tester) async {
    await tester.pumpWidget(testApp(
        AppDesign.classic,
        Scaffold(
            body: StatisticsArtwork(
          session: session(
              id: 'unknown',
              poster: 'https://api.ratingposterdb.com/key/poster.jpg'),
        ))));
    await tester.pumpAndSettle();
    final art = tester.widget<MediaArt>(find.byType(MediaArt));
    expect(art.path, isNull);
    expect(art.allowRatingsPoster, isFalse);
    expect(tester.takeException(), isNull);
  });
}
