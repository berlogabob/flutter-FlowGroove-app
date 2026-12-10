package com.flowgroove.app

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.log10
import kotlin.math.sin
import kotlin.math.sqrt
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The copy of a song the app keeps is at 44.1 kHz whatever the file was at.
 * A song must come out of that on its own time, at its own level, and with
 * nothing folded back into what can be heard.
 */
class ResamplerTest {
    private fun all(resampler: Resampler, input: ShortArray): ShortArray =
        resampler.feed(input) + resampler.flush()

    private fun tone(rate: Int, hz: Double, seconds: Double, level: Double = 16000.0) =
        ShortArray((rate * seconds).toInt()) { (level * sin(2 * PI * hz * it / rate)).toInt().toShort() }

    /** RMS of the middle of [pcm], away from where a tone starts and stops. */
    private fun rms(pcm: ShortArray): Double {
        val from = pcm.size / 4
        val to = pcm.size * 3 / 4
        var sum = 0.0
        for (i in from until to) sum += pcm[i].toDouble() * pcm[i]
        return sqrt(sum / (to - from))
    }

    private fun db(ratio: Double) = 20 * log10(ratio)

    @Test
    fun aHitStaysOnItsOwnTime() {
        // A click one second into a 48 kHz file is one second into the copy.
        val input = ShortArray(96_000).also { it[48_000] = 20_000 }
        val out = all(Resampler(48_000, 44_100, 1), input)
        val peak = out.indices.maxByOrNull { abs(out[it].toInt()) }!!
        assertEquals(44_100.0, peak.toDouble(), 1.0)
        assertEquals(88_200.0, out.size.toDouble(), 1.0)
    }

    @Test
    fun aToneKeepsItsLevel() {
        for (hz in listOf(1_000.0, 10_000.0, 18_000.0)) {
            val input = tone(48_000, hz, 1.0)
            val out = all(Resampler(48_000, 44_100, 1), input)
            assertEquals("$hz Hz", 0.0, db(rms(out) / rms(input)), if (hz < 15_000) 0.1 else 0.5)
        }
    }

    @Test
    fun nothingAboveWhatTheCopyCanHoldFoldsBackIntoIt() {
        // 30 kHz in a 96 kHz file would land at 14.1 kHz in a 44.1 kHz copy.
        val input = tone(96_000, 30_000.0, 1.0)
        val out = all(Resampler(96_000, 44_100, 1), input)
        assertTrue("${db(rms(out) / rms(input))} dB", db(rms(out) / rms(input)) < -60)
    }

    @Test
    fun aFileAtALowerRateComesUpWithoutAnEcho() {
        // 5 kHz at 22.05 kHz: its image at 17.05 kHz must not be in the copy.
        val input = tone(22_050, 5_000.0, 1.0)
        val out = all(Resampler(22_050, 44_100, 1), input)
        assertEquals(0.0, db(rms(out) / rms(input)), 0.1)
        // What is left after the tone itself is taken away.
        val rest = ShortArray(out.size) { (out[it] - 16000.0 * sin(2 * PI * 5_000.0 * it / 44_100)).toInt().toShort() }
        assertTrue("${db(rms(rest) / rms(input))} dB", db(rms(rest) / rms(input)) < -55)
    }

    @Test
    fun itDoesNotMatterHowTheAudioArrives() {
        val input = tone(48_000, 440.0, 0.5)
        val whole = all(Resampler(48_000, 44_100, 1), input)
        for (chunk in listOf(1, 7, 4096)) {
            val resampler = Resampler(48_000, 44_100, 1)
            var pieces = ShortArray(0)
            var at = 0
            while (at < input.size) {
                val to = minOf(input.size, at + chunk)
                pieces += resampler.feed(input.copyOfRange(at, to))
                at = to
            }
            pieces += resampler.flush()
            assertArrayEquals("in chunks of $chunk", whole, pieces)
        }
    }

    @Test
    fun twoChannelsStayApart() {
        // Left a tone, right silence, interleaved.
        val left = tone(48_000, 1_000.0, 0.5)
        val input = ShortArray(left.size * 2) { if (it % 2 == 0) left[it / 2] else 0 }
        val out = all(Resampler(48_000, 44_100, 2), input)
        var right = 0
        for (i in 1 until out.size step 2) right = maxOf(right, abs(out[i].toInt()))
        assertEquals(0, right)
        assertEquals(0.0, db(rms(ShortArray(out.size / 2) { out[it * 2] }) / rms(left)), 0.1)
    }

    @Test
    fun theSameRateIsLeftAlone() {
        val input = tone(44_100, 440.0, 0.1)
        assertArrayEquals(input, all(Resampler(44_100, 44_100, 1), input))
    }
}
