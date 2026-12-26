package com.flowgroove.app

import kotlin.concurrent.thread
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The parts of the engine that decide what is played, written and shown. */
class EngineReliabilityTest {
    private fun config(vararg args: Pair<String, Any?>) = NativeMetronomeConfig.from(mapOf(*args))

    @Test
    fun aSlowTempoIsPlayedAsShown() {
        for (micros in listOf(1_538_462L, 2_000_000L, 60_000_000L)) {
            assertEquals(micros, config("intervalMicros" to micros).intervalMicros)
        }
    }

    @Test
    fun theShownTempoIsTheBeatNotItsParts() {
        assertEquals(120, bpmFromArgs(mapOf("bpm" to 120.0, "intervalMicros" to 250_000)))
        assertEquals(170, bpmFromArgs(mapOf("bpm" to 169.6, "intervalMicros" to 353_774)))
        assertEquals(0, bpmFromArgs(emptyMap<String, Any>()))
    }

    @Test
    fun theLastChangeAlwaysArrives() {
        repeat(300) {
            val pending = PendingConfig()
            val last = 2_000
            val writer = thread { for (tick in 1..last) pending.put(config("initialTick" to tick)) }
            var seen = 0
            while (writer.isAlive) pending.take()?.let { seen = it.initialTick }
            pending.take()?.let { seen = it.initialTick }
            assertEquals(last, seen)
        }
    }

    @Test
    fun aNewBarIsNotLostToAChangeRightAfterIt() {
        val pending = PendingConfig()
        pending.put(config("resetPhase" to true))
        pending.put(config("bpm" to 90.0))
        val taken = pending.take()!!
        assertEquals(90.0, taken.bpm, 0.0)
        assertTrue(taken.resetPhase)
        assertNull(pending.take())
    }
}
