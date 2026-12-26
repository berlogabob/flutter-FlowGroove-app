package com.flowgroove.app

import org.junit.Assert.assertEquals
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
}
