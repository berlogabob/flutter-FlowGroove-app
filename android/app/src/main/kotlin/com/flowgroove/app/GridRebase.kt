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

/**
 * First tick at or after [frame] on a grid, never before [fromTick]. With [bars] the
 * grid follows a song's own bars ([absoluteTickFrame]), which can stand a beat or more
 * off the steady grid, so the search walks back as well as on.
 */
internal fun firstTickAtOrAfter(
    frame: Long,
    fromTick: Long,
    intervalMicros: Double,
    sampleRate: Int,
    epochFrame: Long,
    bars: SongBars? = null,
    ticksPerBar: Int = 1
): Long {
    fun at(tick: Long) = absoluteTickFrame(tick, intervalMicros, sampleRate, epochFrame, bars, ticksPerBar)
    val intervalFrames = intervalMicros * sampleRate / 1_000_000.0
    var tick = maxOf(fromTick, ceil((frame - epochFrame) / intervalFrames).toLong() - 2)
    while (bars != null && tick > fromTick && at(tick - 1) >= frame) tick--
    while (at(tick) < frame) tick++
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
    sampleRate: Int,
    /** The song bars [active]'s ticks follow, and the ones [next]'s will ([absoluteTickFrame]). */
    activeBars: SongBars? = null,
    nextBars: SongBars? = null
): GridAnchor {
    val oldInterval = active.intervalMicros.toDouble()
    val nextTick = firstTickAtOrAfter(
        framesWritten, gridStartTick, oldInterval, sampleRate, epochFrame, activeBars, active.ticksPerBar
    )
    val newInterval = next.intervalMicros.toDouble()
    val keepPhase = !next.resetPhase &&
        next.ticksPerBar == active.ticksPerBar &&
        next.latencyOffsetFrames == active.latencyOffsetFrames
    if (keepPhase) {
        val nextTickFrame = absoluteTickFrame(
            nextTick, oldInterval, sampleRate, epochFrame, activeBars, active.ticksPerBar
        )
        return GridAnchor(
            epochFrame = nextTickFrame -
                absoluteTickFrame(nextTick, newInterval, sampleRate, 0L, nextBars, next.ticksPerBar),
            gridStartTick = nextTick,
            oldGridEndTick = nextTick,
            // The tick list index runs on from the grid, not from the UI's last tick.
            config = next.copy(initialTick = active.initialTick, resetPhase = false)
        )
    }
    val barTick = nextBar.toLong() * next.ticksPerBar
    return GridAnchor(
        epochFrame = framesWritten - next.latencyOffsetFrames -
            absoluteTickFrame(barTick, newInterval, sampleRate, 0L, nextBars, next.ticksPerBar),
        gridStartTick = barTick,
        oldGridEndTick = nextTick,
        config = next.copy(resetPhase = false)
    )
}
