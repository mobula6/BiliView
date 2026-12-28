package com.dsh.bilinative.ui.player

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor.AudioFormat
import androidx.media3.common.util.UnstableApi
import com.dsh.bilinative.core.LoudnessMetadata
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.sin
import kotlin.math.sqrt

@OptIn(UnstableApi::class)
class BvAudioLoudnessProcessorTest {

    private fun makeSineFloatBuffer(
        amplitude: Float,
        frames: Int = 2048,
        channels: Int = 2,
        sampleRate: Int = 44100,
    ): ByteBuffer {
        val buf = ByteBuffer.allocateDirect(frames * channels * 4).order(ByteOrder.nativeOrder())
        for (f in 0 until frames) {
            val s = (amplitude * sin(2.0 * PI * 440.0 * f / sampleRate)).toFloat()
            for (c in 0 until channels) {
                buf.putFloat(s)
            }
        }
        buf.flip()
        return buf
    }

    private fun makeSpikeFloatBuffer(
        bodyAmp: Float = 0.25f,
        spikeAmp: Float = 0.98f,
        frames: Int = 2048,
        channels: Int = 2,
        sampleRate: Int = 44100,
    ): ByteBuffer {
        val buf = ByteBuffer.allocateDirect(frames * channels * 4).order(ByteOrder.nativeOrder())
        for (f in 0 until frames) {
            val s = if (f in 500..540) {
                if (f % 2 == 0) spikeAmp else -spikeAmp
            } else {
                (bodyAmp * sin(2.0 * PI * 440.0 * f / sampleRate)).toFloat()
            }
            for (c in 0 until channels) {
                buf.putFloat(s)
            }
        }
        buf.flip()
        return buf
    }

    private fun measureFloatRmsAndPeak(buf: ByteBuffer): Pair<Float, Float> {
        val dup = buf.slice().order(ByteOrder.nativeOrder())
        val count = dup.remaining() / 4
        var sumSq = 0.0
        var peak = 0.0f
        for (i in 0 until count) {
            val s = dup.getFloat()
            val a = abs(s)
            if (a > peak) peak = a
            sumSq += (s * s).toDouble()
        }
        return sqrt(sumSq / count.coerceAtLeast(1)).toFloat() to peak
    }

    @Test
    fun loudTrackReducesVolumeMoreInHighDynamicThanStandard() {
        val meta = LoudnessMetadata(
            valid = true,
            measuredI = -10.0,
            measuredLra = 7.0,
            measuredTp = -0.2,
            targetI = -14.0,
            gainDb = -5.0,
        )
        val stdDb = BvAudioLoudnessProcessor.computeTargetGainDb(BvPlaybackSettings.LOUDNESS_STANDARD, meta)
        val highDb = BvAudioLoudnessProcessor.computeTargetGainDb(BvPlaybackSettings.LOUDNESS_HIGH, meta)
        assertTrue("Expected highGainDb ($highDb) < standardGainDb ($stdDb) < 0", highDb < stdDb && stdDb < 0.0)

        fun runMode(mode: String): Float {
            val proc = BvAudioLoudnessProcessor()
            proc.configure(AudioFormat(44100, 2, C.ENCODING_PCM_FLOAT))
            proc.flush()
            proc.setLoudness(meta)
            proc.setMode(mode)
            proc.flush()
            var lastRms = 0f
            repeat(6) {
                val input = makeSineFloatBuffer(0.45f)
                proc.queueInput(input)
                lastRms = measureFloatRmsAndPeak(proc.output).first
            }
            return lastRms
        }

        val offRms = runMode(BvPlaybackSettings.LOUDNESS_OFF)
        val stdRms = runMode(BvPlaybackSettings.LOUDNESS_STANDARD)
        val highRms = runMode(BvPlaybackSettings.LOUDNESS_HIGH)
        assertTrue("Expected highRms ($highRms) < stdRms ($stdRms) < offRms ($offRms)", highRms < stdRms && stdRms < offRms)
    }

    @Test
    fun quietTrackBoostsStandardAndGentlyBoostsHighDynamicWithTruePeakGuard() {
        val quietLowPeak = LoudnessMetadata(
            valid = true,
            measuredI = -24.0,
            measuredLra = 6.0,
            measuredTp = -7.0,
            targetI = -14.0,
            gainDb = 9.0,
        )
        val stdDb = BvAudioLoudnessProcessor.computeTargetGainDb(BvPlaybackSettings.LOUDNESS_STANDARD, quietLowPeak)
        val highDb = BvAudioLoudnessProcessor.computeTargetGainDb(BvPlaybackSettings.LOUDNESS_HIGH, quietLowPeak)
        assertEquals(9.5, stdDb, 0.01)
        assertEquals(6.0, highDb, 0.01)

        val highCrest = LoudnessMetadata(
            valid = true,
            measuredI = -22.0,
            measuredLra = 14.0,
            measuredTp = -0.5,
            targetI = -14.0,
            gainDb = 7.0,
        )
        val guardedHighDb = BvAudioLoudnessProcessor.computeTargetGainDb(BvPlaybackSettings.LOUDNESS_HIGH, highCrest)
        assertEquals(2.0, guardedHighDb, 0.01)
    }

    @Test
    fun suddenSpikePeakIsSoftLimitedBelowBurstCeiling() {
        val procHigh = BvAudioLoudnessProcessor()
        procHigh.configure(AudioFormat(44100, 2, C.ENCODING_PCM_FLOAT))
        procHigh.setLoudness(
            LoudnessMetadata(
                valid = true,
                measuredI = -14.0,
                measuredLra = 8.0,
                measuredTp = -0.3,
                targetI = -14.0,
                gainDb = -1.0,
            ),
        )
        procHigh.setMode(BvPlaybackSettings.LOUDNESS_HIGH)
        procHigh.flush()
        procHigh.queueInput(makeSpikeFloatBuffer(bodyAmp = 0.25f, spikeAmp = 0.98f))
        val (_, highPeak) = measureFloatRmsAndPeak(procHigh.output)
        assertTrue("Expected High Dynamic spike <= 0.855f, was $highPeak", highPeak <= 0.855f)

        val procStd = BvAudioLoudnessProcessor()
        procStd.configure(AudioFormat(44100, 2, C.ENCODING_PCM_FLOAT))
        procStd.setLoudness(null)
        procStd.setMode(BvPlaybackSettings.LOUDNESS_STANDARD)
        procStd.flush()
        procStd.queueInput(makeSpikeFloatBuffer(bodyAmp = 0.25f, spikeAmp = 0.98f))
        val (_, stdPeak) = measureFloatRmsAndPeak(procStd.output)
        assertTrue("Expected Standard spike <= 0.945f, was $stdPeak", stdPeak <= 0.945f)
    }

    @Test
    fun unmeasuredLoudSignalIsAttenuatedByAgcAndHighDynamicSettlesLower() {
        fun settleRms(mode: String): Float {
            val proc = BvAudioLoudnessProcessor()
            proc.configure(AudioFormat(44100, 2, C.ENCODING_PCM_FLOAT))
            proc.setLoudness(null)
            proc.setMode(mode)
            proc.flush()
            var rms = 0f
            repeat(140) {
                proc.queueInput(makeSineFloatBuffer(0.75f))
                rms = measureFloatRmsAndPeak(proc.output).first
            }
            return rms
        }

        val offRms = settleRms(BvPlaybackSettings.LOUDNESS_OFF)
        val stdRms = settleRms(BvPlaybackSettings.LOUDNESS_STANDARD)
        val highRms = settleRms(BvPlaybackSettings.LOUDNESS_HIGH)
        assertTrue("Expected highRms ($highRms) < stdRms ($stdRms) < offRms ($offRms)", highRms < stdRms && stdRms < offRms)
    }

    @Test
    fun offModeIsExactPassThroughAndInt16PathAttenuatesCleanly() {
        val procOff = BvAudioLoudnessProcessor()
        procOff.configure(AudioFormat(44100, 2, C.ENCODING_PCM_FLOAT))
        procOff.setMode(BvPlaybackSettings.LOUDNESS_OFF)
        procOff.flush()
        val input = makeSineFloatBuffer(0.65f, frames = 512)
        val inputCopy = input.duplicate().order(ByteOrder.nativeOrder())
        procOff.queueInput(input)
        val outOff = procOff.output
        assertEquals(inputCopy.remaining(), outOff.remaining())
        while (inputCopy.hasRemaining()) {
            assertEquals(inputCopy.getFloat(), outOff.getFloat(), 0.0f)
        }

        val procInt16 = BvAudioLoudnessProcessor()
        procInt16.configure(AudioFormat(44100, 2, C.ENCODING_PCM_16BIT))
        procInt16.setLoudness(LoudnessMetadata(true, -9.0, 5.0, -0.5, -14.0, -6.0))
        procInt16.setMode(BvPlaybackSettings.LOUDNESS_HIGH)
        procInt16.flush()

        val frames = 1024
        val pcm16 = ByteBuffer.allocateDirect(frames * 4).order(ByteOrder.nativeOrder())
        for (f in 0 until frames) {
            val s = (26000.0 * sin(2.0 * PI * 440.0 * f / 44100.0)).toInt().toShort()
            pcm16.putShort(s)
            pcm16.putShort(s)
        }
        pcm16.flip()
        procInt16.queueInput(pcm16)
        val out16 = procInt16.output
        var maxSample = 0
        while (out16.hasRemaining()) {
            val v = abs(out16.getShort().toInt())
            if (v > maxSample) maxSample = v
        }
        assertTrue("Expected Int16 loud signal attenuated well below 26000, was $maxSample", maxSample in 4000..15000)
    }
}
