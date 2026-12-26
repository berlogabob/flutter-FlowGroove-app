package com.flowgroove.app

import kotlin.math.abs

/**
 * A beat shared with other players: bar 0, beat 1 is heard at [startNanos] on this
 * phone's steady clock ([System.nanoTime]), and each tick is [intervalMicros] long,
 * not rounded. [startMs] is the same start as the others know it.
 */
internal data class SharedGrid(
    val startMs: Long,
    val startNanos: Long,
    val intervalMicros: Double
) {
    companion object {
        /**
         * Dart reads the shared clock (`sharedMs`) and the wall clock (`wallMs`) in one
         * moment: what has passed on the wall clock since then is how old the reading is.
         */
        fun from(
            args: Map<*, *>,
            wallMs: Long = System.currentTimeMillis(),
            nanos: Long = System.nanoTime()
        ): SharedGrid {
            fun number(key: String) = requireNotNull(args[key] as? Number) { "Missing grid $key" }
            val startMs = number("startMs").toLong()
            val ageMs = number("sharedMs").toLong() - startMs + wallMs - number("wallMs").toLong()
            return SharedGrid(
                startMs, nanos - ageMs * 1_000_000L,
                number("intervalMicros").toDouble().also { require(it.isFinite() && it > 0) { "Invalid grid" } }
            )
        }
    }
}

/** Frame [frame] is heard at [nanos] on the phone's steady clock. */
internal data class FrameClock(val frame: Long, val nanos: Long) {
    /** The frame on which bar 0, beat 1 of [shared] is heard. */
    fun startOf(shared: SharedGrid, sampleRate: Int): Long =
        frame + Math.round((shared.startNanos - nanos) * (sampleRate / 1e9))
}

/**
 * Decides when a click that follows a shared beat has to move. The sound clock and the
 * steady clock drift apart by some milliseconds in a few minutes.
 */
internal class GridLock(sampleRate: Int) {
    private val lostFrames = sampleRate / 20 // 50 ms
    private val smallestFrames = sampleRate / 200 // 5 ms; less is not heard
    private var sum = 0L
    private var readings = 0
    private var farReadings = 0

    /** How many frames the click has to move at the next bar line. */
    var correction = 0L
        private set

    /**
     * Takes in how late the click is, about ten times a second. False when it is so far
     * off that it has to join again at once: the sound stood still, went to another
     * output, or the shared clock was set. One odd reading alone does not say so.
     */
    fun read(lateFrames: Long): Boolean {
        if (abs(lateFrames) > lostFrames) return ++farReadings < 3
        farReadings = 0
        if (correction != 0L) return true
        sum += lateFrames
        if (++readings < 20) return true
        val late = sum / readings
        sum = 0
        readings = 0
        if (abs(late) >= smallestFrames) correction = -late
        return true
    }

    fun reset() {
        sum = 0
        readings = 0
        farReadings = 0
        correction = 0
    }
}
