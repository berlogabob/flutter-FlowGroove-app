package com.flowgroove.app

import kotlin.math.ceil

/** Where the render loop's tick grid continues after a config change. */
internal data class GridAnchor(
    val epochFrame: Long,
    /** First tick drawn on the new grid. */
    val gridStartTick: Long,
    /** Ticks of the old grid before this one already started; their tails still ring out. */
    val oldGridEndTick: Long,
    val config: NativeMetronomeConfig
)

/** First tick at or after [frame] on a grid, never before [fromTick]. */
internal fun firstTickAtOrAfter(
    frame: Long,
    fromTick: Long,
    intervalMicros: Double,
    sampleRate: Int,
    epochFrame: Long
): Long {
    val intervalFrames = intervalMicros * sampleRate / 1_000_000.0
    var tick = maxOf(fromTick, ceil((frame - epochFrame) / intervalFrames).toLong() - 2)
    while (absoluteTickFrame(tick, intervalMicros, sampleRate, epochFrame) < frame) tick++
    return tick
}

/**
 * Re-anchors the grid at [framesWritten] when [next] replaces [active].
 *
 * A tempo or accent change keeps the bar phase: the next tick sounds where the old
 * grid had it, with the same index, so beat 3 stays beat 3 and the bar numbers that
 * Dart schedules launches by still fall on downbeats. Only a phase reset or a new
 * meter or latency starts a new bar, numbered [nextBar].
 */
internal fun rebaseGrid(
    active: NativeMetronomeConfig,
    epochFrame: Long,
    gridStartTick: Long,
    next: NativeMetronomeConfig,
    framesWritten: Long,
    nextBar: Int,
    sampleRate: Int
): GridAnchor {
    val oldInterval = active.intervalMicros.toDouble()
    val nextTick = firstTickAtOrAfter(framesWritten, gridStartTick, oldInterval, sampleRate, epochFrame)
    val newInterval = next.intervalMicros.toDouble()
    val keepPhase = !next.resetPhase &&
        next.ticksPerBar == active.ticksPerBar &&
        next.latencyOffsetFrames == active.latencyOffsetFrames
    if (keepPhase) {
        val nextTickFrame = absoluteTickFrame(nextTick, oldInterval, sampleRate, epochFrame)
        return GridAnchor(
            epochFrame = nextTickFrame - absoluteTickFrame(nextTick, newInterval, sampleRate, 0L),
            gridStartTick = nextTick,
            oldGridEndTick = nextTick,
            // The tick list index runs on from the grid, not from the UI's last tick.
            config = next.copy(initialTick = active.initialTick, resetPhase = false)
        )
    }
    val barTick = nextBar.toLong() * next.ticksPerBar
    return GridAnchor(
        epochFrame = framesWritten - next.latencyOffsetFrames -
            absoluteTickFrame(barTick, newInterval, sampleRate, 0L),
        gridStartTick = barTick,
        oldGridEndTick = nextTick,
        config = next.copy(resetPhase = false)
    )
}
