package uz.shs.better_player_plus

import android.content.Context
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.util.UnstableApi
import android.os.Handler
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.Renderer
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector
import androidx.media3.exoplayer.video.VideoRendererEventListener
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector

/**
 * The audio tracks of whatever is playing (HLS/DASH renditions and the
 * tracks inside MKV/MP4 files alike) and choosing one of them. Kept apart
 * from [BetterPlayer] so it can be tested on a real ExoPlayer.
 */
@OptIn(UnstableApi::class)
object NativeAudioTracks {
    /**
     * The player's renderers: a decoder that fails to start (a busy hardware
     * HEVC/10-bit one) falls back to the next; audio the phone has no
     * decoder for (AC-3, E-AC-3, DTS, TrueHD: most phones play only AAC
     * and Opus themselves) is decoded by the FFmpeg extension, which runs
     * after the platform decoders (EXTENSION_RENDERER_MODE_ON). Without it
     * those tracks are reported unsupported and cannot be played.
     */
    fun renderersFactory(context: Context): DefaultRenderersFactory =
        AudioExtensionRenderersFactory(context)
            .setEnableDecoderFallback(true)
            .setExtensionRendererMode(DefaultRenderersFactory.EXTENSION_RENDERER_MODE_ON)

    /** Extensions for audio only: video stays on the platform decoders. */
    private class AudioExtensionRenderersFactory(context: Context) : DefaultRenderersFactory(context) {
        override fun buildVideoRenderers(
            context: Context,
            extensionRendererMode: Int,
            mediaCodecSelector: MediaCodecSelector,
            enableDecoderFallback: Boolean,
            eventHandler: Handler,
            eventListener: VideoRendererEventListener,
            allowedVideoJoiningTimeMs: Long,
            out: ArrayList<Renderer>,
        ) {
            super.buildVideoRenderers(
                context, EXTENSION_RENDERER_MODE_OFF, mediaCodecSelector, enableDecoderFallback,
                eventHandler, eventListener, allowedVideoJoiningTimeMs, out,
            )
        }
    }

    /**
     * Every audio track, in the order of the file (MKV/MP4 track numbers)
     * when every track has a numeric id, else in the order of
     * Player.currentTracks. currentTracks groups the tracks by the renderer
     * that plays them (platform decoders first, then FFmpeg), so on a phone
     * without Dolby decoders the AAC commentary would jump ahead of the
     * German AC-3. Each entry carries its group/track indices; the app
     * selects with [select] using them, so the pick cannot land on another
     * track whatever the order.
     */
    fun list(tracks: Tracks): List<Map<String, Any?>> {
        val out = listInRendererOrder(tracks)
        val ids = out.map { (it["id"] as String?)?.toIntOrNull() }
        if (out.size < 2 || ids.any { it == null }) return out
        return out.withIndex().sortedWith(compareBy({ ids[it.index] }, { it.index })).map { it.value }
    }

    private fun listInRendererOrder(tracks: Tracks): List<Map<String, Any?>> {
        val out = ArrayList<Map<String, Any?>>()
        for ((groupIndex, group) in tracks.groups.withIndex()) {
            if (group.type != C.TRACK_TYPE_AUDIO) continue
            for (trackIndex in 0 until group.length) {
                val f = group.getTrackFormat(trackIndex)
                out.add(
                    hashMapOf(
                        "group" to groupIndex,
                        "track" to trackIndex,
                        "id" to f.id,
                        "language" to f.language,
                        "label" to f.label,
                        "channels" to f.channelCount,
                        "sampleRate" to f.sampleRate,
                        "bitrate" to f.bitrate,
                        "mimeType" to (f.sampleMimeType ?: f.codecs),
                        "codecs" to f.codecs,
                        "selected" to group.isTrackSelected(trackIndex),
                        "supported" to group.isTrackSupported(trackIndex),
                        "isDefault" to ((f.selectionFlags and C.SELECTION_FLAG_DEFAULT) != 0),
                    )
                )
            }
        }
        return out
    }

    /** Selects the [trackIndex]th track of the [groupIndex]th group of Player.currentTracks. */
    fun select(player: Player, trackSelector: DefaultTrackSelector, groupIndex: Int, trackIndex: Int): Boolean {
        val groups = player.currentTracks.groups
        if (groupIndex < 0 || groupIndex >= groups.size) return false
        val group = groups[groupIndex]
        if (group.type != C.TRACK_TYPE_AUDIO || trackIndex < 0 || trackIndex >= group.length) {
            return false
        }
        val builder = trackSelector.buildUponParameters()
            .clearOverridesOfType(C.TRACK_TYPE_AUDIO)
            .setOverrideForType(TrackSelectionOverride(group.mediaTrackGroup, trackIndex))
        trackSelector.setParameters(builder)
        return true
    }

    /**
     * The languages the track selector prefers, best first, for sources
     * opened from now on. Clears an explicit audio pick ([select]) unless
     * [keepOverride]: a pick made by hand must stay on the playing file (a
     * cleared override lets the selector re-pick by language, which undoes
     * a pick of an untagged track or of another track in the same
     * language); it does not match the tracks of another file anyway.
     */
    fun setPreferredLanguages(
        trackSelector: DefaultTrackSelector,
        languages: List<String>,
        keepOverride: Boolean = false,
    ) {
        val builder = trackSelector.buildUponParameters()
            .setPreferredAudioLanguages(*languages.toTypedArray())
        if (!keepOverride) builder.clearOverridesOfType(C.TRACK_TYPE_AUDIO)
        trackSelector.setParameters(builder)
    }
}
