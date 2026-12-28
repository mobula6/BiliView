package com.dsh.bilinative.ui.player

import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.os.Build
import com.dsh.bilinative.core.BvLogManager
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

data class HardwareCaps(
    val allowHevc: Boolean,
    val allowAv1: Boolean,
    val maxHeight: Int,
    val maxFps: Int,
    val summary: String,
)

/**
 * Probes real hardware video MediaCodec decoders on the device (ignoring software decoders)
 * so legacy Android 5-8 devices never select software-decoded HEVC/4K/60fps streams.
 */
object HardwareCodecProbe {
    @Volatile
    private var cached: HardwareCaps? = null

    fun peek(): HardwareCaps {
        return cached ?: HardwareCaps(
            allowHevc = false,
            allowAv1 = false,
            maxHeight = 1080,
            maxFps = 60,
            summary = "AVC 1080P60 (探测中)",
        )
    }

    suspend fun probe(): HardwareCaps {
        cached?.let { return it }
        return withContext(Dispatchers.Default) {
            cached?.let { return@withContext it }
            val result = compute()
            cached = result
            BvLogManager.i("HardwareCodecProbe: ${result.summary}")
            result
        }
    }

    private fun isSoftwareCodec(info: MediaCodecInfo): Boolean {
        if (Build.VERSION.SDK_INT >= 29) {
            return info.isSoftwareOnly
        }
        val name = info.name.lowercase()
        return name.startsWith("omx.google.") ||
            name.startsWith("c2.android.") ||
            name.startsWith("omx.ffmpeg.") ||
            name.startsWith("omx.sec.avc.sw") ||
            name.contains(".sw.") ||
            name.contains("sw_dec")
    }

    private fun compute(): HardwareCaps {
        var avcMaxH = 1080
        var avcMaxFps = 30
        var hevcOk = false
        var hevcMaxH = 0
        var hevcMaxFps = 0
        var av1Ok = false
        var av1MaxH = 0
        var av1MaxFps = 0

        try {
            val list = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
            for (info in list) {
                if (info.isEncoder || isSoftwareCodec(info)) continue
                for (type in info.supportedTypes) {
                    val mime = type.lowercase()
                    if (mime != "video/avc" && mime != "video/hevc" && mime != "video/av01") continue
                    val caps = try {
                        info.getCapabilitiesForType(type)?.videoCapabilities
                    } catch (_: Throwable) {
                        null
                    } ?: continue

                    val (h, fps) = probeMaxTier(caps)
                    when (mime) {
                        "video/avc" -> {
                            avcMaxH = maxOf(avcMaxH, h)
                            avcMaxFps = maxOf(avcMaxFps, fps)
                        }
                        "video/hevc" -> {
                            if (h >= 720) hevcOk = true
                            hevcMaxH = maxOf(hevcMaxH, h)
                            hevcMaxFps = maxOf(hevcMaxFps, fps)
                        }
                        "video/av01" -> {
                            if (h >= 720) av1Ok = true
                            av1MaxH = maxOf(av1MaxH, h)
                            av1MaxFps = maxOf(av1MaxFps, fps)
                        }
                    }
                }
            }
        } catch (t: Throwable) {
            BvLogManager.w("HardwareCodecProbe fallback: ${t.message}")
        }

        val maxH = maxOf(avcMaxH, hevcMaxH, av1MaxH).coerceAtLeast(720)
        val maxFps = maxOf(avcMaxFps, hevcMaxFps, av1MaxFps).coerceAtLeast(30)
        val codecs = buildList {
            add("H.264")
            if (hevcOk) add("HEVC")
            if (av1Ok) add("AV1")
        }.joinToString("/")
        val resTag = if (maxH >= 2160) "4K" else "${maxH}P"
        val summary = "硬解 $codecs · $resTag${maxFps}"

        return HardwareCaps(
            allowHevc = hevcOk,
            allowAv1 = av1Ok,
            maxHeight = maxH,
            maxFps = maxFps,
            summary = summary,
        )
    }

    private fun probeMaxTier(caps: MediaCodecInfo.VideoCapabilities): Pair<Int, Int> {
        var maxH = 720
        var maxFps = 30
        val tiers = listOf(
            Triple(3840, 2160, 60.0),
            Triple(3840, 2160, 30.0),
            Triple(1920, 1080, 60.0),
            Triple(1920, 1080, 30.0),
            Triple(1280, 720, 60.0),
            Triple(1280, 720, 30.0),
        )
        for ((w, h, fps) in tiers) {
            val supported = try {
                caps.areSizeAndRateSupported(w, h, fps)
            } catch (_: Throwable) {
                false
            }
            if (supported) {
                maxH = maxOf(maxH, h)
                maxFps = maxOf(maxFps, fps.toInt())
            }
        }
        return maxH to maxFps
    }
}
