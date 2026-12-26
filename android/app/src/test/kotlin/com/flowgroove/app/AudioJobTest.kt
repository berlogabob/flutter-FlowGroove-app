package com.flowgroove.app

import java.io.File
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class AudioJobTest {
    @Test
    fun aSongTooBigForMemoryIsAnErrorNotACrash() {
        val outcome = audioJob { throw OutOfMemoryError("Failed to allocate") }
        assertEquals("This song is too long for the memory of this phone", outcome.exceptionOrNull()?.message)
        assertEquals("no file", audioJob { error("no file") }.exceptionOrNull()?.message)
        assertEquals(7, audioJob { 7 }.getOrThrow())
    }

    @Test
    fun samplesAreReadPieceByPieceToTheLastOne() {
        // Longer than one piece, and not a whole number of them.
        val samples = ShortArray(100_001) { (it * 31).toShort() }
        val file = File.createTempFile("backing", ".pcm")
        try {
            file.outputStream().buffered().use { out ->
                for (sample in samples) {
                    out.write(sample.toInt() and 0xff)
                    out.write((sample.toInt() shr 8) and 0xff)
                }
            }
            assertArrayEquals(samples, readPcm16(file))
            file.appendBytes(byteArrayOf(1))
            assertThrows(IllegalArgumentException::class.java) { readPcm16(file) }
            file.writeBytes(ByteArray(0))
            assertTrue(readPcm16(file).isEmpty())
        } finally {
            file.delete()
        }
    }
}
