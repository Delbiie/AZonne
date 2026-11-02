package uz.shs.better_player_plus

import android.app.Activity
import android.os.Build
import android.util.Log
import kotlin.math.abs
import kotlin.math.roundToLong

/**
 * Picks the display refresh rate that fits the video's frame rate, so 24p
 * films don't judder on a 60 Hz panel (3:2 pulldown) where the screen can
 * run at 48/72/96/120 Hz. Same resolution only: no mode switch blanking.
 */
internal object DisplayModeMatcher {
    data class Mode(val id: Int, val width: Int, val height: Int, val refresh: Float)

    /** The mode id to ask for, or 0 to leave the system's choice. */
    fun pick(fps: Float?, current: Mode, modes: List<Mode>): Int {
        if (fps == null || fps < 10f || fps > 121f) return 0
        val fits = modes.filter { m ->
            m.width == current.width && m.height == current.height && isMultiple(m.refresh, fps)
        }
        return fits.maxByOrNull { it.refresh }?.id ?: 0
    }

    /** [refresh] is a whole multiple of [fps], within 1% (23.976 on 24 Hz). */
    fun isMultiple(refresh: Float, fps: Float): Boolean {
        val n = (refresh / fps).roundToLong()
        if (n < 1) return false
        return abs(refresh - n * fps) <= refresh * 0.01f
    }

    fun apply(activity: Activity?, fps: Float?) {
        if (activity == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        try {
            val window = activity.window ?: return
            @Suppress("DEPRECATION")
            val display = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) activity.display
            else window.windowManager.defaultDisplay
            display ?: return
            val cur = display.mode
            val current = Mode(cur.modeId, cur.physicalWidth, cur.physicalHeight, cur.refreshRate)
            val modes = display.supportedModes.map {
                Mode(it.modeId, it.physicalWidth, it.physicalHeight, it.refreshRate)
            }
            val id = pick(fps, current, modes)
            val attrs = window.attributes
            if (attrs.preferredDisplayModeId == id) return
            attrs.preferredDisplayModeId = id
            window.attributes = attrs
            Log.d("BetterPlayer", "display mode for ${fps ?: "none"} fps -> $id")
        } catch (e: Exception) {
            Log.w("BetterPlayer", "display mode match failed", e)
        }
    }
}
