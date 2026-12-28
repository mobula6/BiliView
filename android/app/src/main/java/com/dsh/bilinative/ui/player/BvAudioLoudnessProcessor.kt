package com.dsh.bilinative.ui.player

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor.AudioFormat
import androidx.media3.common.audio.AudioProcessor.UnhandledAudioFormatException
import androidx.media3.common.audio.BaseAudioProcessor
import androidx.media3.common.util.UnstableApi
import com.dsh.bilinative.core.LoudnessMetadata
import java.nio.ByteBuffer
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.pow
import kotlin.math.sign
import kotlin.math.sqrt
import kotlin.math.tanh

/**
 * Real-time LUFS normalization, AGC, body compression, and soft-knee peak limiting DSP
 * implemented as a Media3 BaseAudioProcessor. Supports Float32 and 16-bit PCM streams.
 */
@OptIn(UnstableApi::class)
class BvAudioLoudnessProcessor : BaseAudioProcessor() {

    companion object {
        internal fun computeTargetGainDb(mode: String, loudness: LoudnessMetadata?): Double {
            if (mode == BvPlaybackSettings.LOUDNESS_OFF || loudness == null || !loudness.valid) {
                return 0.0
            }
            val measuredI = loudness.measuredI
            if (!measuredI.isFinite()) return 0.0
            return when (mode) {
                BvPlaybackSettings.LOUDNESS_STANDARD -> {
                    (-14.5 - measuredI).coerceIn(-12.0, 9.5)
                }
                BvPlaybackSettings.LOUDNESS_HIGH -> {
                    var rawGain = (-18.0 - measuredI).coerceIn(-12.0, 6.0)
                    if (loudness.measuredTp.isFinite() && loudness.measuredTp > -29.0) {
                        val peakSafeMax = max(0.0, (-1.0 - loudness.measuredTp) + 2.5)
                        if (rawGain > peakSafeMax) {
                            rawGain = peakSafeMax
                        }
                    }
                    rawGain
                }
                else -> 0.0
            }
        }
    }

    @Volatile
    private var mode: String = BvPlaybackSettings.LOUDNESS_OFF

    @Volatile
    private var loudnessMeta: LoudnessMetadata? = null

    @Volatile
    private var loudnessValid: Boolean = false

    @Volatile
    private var measuredI: Double = 0.0

    @Volatile
    private var preGainDb: Double = 0.0

    @Volatile
    private var preGainLinear: Float = 1.0f

    @Volatile
    var processedBuffers: Long = 0L
        private set

    private var sampleRate: Int = 44100
    private var channelCount: Int = 2
    private var encoding: Int = C.ENCODING_INVALID

    private var envRms: Float = 0.0f
    private var agcGain: Float = 1.0f
    private var currentGain: Float = 1.0f

    fun setLoudness(loudness: LoudnessMetadata?) {
        loudnessMeta = loudness
        if (loudness != null && loudness.valid && loudness.measuredI.isFinite()) {
            loudnessValid = true
            measuredI = loudness.measuredI
        } else {
            loudnessValid = false
            measuredI = 0.0
        }
        recomputePreGain()
    }

    fun setMode(newMode: String) {
        mode = when (newMode) {
            BvPlaybackSettings.LOUDNESS_STANDARD,
            BvPlaybackSettings.LOUDNESS_HIGH -> newMode
            else -> BvPlaybackSettings.LOUDNESS_OFF
        }
        recomputePreGain()
    }

    private fun recomputePreGain() {
        val gdb = computeTargetGainDb(mode, loudnessMeta)
        preGainDb = gdb
        preGainLinear = 10.0.pow(gdb / 20.0).toFloat()
    }

    fun isMetadataValid(): Boolean = loudnessValid

    fun currentMeasuredI(): Double = measuredI

    fun currentTargetGainDb(modeOverride: String = mode): Double =
        computeTargetGainDb(modeOverride, loudnessMeta)

    override fun onConfigure(inputAudioFormat: AudioFormat): AudioFormat {
        if (inputAudioFormat.encoding != C.ENCODING_PCM_FLOAT &&
            inputAudioFormat.encoding != C.ENCODING_PCM_16BIT
        ) {
            encoding = C.ENCODING_INVALID
            throw UnhandledAudioFormatException(inputAudioFormat)
        }
        sampleRate = inputAudioFormat.sampleRate.coerceAtLeast(8000)
        channelCount = inputAudioFormat.channelCount.coerceAtLeast(1)
        encoding = inputAudioFormat.encoding
        return inputAudioFormat
    }

    override fun isActive(): Boolean =
        encoding == C.ENCODING_PCM_FLOAT || encoding == C.ENCODING_PCM_16BIT

    override fun onFlush() {
        envRms = 0.0f
        agcGain = 1.0f
        currentGain = if (mode == BvPlaybackSettings.LOUDNESS_OFF) 1.0f else preGainLinear
    }

    override fun onReset() {
        encoding = C.ENCODING_INVALID
        envRms = 0.0f
        agcGain = 1.0f
        currentGain = 1.0f
        processedBuffers = 0L
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        val remaining = inputBuffer.remaining()
        if (remaining <= 0) return

        val curMode = mode
        val baseGain = preGainLinear
        val hasMeta = loudnessValid

        if (curMode == BvPlaybackSettings.LOUDNESS_OFF && abs(currentGain - 1.0f) < 1e-3f) {
            envRms = 0.0f
            agcGain = 1.0f
            currentGain = 1.0f
            val out = replaceOutputBuffer(remaining)
            out.put(inputBuffer)
            out.flip()
            return
        }

        val isFloat = (encoding == C.ENCODING_PCM_FLOAT)
        val bytesPerSample = if (isFloat) 4 else 2
        val sampleCount = remaining / bytesPerSample
        if (sampleCount <= 0) {
            inputBuffer.position(inputBuffer.limit())
            return
        }
        val channels = channelCount.coerceAtLeast(1)
        val frameCount = (sampleCount / channels).coerceAtLeast(1)

        val startPos = inputBuffer.position()
        var sumSq = 0.0
        var maxPeak = 0.0f
        if (isFloat) {
            for (i in 0 until sampleCount) {
                val s = inputBuffer.getFloat(startPos + i * 4)
                val clean = if (s.isFinite()) s else 0.0f
                val a = abs(clean)
                if (a > maxPeak) maxPeak = a
                sumSq += (clean * clean).toDouble()
            }
        } else {
            val inv32768 = 1.0f / 32768.0f
            for (i in 0 until sampleCount) {
                val s = inputBuffer.getShort(startPos + i * 2) * inv32768
                val a = abs(s)
                if (a > maxPeak) maxPeak = a
                sumSq += (s * s).toDouble()
            }
        }
        processedBuffers++

        val rawRms = sqrt(sumSq / sampleCount.toDouble()).toFloat()
        val preRms = rawRms * baseGain
        val dt = (frameCount.toFloat() / sampleRate.toFloat()).coerceAtLeast(0.001f)

        var targetGain = if (curMode == BvPlaybackSettings.LOUDNESS_OFF) {
            1.0f
        } else {
            val isStandard = (curMode == BvPlaybackSettings.LOUDNESS_STANDARD)
            val envAttackTau = if (isStandard) 0.18f else 0.45f
            val envReleaseTau = if (isStandard) 1.15f else 3.00f
            val targetRms = if (isStandard) 0.188f else 0.126f
            val minAgc = if (isStandard) {
                if (hasMeta) 0.631f else 0.316f
            } else {
                if (hasMeta) 0.794f else 0.316f
            }
            val maxAgc = if (isStandard) {
                if (hasMeta) 1.585f else 2.818f
            } else {
                if (hasMeta) 1.259f else 1.778f
            }
            val agcDownTau = if (isStandard) 0.85f else 1.15f
            val agcUpTau = if (isStandard) 2.00f else 4.50f

            if (rawRms > 0.0035f) {
                val envCoeff = if (preRms > envRms) {
                    1.0f - exp(-dt / envAttackTau)
                } else {
                    1.0f - exp(-dt / envReleaseTau)
                }
                envRms = if (envRms > 0.0f) envRms + envCoeff * (preRms - envRms) else preRms
                val desiredAgc = (targetRms / max(envRms, 0.025f)).coerceIn(minAgc, maxAgc)
                val agcTau = if (desiredAgc < agcGain) agcDownTau else agcUpTau
                val agcCoeff = 1.0f - exp(-dt / agcTau)
                agcGain += agcCoeff * (desiredAgc - agcGain)
            }

            val levelAfterAgc = envRms * agcGain
            var compLinear = 1.0f
            val compThreshLin = if (isStandard) 0.224f else 0.355f
            val compThreshDb = if (isStandard) -13.0f else -9.0f
            val compSlope = if (isStandard) 0.55f else 0.25f
            val compMaxRed = if (isStandard) 7.5f else 3.5f
            if (levelAfterAgc > compThreshLin && levelAfterAgc > 1e-6f) {
                val db = 20.0f * log10(levelAfterAgc)
                val excess = db - compThreshDb
                if (excess > 0.0f) {
                    val reductionDb = (excess * compSlope).coerceAtMost(compMaxRed)
                    compLinear = 10.0f.pow(-reductionDb / 20.0f)
                }
            }

            val maxGain = if (isStandard) 2.82f else 2.00f
            var g = (baseGain * agcGain * compLinear).coerceIn(0.18f, maxGain)
            val blockCeiling = if (isStandard) 0.891f else 0.794f
            if (maxPeak > 1e-5f && maxPeak * g > blockCeiling) {
                g = minOf(g, blockCeiling / maxPeak)
            }
            g
        }

        var startGain = currentGain
        val releaseAlpha = 1.0f - exp(-dt / 0.045f)
        var endGain = if (targetGain < startGain) {
            targetGain
        } else {
            startGain + releaseAlpha * (targetGain - startGain)
        }
        val safeCeiling = if (curMode == BvPlaybackSettings.LOUDNESS_HIGH) 0.84f else 0.94f
        if (maxPeak > 1e-5f) {
            val maxSafeGain = safeCeiling / maxPeak
            if (endGain > maxSafeGain) endGain = maxSafeGain
            if (startGain > maxSafeGain) startGain = maxSafeGain
        }
        currentGain = endGain

        val applySoftKnee = curMode != BvPlaybackSettings.LOUDNESS_OFF
        val knee = if (curMode == BvPlaybackSettings.LOUDNESS_HIGH) 0.72f else 0.85f
        val limit = if (curMode == BvPlaybackSettings.LOUDNESS_HIGH) 0.850f else 0.944f
        val head = (limit - knee).coerceAtLeast(1e-4f)

        val out = replaceOutputBuffer(sampleCount * bytesPerSample)
        val stepPerFrame = if (frameCount > 1) (endGain - startGain) / frameCount.toFloat() else 0.0f

        var sampleIdx = 0
        if (isFloat) {
            for (f in 0 until frameCount) {
                val g = startGain + stepPerFrame * f
                for (c in 0 until channels) {
                    if (sampleIdx >= sampleCount) break
                    val raw = inputBuffer.getFloat(startPos + sampleIdx * 4)
                    var y = (if (raw.isFinite()) raw else 0.0f) * g
                    if (applySoftKnee && abs(y) > knee) {
                        val absY = abs(y)
                        val shaped = knee + head * tanh(((absY - knee) / head).toDouble()).toFloat()
                        y = sign(y) * shaped
                    }
                    out.putFloat(y.coerceIn(-1.0f, 1.0f))
                    sampleIdx++
                }
            }
            while (sampleIdx < sampleCount) {
                val raw = inputBuffer.getFloat(startPos + sampleIdx * 4)
                var y = (if (raw.isFinite()) raw else 0.0f) * endGain
                if (applySoftKnee && abs(y) > knee) {
                    val absY = abs(y)
                    val shaped = knee + head * tanh(((absY - knee) / head).toDouble()).toFloat()
                    y = sign(y) * shaped
                }
                out.putFloat(y.coerceIn(-1.0f, 1.0f))
                sampleIdx++
            }
        } else {
            val inv32768 = 1.0f / 32768.0f
            for (f in 0 until frameCount) {
                val g = startGain + stepPerFrame * f
                for (c in 0 until channels) {
                    if (sampleIdx >= sampleCount) break
                    val raw = inputBuffer.getShort(startPos + sampleIdx * 2) * inv32768
                    var y = raw * g
                    if (applySoftKnee && abs(y) > knee) {
                        val absY = abs(y)
                        val shaped = knee + head * tanh(((absY - knee) / head).toDouble()).toFloat()
                        y = sign(y) * shaped
                    }
                    val scaled = (y.coerceIn(-1.0f, 1.0f) * 32767.0f).toInt().coerceIn(-32768, 32767)
                    out.putShort(scaled.toShort())
                    sampleIdx++
                }
            }
            while (sampleIdx < sampleCount) {
                val raw = inputBuffer.getShort(startPos + sampleIdx * 2) * inv32768
                var y = raw * endGain
                if (applySoftKnee && abs(y) > knee) {
                    val absY = abs(y)
                    val shaped = knee + head * tanh(((absY - knee) / head).toDouble()).toFloat()
                    y = sign(y) * shaped
                }
                val scaled = (y.coerceIn(-1.0f, 1.0f) * 32767.0f).toInt().coerceIn(-32768, 32767)
                out.putShort(scaled.toShort())
                sampleIdx++
            }
        }
        inputBuffer.position(inputBuffer.limit())
        out.flip()
    }
}
