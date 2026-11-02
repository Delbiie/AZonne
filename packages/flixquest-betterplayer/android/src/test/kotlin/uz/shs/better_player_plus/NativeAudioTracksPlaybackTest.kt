package uz.shs.better_player_plus

import android.content.Context
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.decoder.ffmpeg.FfmpegLibrary
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector
import androidx.media3.test.utils.FakeClock
import androidx.media3.test.utils.robolectric.ShadowMediaCodecConfig
import androidx.media3.test.utils.robolectric.TestPlayerRunHelper
import androidx.test.core.app.ApplicationProvider
import java.io.File
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeFalse
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * 4.5.2: real multi-language files (made with ffmpeg: MKV with AC-3/E-AC-3/
 * AAC, MP4, untagged, titles only, HLS renditions) played over HTTP with
 * Range requests, the way the torrent engine serves them, through a real
 * ExoPlayer built like the plugin's (renderers factory, track selector).
 */
abstract class AudioPlaybackHarness {
    protected lateinit var server: RangeFileServer
    protected lateinit var player: ExoPlayer
    protected lateinit var selector: DefaultTrackSelector

    @Before
    fun setUp() {
        val url = javaClass.classLoader!!.getResource("media/multi_ger_eng_jpn.mkv")
        server = RangeFileServer(File(url.toURI()).parentFile!!)
        val context = ApplicationProvider.getApplicationContext<Context>()
        selector = DefaultTrackSelector(context, StreamingTrackSelection.Factory(120_000))
        player = ExoPlayer.Builder(context, NativeAudioTracks.renderersFactory(context))
            .setTrackSelector(selector)
            .setClock(FakeClock(true))
            .build()
    }

    @After
    fun tearDown() {
        player.release()
        server.close()
    }

    protected fun open(path: String, preferred: List<String>) {
        NativeAudioTracks.setPreferredLanguages(selector, preferred)
        player.setMediaItem(MediaItem.fromUri(server.baseUrl + path))
        player.prepare()
        TestPlayerRunHelper.run(player).untilState(Player.STATE_READY)
        println("== $path $preferred")
        tracks().forEach { println("   $it") }
    }

    protected fun tracks() = NativeAudioTracks.list(player.currentTracks)

    protected fun selected() = tracks().singleOrNull { it["selected"] == true }

    protected fun settle() {
        TestPlayerRunHelper.run(player).untilPendingCommandsAreFullyHandled()
    }

    protected fun pick(i: Int) {
        val t = tracks()[i]
        assertTrue(NativeAudioTracks.select(player, selector, t["group"] as Int, t["track"] as Int))
        settle()
    }
}

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class NativeAudioTracksPlaybackTest : AudioPlaybackHarness() {
    @get:Rule
    val codecs: ShadowMediaCodecConfig = ShadowMediaCodecConfig.forAllSupportedMimeTypes()

    @Test
    fun everyTrackOfAnMkvIsListedWithItsTagsAndTheAppLanguageIsPicked() {
        open("multi_ger_eng_jpn.mkv", listOf("de", "en"))
        val t = tracks()
        assertEquals(listOf("de", "en", "ja"), t.map { it["language"] })
        assertEquals(listOf("audio/ac3", "audio/eac3", "audio/mp4a-latm"), t.map { it["mimeType"] })
        assertEquals(listOf(6, 6, 2), t.map { it["channels"] })
        assertEquals("Deutsch DD5.1", t[0]["label"])
        assertEquals(listOf(false, true, false), t.map { it["isDefault"] })
        assertEquals("de", selected()!!["language"])
    }

    @Test
    fun englishWhenTheAppLanguageIsMissingElseTheFileDefault() {
        open("multi_ger_eng_jpn.mkv", listOf("fr", "en"))
        assertEquals("en", selected()!!["language"])
        open("multi_ger_eng_jpn.mkv", listOf("fr"))
        assertEquals(true, selected()!!["isDefault"])
        open("multi_eng_deu_jpn.mp4", listOf("ja", "en"))
        assertEquals("ja", selected()!!["language"])
    }

    @Test
    fun mp4AndHlsRenditionsToo() {
        open("multi_eng_deu_jpn.mp4", listOf("de", "en"))
        assertEquals(listOf("en", "de", "ja"), tracks().map { it["language"] })
        assertEquals("de", selected()!!["language"])
        open("hls/master_named.m3u8", listOf("de", "en"))
        assertEquals(listOf("English", "Deutsch"), tracks().map { it["label"] })
        assertEquals("Deutsch", selected()!!["label"])
        pick(0)
        assertEquals("English", selected()!!["label"])
    }

    @Test
    fun untaggedAndTitleOnlyTracksAreListed() {
        open("untagged.mkv", listOf("de", "en"))
        assertEquals(2, tracks().size)
        open("titles_only.mkv", listOf("de", "en"))
        assertEquals(listOf("Deutsch DD5.1", "English DTS 5.1", "English Stereo"), tracks().map { it["label"] })
        assertEquals("audio/vnd.dts", tracks()[1]["mimeType"])
    }

    @Test
    fun aManualPickSwitchesAtTheSamePositionWithoutARestart() {
        open("multi_ger_eng_jpn.mkv", listOf("de", "en"))
        player.play()
        TestPlayerRunHelper.playUntilPosition(player, 0, 1500)
        val before = player.currentPosition
        pick(2)
        assertEquals("ja", selected()!!["language"])
        assertTrue("position kept: $before -> ${player.currentPosition}", player.currentPosition >= before - 100)
        assertTrue(player.playWhenReady)
        assertNull(player.playerError)
        TestPlayerRunHelper.run(player).untilState(Player.STATE_READY)
        assertEquals("ja", selected()!!["language"])
    }

    @Test
    fun aManualPickSurvivesNewLanguagePreferencesWhenKept() {
        open("titles_only.mkv", listOf("de", "en"))
        pick(2) // "English Stereo": untagged, so no language could bring it back
        NativeAudioTracks.setPreferredLanguages(selector, listOf("de", "en"), keepOverride = true)
        settle()
        assertEquals("English Stereo", selected()!!["label"])
        open("german_release.mkv", listOf("de", "en"))
        pick(1) // the English AC-3, not the commentary
        NativeAudioTracks.setPreferredLanguages(selector, listOf("en", "de"), keepOverride = true)
        settle()
        assertEquals(1, tracks().indexOfFirst { it["selected"] == true })
    }

    /** The 4.5.1 bug: re-sending the languages cleared the pick. */
    @Test
    fun clearingTheOverrideUndoesAPick() {
        open("titles_only.mkv", listOf("de", "en"))
        pick(2)
        NativeAudioTracks.setPreferredLanguages(selector, listOf("de", "en"))
        settle()
        assertEquals("Deutsch DD5.1", selected()!!["label"])
    }

    @Test
    fun theNextFileUsesThePreferencesNotTheOldPick() {
        open("multi_ger_eng_jpn.mkv", listOf("de", "en"))
        pick(2)
        NativeAudioTracks.setPreferredLanguages(selector, listOf("ja", "de", "en"), keepOverride = true)
        open("multi_eng_deu_jpn.mp4", listOf("ja", "de", "en"))
        assertEquals("ja", selected()!!["language"])
    }
}

/**
 * A phone with only AAC (most Pixels). Its own decoders cannot play the
 * Dolby/DTS tracks most German releases carry their German audio in, so the
 * FFmpeg extension decodes them: they are listed as supported, the German
 * one is picked and plays. When the FFmpeg decoders cannot load (host runs
 * without FQ_HOST_FFMPEG_JNI_DIR) they are still listed, flagged unsupported.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class NativeAudioTracksAacOnlyPhoneTest : AudioPlaybackHarness() {
    @get:Rule
    val codecs: ShadowMediaCodecConfig = ShadowMediaCodecConfig.withCodecs(
        listOf(ShadowMediaCodecConfig.CODEC_INFO_AVC, ShadowMediaCodecConfig.CODEC_INFO_AAC),
        emptyList(),
    )

    private val decoders = ArrayList<String>()
    private val errors = ArrayList<String>()

    private fun listenForDecoders() {
        player.addAnalyticsListener(object : AnalyticsListener {
            override fun onAudioDecoderInitialized(
                eventTime: AnalyticsListener.EventTime,
                decoderName: String,
                initializedTimestampMs: Long,
                initializationDurationMs: Long,
            ) {
                decoders.add(decoderName)
            }

            override fun onAudioCodecError(eventTime: AnalyticsListener.EventTime, audioCodecError: Exception) {
                errors.add(audioCodecError.toString())
            }

            override fun onAudioSinkError(eventTime: AnalyticsListener.EventTime, audioSinkError: Exception) {
                errors.add(audioSinkError.toString())
            }
        })
    }

    private fun playABit() {
        player.play()
        TestPlayerRunHelper.playUntilPosition(player, 0, 1500)
        assertNull(player.playerError)
        assertTrue("audio errors: $errors", errors.isEmpty())
    }

    @Test
    fun withoutFfmpegTheDolbyTracksAreListedAndFlagged() {
        assumeFalse("FFmpeg decoders loaded", FfmpegLibrary.isAvailable())
        open("german_release.mkv", listOf("de", "en"))
        val t = tracks()
        assertEquals(3, t.size)
        assertEquals(listOf(false, false, true), t.map { it["supported"] })
        assertEquals(listOf("de", "en", "en"), t.map { it["language"] })
    }

    @Test
    fun theGermanEac3TrackIsSupportedPickedAndPlaysThroughFfmpeg() {
        assumeTrue("FFmpeg decoders not loaded: set FQ_HOST_FFMPEG_JNI_DIR", FfmpegLibrary.isAvailable())
        listenForDecoders()
        open("german_release.mkv", listOf("de", "en"))
        val t = tracks()
        assertEquals(listOf("audio/eac3", "audio/ac3", "audio/mp4a-latm"), t.map { it["mimeType"] })
        assertEquals(listOf(true, true, true), t.map { it["supported"] })
        assertEquals("de", selected()!!["language"])
        assertEquals("audio/eac3", selected()!!["mimeType"])
        playABit()
        assertTrue("decoded by FFmpeg: $decoders", decoders.any { it.startsWith("ffmpeg") })
        assertEquals("audio/eac3", player.audioFormat!!.sampleMimeType)
    }

    @Test
    fun englishWhenThereIsNoGermanAndTheEnglishDolbyTrackPlays() {
        assumeTrue(FfmpegLibrary.isAvailable())
        listenForDecoders()
        open("german_release.mkv", listOf("fr", "en"))
        assertEquals("en", selected()!!["language"])
        assertEquals("audio/ac3", selected()!!["mimeType"])
        playABit()
        assertEquals("audio/ac3", player.audioFormat!!.sampleMimeType)
    }

    @Test
    fun aGermanAc3TrackIsPickedOverEnglishEac3() {
        assumeTrue(FfmpegLibrary.isAvailable())
        open("multi_ger_eng_jpn.mkv", listOf("de", "en"))
        assertEquals(listOf(true, true, true), tracks().map { it["supported"] })
        assertEquals("de", selected()!!["language"])
        assertEquals("audio/ac3", selected()!!["mimeType"])
    }

    @Test
    fun aManualPickSwitchesFromEnglishToGermanDolbyWhilePlaying() {
        assumeTrue(FfmpegLibrary.isAvailable())
        listenForDecoders()
        open("german_release.mkv", listOf("en"))
        assertEquals("audio/ac3", selected()!!["mimeType"])
        playABit()
        val before = player.currentPosition
        pick(0) // the German E-AC-3, at the same spot
        assertEquals("de", selected()!!["language"])
        assertTrue("position kept: $before -> ${player.currentPosition}", player.currentPosition >= before - 100)
        TestPlayerRunHelper.playUntilPosition(player, 0, 2500)
        assertNull(player.playerError)
        assertEquals("audio/eac3", player.audioFormat!!.sampleMimeType)
        assertTrue("$decoders", decoders.size >= 2 && decoders.all { it.startsWith("ffmpeg") })
    }

    @Test
    fun dtsAndTrueHdTracksPlayToo() {
        assumeTrue(FfmpegLibrary.isAvailable())
        listenForDecoders()
        open("titles_only.mkv", listOf("de", "en"))
        assertTrue(tracks().all { it["supported"] == true })
        pick(1) // "English DTS 5.1"
        assertEquals("audio/vnd.dts", selected()!!["mimeType"])
        playABit()
        assertEquals("audio/vnd.dts", player.audioFormat!!.sampleMimeType)
        open("truehd_ger.mkv", listOf("de", "en"))
        assertEquals("audio/true-hd", selected()!!["mimeType"])
        assertEquals(true, selected()!!["supported"])
        playABit()
    }

    @Test
    fun theFfmpegAudioRendererIsInstalledAfterThePlatformOnes() {
        val names = (0 until player.rendererCount).map { player.getRenderer(it).javaClass.simpleName }
        println("renderers: $names")
        val ffmpeg = names.indexOf("FfmpegAudioRenderer")
        assertTrue("$names", ffmpeg >= 0)
        assertTrue("$names", ffmpeg > names.indexOf("MediaCodecAudioRenderer"))
        assertTrue("video stays on the platform decoders: $names", names.none { it.contains("FfmpegVideo") })
    }
}
