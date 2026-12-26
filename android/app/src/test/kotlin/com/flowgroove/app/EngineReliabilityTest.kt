package com.flowgroove.app

import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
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

    @Test
    fun aDeadOutputIsAnErrorNotAQuietEnd() {
        assertThrows(IllegalStateException::class.java) {
            writeAll(10, { true }, { -6 }, {}, { _, _ -> false })
        }
        assertThrows(IllegalStateException::class.java) {
            writeAll(10, { true }, { 0 }, {}, { _, _ -> false })
        }
    }

    @Test
    fun aWriteGoesOnAfterAStallAndARebuild() {
        val answers = ArrayDeque(listOf(4, 0, -6, 6))
        var waits = 0
        val rebuiltAt = mutableListOf<Int>()
        val written = writeAll(
            10, { true }, { answers.removeFirst() }, { waits++ }, { from, _ -> rebuiltAt.add(from) }
        )
        assertEquals(10, written)
        assertEquals(1, waits)
        assertEquals(listOf(4), rebuiltAt)
        // Stop is no error.
        assertEquals(0, writeAll(10, { false }, { -6 }, {}, { _, _ -> false }))
    }

    @Test
    fun theSyncRecordingIsWrittenAwayFromTheSoundThread() {
        val wav = File.createTempFile("sync_capture", ".wav")
        val done = CountDownLatch(1)
        var writer: Thread? = null
        val file = object : File(wav.path) {
            override fun getParentFile(): File? {
                writer = Thread.currentThread()
                done.countDown()
                return super.getParentFile()
            }
        }
        val capture = SyncCapture(file, sampleRate = 48_000, maxFrames = 4)
        assertTrue(capture.add(shortArrayOf(1, 9, 2, 9, 3, 9, 4, 9), channels = 2))
        capture.finish()
        assertTrue(done.await(5, TimeUnit.SECONDS))
        assertNotEquals(Thread.currentThread(), writer)
        writer!!.join(5_000)
        assertEquals(listOf<Byte>(1, 0, 2, 0, 3, 0, 4, 0), wav.readBytes().drop(44))
        wav.delete()
    }
}
