package com.flowgroove.app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** A tempo change mid-bar keeps the bar phase; only a reset or a new meter starts a new bar. */
class GridRebaseTest {
    private val sampleRate = 48_000
    private val ticks = listOf(
        NativeMetronomeTick(0, true, 1600.0),
        NativeMetronomeTick(1, true, 800.0),
        NativeMetronomeTick(2, true, 800.0),
        NativeMetronomeTick(3, true, 800.0)
    )
    private val at120 = NativeMetronomeConfig(
        initialTick = -1,
        intervalMicros = 500_000,
        waveType = "sine",
        volume = 0.5f,
        hapticsEnabled = false,
        ticks = ticks,
        bpm = 120.0,
        ticksPerBar = 4
    )
    private val at140 = at120.copy(intervalMicros = 428_571, bpm = 140.0, initialTick = 1)

    private fun tickFrame(tick: Long, config: NativeMetronomeConfig, epoch: Long) =
        absoluteTickFrame(tick, config.intervalMicros.toDouble(), sampleRate, epoch)

    private fun listIndex(tick: Long, config: NativeMetronomeConfig) =
        (config.initialTick + 1 + tick).mod(config.ticks.size.toLong()).toInt()

    @Test
    fun tempoChangeMidBarKeepsTheNextBeatAndItsPlaceInTheBar() {
        val epoch = 100L
        // Bar 2 started at tick 8; we are between beat 2 (tick 9) and beat 3 (tick 10).
        val now = tickFrame(9, at120, epoch) + 5_000
        val anchor = rebaseGrid(at120, epoch, 0L, at140, now, nextBar = 3, sampleRate = sampleRate)

        assertEquals(10L, anchor.gridStartTick)
        assertEquals(10L, anchor.oldGridEndTick)
        // Beat 3 sounds exactly where the old tempo had it, still as beat 3.
        assertEquals(tickFrame(10, at120, epoch), tickFrame(10, anchor.config, anchor.epochFrame))
        assertEquals(2, listIndex(10, anchor.config))
        // From there on the new tempo, and bar 3 starts on its downbeat.
        val newInterval = tickFrame(11, anchor.config, anchor.epochFrame) - tickFrame(10, anchor.config, anchor.epochFrame)
        assertTrue(kotlin.math.abs(newInterval - 20_571) <= 1)
        assertEquals(
            tickFrame(12, anchor.config, anchor.epochFrame),
            barStartFrame(3, 4, anchor.config.intervalMicros.toDouble(), sampleRate, anchor.epochFrame)
        )
        assertEquals(0, listIndex(12, anchor.config))
    }

    @Test
    fun aTickOnTheChunkBoundaryIsKept() {
        val now = tickFrame(6, at120, 0L)
        val anchor = rebaseGrid(at120, 0L, 0L, at140, now, nextBar = 2, sampleRate = sampleRate)
        assertEquals(6L, anchor.gridStartTick)
        assertEquals(now, tickFrame(6, anchor.config, anchor.epochFrame))
    }

    @Test
    fun repeatedTempoChangesNeverDriftOrRepeatABeat() {
        var config = at120
        var epoch = 0L
        var start = 0L
        var now = 1_000L
        var lastTick = -1L
        var lastFrame = Long.MIN_VALUE
        for (step in 0 until 200) {
            val next = config.copy(intervalMicros = 400_000L + (step * 7_919L) % 300_000L)
            val anchor = rebaseGrid(config, epoch, start, next, now, nextBar = 0, sampleRate = sampleRate)
            val frame = tickFrame(anchor.gridStartTick, anchor.config, anchor.epochFrame)
            assertTrue(anchor.gridStartTick > lastTick)
            assertTrue(frame >= now && frame > lastFrame)
            lastTick = anchor.gridStartTick
            lastFrame = frame
            config = anchor.config
            epoch = anchor.epochFrame
            start = anchor.gridStartTick
            now = frame + 1 + step * 37L
        }
    }

    @Test
    fun resetPhaseAndNewMeterStartANewBar() {
        val now = tickFrame(9, at120, 0L) + 5_000
        for (next in listOf(at140.copy(resetPhase = true), at120.copy(ticksPerBar = 3, ticks = ticks.take(3)))) {
            val anchor = rebaseGrid(at120, 0L, 0L, next, now, nextBar = 3, sampleRate = sampleRate)
            assertEquals(3L * next.ticksPerBar, anchor.gridStartTick)
            assertEquals(now, tickFrame(anchor.gridStartTick, anchor.config, anchor.epochFrame))
            assertEquals(10L, anchor.oldGridEndTick)
            assertEquals(false, anchor.config.resetPhase)
            // Whatever was played last, a new bar starts on beat 1.
            assertEquals(0, listIndex(anchor.gridStartTick, anchor.config))
        }
    }

    @Test
    fun resetPhaseIsNeverTheSameGrid() {
        assertTrue(!at120.sameGrid(at120.copy(resetPhase = true)))
    }
}
