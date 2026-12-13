package com.flowgroove.app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

/** A song that holds no one tempo: the click and the backing follow its own bars. */
class SongBarsTest {
    private val sampleRate = 1_000
    // Bars of 2.0, 1.9 and 2.2 s: a band that drifts around 120 BPM.
    private val starts = doubleArrayOf(0.0, 2.0, 3.9, 6.1)
    private val bars = SongBars(starts)
    private val interval = 500_000.0
    private val ticks = 4

    @Test
    fun ticksFallEvenlyInsideEachOfTheSongsBars() {
        fun tick(index: Long) = absoluteTickFrame(index, interval, sampleRate, 100L, bars, ticks)
        assertEquals(100L, tick(0))
        assertEquals(600L, tick(1))
        assertEquals(2_100L, tick(4))
        assertEquals(2_575L, tick(5))
        assertEquals(4_000L, tick(8))
        assertEquals(4_550L, tick(9))
        // Past both ends, bars as long as the nearest one.
        assertEquals(6_200L, tick(12))
        assertEquals(8_400L, tick(16))
        assertEquals(-400L, tick(-1))
        // Without bars, the steady grid as before.
        assertEquals(2_100L, absoluteTickFrame(4, interval, sampleRate, 100L))
    }

    @Test
    fun firstTickSearchWalksBackWhereTheBarsRunAheadOfTheGrid() {
        // Bars of 2.6 s on a 2 s steady grid: by bar 3 the steady estimate is two
        // beats past the tick to find.
        val late = SongBars(doubleArrayOf(0.0, 2.6, 5.2, 7.8, 10.4))
        val frame = 7_800L
        val tick = firstTickAtOrAfter(frame, 0L, interval, sampleRate, 0L, late, ticks)
        assertEquals(12L, tick)
        assertEquals(frame, absoluteTickFrame(tick, interval, sampleRate, 0L, late, ticks))
    }

    @Test
    fun theBackingPlaysTheSongStraightThroughItsOwnBars() {
        // A ramp: each sample holds its own index, so the mix shows where it reads.
        val song = ShortArray(6_100) { it.toShort() }
        val backing = BackingMixer(sampleRate)
        backing.load(mapOf("song" to song), 120.0, ticks, interval, barStarts = starts)
        backing.command("pad", "launch", 0, 3, false, 0)
        val out = DoubleArray(6_000)
        backing.mix(out, 0L, 120.0, 0L, ticks, interval)
        for (frame in listOf(0, 1_999, 2_000, 3_899, 3_900, 5_999)) {
            assertEquals("frame $frame", frame / 32768.0, out[frame], 1e-9)
        }
    }

    @Test
    fun theClickFollowsTheBarsOnlyOnTheGridTheSongWasRenderedOn() {
        val backing = BackingMixer(sampleRate)
        backing.load(mapOf("song" to ShortArray(10)), 120.0, ticks, interval, barStarts = starts)
        assertNotNull(backing.clickBars(120.0, interval))
        assertNull(backing.clickBars(140.0, 428_571.0))
        backing.load(mapOf("song" to ShortArray(10)), 120.0, ticks, interval)
        assertNull(backing.clickBars(120.0, interval))
    }

    @Test
    fun aRebaseOntoTheSameBarsKeepsTheGrid() {
        val config = NativeMetronomeConfig(
            initialTick = -1,
            intervalMicros = 500_000,
            waveType = "sine",
            volume = 0.5f,
            hapticsEnabled = false,
            ticks = List(4) { NativeMetronomeTick(it, true, 800.0) },
            bpm = 120.0,
            ticksPerBar = ticks
        )
        val epoch = 250L
        val now = absoluteTickFrame(5, interval, sampleRate, epoch, bars, ticks) + 10
        val anchor = rebaseGrid(config, epoch, 0L, config, now, 2, sampleRate, bars, bars)
        assertEquals(epoch, anchor.epochFrame)
        assertEquals(6L, anchor.gridStartTick)
    }
}
