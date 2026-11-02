package dev.beamlak.flixquest_v2.pro

import android.app.Activity
import android.content.Context
import android.media.MediaCodecList
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.view.Display
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * What FlixQuest Pro's source picker asks the device: the network in use (for
 * "Wi-Fi only" torrents and the mobile-data quality cap) and which video the
 * decoders and screen handle (so it does not auto-pick a stream the phone
 * cannot play).
 */
class ProDeviceBridge(private val activity: Activity, messenger: BinaryMessenger) {
    init {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "network" -> result.success(network())
                "videoCapabilities" -> result.success(videoCapabilities())
                "freeSpace" -> result.success(freeSpace(call.argument<String>("path")))
                else -> result.notImplemented()
            }
        }
    }

    /** Free and total bytes on the volume holding [path] (the resume cache). */
    private fun freeSpace(path: String?): Map<String, Long> {
        return try {
            val dir = java.io.File(path ?: activity.cacheDir.path)
            var probe: java.io.File? = dir
            while (probe != null && !probe.exists()) probe = probe.parentFile
            val fs = android.os.StatFs((probe ?: activity.cacheDir).path)
            mapOf("free" to fs.availableBytes, "total" to fs.totalBytes)
        } catch (e: Exception) {
            mapOf("free" to -1L, "total" to -1L)
        }
    }

    private fun network(): Map<String, Any> {
        val cm = activity.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val caps = cm.getNetworkCapabilities(cm.activeNetwork)
        val type = when {
            caps == null -> "none"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "ethernet"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "cellular"
            else -> "other"
        }
        return mapOf("type" to type, "metered" to cm.isActiveNetworkMetered)
    }

    private fun videoCapabilities(): Map<String, Any?> {
        val types = HashSet<String>()
        var maxHeight = 0
        for (info in MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos) {
            if (info.isEncoder) continue
            for (type in info.supportedTypes) {
                val t = type.lowercase()
                types.add(t)
                if (t == "video/avc" || t == "video/hevc" || t == "video/av01" || t == "video/x-vnd.on2.vp9") {
                    try {
                        val vc = info.getCapabilitiesForType(type).videoCapabilities ?: continue
                        val h = when {
                            vc.isSizeSupported(3840, 2160) -> 2160
                            vc.isSizeSupported(2560, 1440) -> 1440
                            vc.isSizeSupported(1920, 1080) -> 1080
                            vc.isSizeSupported(1280, 720) -> 720
                            else -> 480
                        }
                        if (h > maxHeight) maxHeight = h
                    } catch (_: Exception) {
                    }
                }
            }
        }
        val hdrTypes = HashSet<Int>()
        try {
            val display: Display? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                activity.display
            } else {
                @Suppress("DEPRECATION")
                activity.windowManager.defaultDisplay
            }
            if (display != null) {
                if (Build.VERSION.SDK_INT >= 34) {
                    display.mode.supportedHdrTypes.forEach { hdrTypes.add(it) }
                }
                @Suppress("DEPRECATION")
                display.hdrCapabilities?.supportedHdrTypes?.forEach { hdrTypes.add(it) }
            }
        } catch (_: Exception) {
        }
        val dvDecoder = types.contains("video/dolby-vision")
        return mapOf(
            "hevc" to types.contains("video/hevc"),
            "av1" to types.contains("video/av01"),
            "vp9" to types.contains("video/x-vnd.on2.vp9"),
            "dolbyVision" to (dvDecoder && hdrTypes.contains(Display.HdrCapabilities.HDR_TYPE_DOLBY_VISION)),
            "dolbyVisionDecoder" to dvDecoder,
            "hdr10" to hdrTypes.contains(Display.HdrCapabilities.HDR_TYPE_HDR10),
            "hdr10Plus" to hdrTypes.contains(Display.HdrCapabilities.HDR_TYPE_HDR10_PLUS),
            "hlg" to hdrTypes.contains(Display.HdrCapabilities.HDR_TYPE_HLG),
            "maxHeight" to (if (maxHeight == 0) null else maxHeight),
        )
    }

    companion object {
        const val CHANNEL = "dev.winston.flixquestpro/device"
    }
}
