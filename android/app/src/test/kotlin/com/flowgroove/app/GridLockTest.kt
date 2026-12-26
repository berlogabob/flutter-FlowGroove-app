package com.flowgroove.app

import kotlin.math.abs
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** How the click finds a shared beat and stays on it. */
class GridLockTest {
    private val rate = 48_000
    private val chunk = 256

    private fun config(bpm: Double, startNanos: Long = 0L, perBeat: Int = 1, startMs: Long = 0L) =
        NativeMetronomeConfig(
            initialTick = -1,
            intervalMicros = Math.round(60_000_000 / bpm / perBeat),
            waveType = "sine",
            volume = 0.5f,
            hapticsEnabled = false,
            ticks = List(4 * perBeat) { NativeMetronomeTick(it, true, 800.0) },
            bpm = bpm,
            ticksPerBar = 4 * perBeat,
            grid = SharedGrid(startMs, startNanos, 60_000_000 / bpm / perBeat)
        )

    /**
     * A sound device that starts [delayMs] late and runs [ppm] fast against the phone's
     * steady clock. [ticks] are what is heard: when (ms on that clock), and which.
     */
    private inner class Device(val timeline: ClickTimeline, var delayMs: Double, val ppm: Double = 0.0) {
        var frame = 0L
        val ticks = mutableListOf<Pair<Double, HeardTick>>()

        fun heardAt(frame: Long) = delayMs + frame * 1000.0 / (rate * (1 + ppm / 1e6))

        fun until(ms: Double, change: (Long) -> Unit = {}) {
            val out = DoubleArray(chunk)
            var lastRead = frame - rate
            while (heardAt(frame) < ms) {
                if (timeline.waiting || frame - lastRead >= rate / 10) {
                    lastRead = frame
                    timeline.read(FrameClock(frame, (heardAt(frame) * 1e6).toLong()), frame)
                }
                change(timeline.correct(frame))
                timeline.mix(out, frame)
                frame += chunk
                while (timeline.ticks.isNotEmpty()) {
                    timeline.ticks.removeFirst().let { ticks.add(heardAt(it.frame) to it) }
                }
            }
        }
    }

    @Test
    fun theAgeOfAReadingIsTakenIntoAccount() {
        val args = mapOf("startMs" to 1_000L, "sharedMs" to 4_000L, "wallMs" to 70_000L, "intervalMicros" to 500_000.0)
        // Read 40 ms ago, when the grid was 3 s old.
        val grid = SharedGrid.from(args, wallMs = 70_040L, nanos = 9_000_000_000L)
        assertEquals(SharedGrid(1_000L, 5_960_000_000L, 500_000.0), grid)
    }

    @Test
    fun anHourOnAClockThatRunsWrongStaysOnTheBeat() {
        // 16th notes at 110: no whole number of microseconds, 80 ppm fast: 0.3 s an hour.
        for (ppm in listOf(80.0, -80.0)) {
            val config = config(110.0, startNanos = -7_300_000_000L, perBeat = 4)
            val device = Device(ClickTimeline(config, rate), delayMs = 180.0, ppm = ppm)
            device.until(3_600_000.0)
            val interval = config.grid!!.intervalMicros / 1000
            var worst = 0.0
            for ((i, tick) in device.ticks.withIndex()) {
                val number = Math.round((tick.first + 7_300) / interval)
                worst = maxOf(worst, abs(tick.first + 7_300 - number * interval))
                assertEquals((number % 16).toInt(), tick.second.index)
                if (i == 0) continue
                // No click is lost or doubled, and only a bar line moves.
                val gap = tick.first - device.ticks[i - 1].first
                if (tick.second.index != 0) assertEquals(interval, gap, 0.05)
                assertEquals(interval, gap, 7.0)
            }
            assertTrue("worst $worst ms", worst < 7)
            assertEquals(3_600_000 / interval, device.ticks.size.toDouble(), 5.0)
        }
    }

    @Test
    fun aNewTempoOnANewGridTakesTheNearestTick() {
        val timeline = ClickTimeline(config(120.0), rate)
        val device = Device(timeline, delayMs = 0.0)
        device.until(1_100.0)
        // The host changed to 100 on the bar line at 2 s, and says so at 1.1 s.
        timeline.change(config(100.0, startNanos = 2_000_000_000L, startMs = 2_000), device.frame)
        device.until(3_000.0)
        assertEquals(
            listOf(0L to 0, 500L to 1, 1_000L to 2, 2_000L to 0, 2_600L to 1),
            device.ticks.map { Math.round(it.first) to it.second.index }
        )
    }

    @Test
    fun aNewVolumeOrAFreshReadingDoesNotMoveTheClick() {
        val timeline = ClickTimeline(config(120.0), rate)
        val device = Device(timeline, delayMs = 0.0)
        device.until(700.0)
        val epoch = timeline.epochFrame
        timeline.change(config(120.0, startNanos = 2_000_000L).copy(volume = 0.2f), device.frame)
        assertEquals(epoch, timeline.epochFrame)
        device.until(1_600.0)
        assertEquals(listOf(0, 1, 2, 3), device.ticks.map { it.second.index })
    }

    @Test
    fun anotherOutputJoinsAgainAtTheNextTick() {
        val timeline = ClickTimeline(config(120.0), rate)
        val device = Device(timeline, delayMs = 0.0)
        device.until(5_100.0)
        // Bluetooth: everything is heard 230 ms later from here on.
        device.delayMs = 230.0
        val before = device.ticks.size
        device.until(9_000.0)
        val off = device.ticks.drop(before).map { abs(it.first - Math.round(it.first / 500) * 500) }
        assertTrue("$off", off.drop(1).all { it < 1 } && off.size >= 7)
    }

    @Test
    fun oneOddReadingChangesNothing() {
        val lock = GridLock(rate)
        assertTrue(lock.read(9_000))
        assertTrue(lock.read(9_000))
        assertTrue(lock.read(10))
        assertTrue(lock.read(9_000))
        assertTrue(lock.read(9_000))
        assertFalse(lock.read(9_000))
        lock.reset()
        repeat(100) { assertTrue(lock.read(200)) }
        assertEquals("4 ms are not heard", 0L, lock.correction)
        repeat(20) { lock.read(480) }
        assertEquals(-480L, lock.correction)
    }

    @Test
    fun aPadGoesOnWhenTheBarLineMoves() {
        val backing = BackingMixer(rate)
        backing.load(mapOf("s" to ShortArray(rate * 8) { 1000 }), 120.0, 4, 500_000.0)
        val states = mutableListOf<String>()
        backing.onState = { _, state, _ -> states.add(state) }
        backing.command("n:1", "launch", 0, 4, true, 0)
        backing.mix(DoubleArray(chunk), 0, 120.0, 0, 4, 500_000.0)
        backing.moveEpoch(300)
        val out = DoubleArray(chunk)
        backing.mix(out, 2_048, 120.0, 300, 4, 500_000.0)
        assertEquals(listOf("queued", "playing"), states)
        assertTrue(out.all { it > 0 })
    }
}
