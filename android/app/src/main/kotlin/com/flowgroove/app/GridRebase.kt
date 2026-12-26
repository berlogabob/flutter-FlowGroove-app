package com.flowgroove.app

import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.min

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
 * meter starts a new bar, numbered [nextBar].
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
    val keepPhase = !next.resetPhase && next.ticksPerBar == active.ticksPerBar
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
        epochFrame = framesWritten -
            absoluteTickFrame(barTick, newInterval, sampleRate, 0L, nextBars, next.ticksPerBar),
        gridStartTick = barTick,
        oldGridEndTick = nextTick,
        config = next.copy(initialTick = -1, resetPhase = false)
    )
}

/** A tick on its way to the speaker; its report waits until [frame] is heard. */
internal data class HeardTick(val frame: Long, val index: Int, val isCountIn: Boolean, val vibrate: Boolean)

/**
 * Which click sounds on which frame: the running grid, its changes, and the shared beat
 * it follows. Frames count from the start of the session. Used by one thread.
 */
internal class ClickTimeline(
    initial: NativeMetronomeConfig,
    private val sampleRate: Int,
    /** The song bars the click follows while the loaded stems play ([BackingMixer.clickBars]). */
    private val songBars: (NativeMetronomeConfig) -> SongBars? = { null }
) {
    private inner class Grid(
        val config: NativeMetronomeConfig,
        val epochFrame: Long,
        /** Earlier ticks belong to a grid that was replaced. */
        val startTick: Long,
        val bars: SongBars?,
        val intervalMicros: Double = config.intervalMicros.toDouble()
    ) {
        fun frameOf(tick: Long) =
            absoluteTickFrame(tick, intervalMicros, sampleRate, epochFrame, bars, config.ticksPerBar)

        fun firstTick(frame: Long) = firstTickAtOrAfter(
            frame, startTick, intervalMicros, sampleRate, epochFrame, bars, config.ticksPerBar
        )
    }

    private val renderer = ClickRenderer(sampleRate)
    private val lock = GridLock(sampleRate)
    private var clock: FrameClock? = null
    private var grid = Grid(initial, 0L, 0L, songBars(initial))

    // The replaced grid, until the tails of its last ticks have rung out.
    private var tail: Grid? = null
    private var tailEndTick = 0L
    private var nextBar = 0

    // Taking over in the middle of a bar does not count in again.
    private var countInBars = if (initial.initialTick < 0) initial.countInBars else 0

    val config get() = grid.config
    val epochFrame get() = grid.epochFrame

    /** True until it knows where the shared beat is. Until then nothing sounds. */
    var waiting = initial.grid != null
        private set

    /** The frame the listener hears while the phone says that it plays [head]. */
    fun heard(head: Long): Long = head - config.latencyOffsetFrames

    val ticks = ArrayDeque<HeardTick>()
    val bars = ArrayDeque<Pair<Long, Int>>()

    /** Goes on with [next]; [frame] is the first one that is not written yet. */
    fun change(next: NativeMetronomeConfig, frame: Long) {
        if (next.resetPhase) countInBars = 0
        val old = config
        val shared = next.grid
        when {
            shared != null && (
                waiting || next.resetPhase || old.grid?.startMs != shared.startMs ||
                    old.grid.intervalMicros != shared.intervalMicros || old.ticksPerBar != next.ticksPerBar ||
                    old.latencyOffsetFrames != next.latencyOffsetFrames
                ) -> join(next, frame)
            waiting -> {
                waiting = false
                grid = Grid(
                    next.copy(initialTick = -1, resetPhase = false),
                    frame, 0L, songBars(next)
                )
            }
            // Haptics, volume or wave only: keep the grid and its accent phase.
            old.sameGrid(next) -> grid = Grid(
                next.copy(initialTick = old.initialTick), epochFrame, grid.startTick, grid.bars
            )
            else -> rebase(next, frame)
        }
    }

    /** Stems loaded or cleared while the click runs: follow the bars they bring. */
    fun followSongBars(frame: Long) {
        if (!waiting && songBars(config) !== grid.bars) rebase(config, frame)
    }

    /** Takes in a new reading of when a frame is heard. */
    fun read(clock: FrameClock, frame: Long) {
        this.clock = clock
        val shared = config.grid ?: return
        if (waiting) return join(config, frame)
        val tick = grid.firstTick(frame)
        val late = grid.frameOf(tick) - sharedGrid(config, shared, clock, grid.bars).frameOf(tick)
        if (!lock.read(late)) join(config, frame)
    }

    /**
     * Moves the next bar line onto the shared beat when the click has left it. Returns by
     * how many frames, for those who count bars by [epochFrame].
     */
    fun correct(frame: Long): Long {
        if (lock.correction == 0L) return 0L
        val tick = grid.firstTick(frame)
        if (tick % config.ticksPerBar != 0L) return 0L
        val by = maxOf(lock.correction, frame - grid.frameOf(tick))
        replace(Grid(config, epochFrame + by, tick, grid.bars), tick)
        lock.reset()
        return by
    }

    /** Adds the clicks of the frames from [chunkStart] to [out] and queues their reports. */
    fun mix(out: DoubleArray, chunkStart: Long) {
        if (waiting) return
        val chunkEnd = chunkStart + out.size
        tail?.let {
            if (it.frameOf(tailEndTick - 1) + renderer.voiceLen <= chunkStart) {
                tail = null
            } else {
                mixTicks(out, it, tailEndTick - 1, chunkStart, report = false)
            }
        }
        val lastTick = if (grid.bars == null) {
            floor((chunkEnd - epochFrame) / (grid.intervalMicros * sampleRate / 1_000_000.0)).toLong()
        } else {
            grid.firstTick(chunkEnd)
        }
        mixTicks(out, grid, lastTick, chunkStart, report = true)
        while (true) {
            val barFrame = grid.frameOf(nextBar.toLong() * config.ticksPerBar)
            if (barFrame >= chunkEnd) break
            if (barFrame >= chunkStart) bars.addLast(barFrame to nextBar)
            nextBar++
        }
    }

    private fun sharedGrid(config: NativeMetronomeConfig, shared: SharedGrid, clock: FrameClock, bars: SongBars?) =
        Grid(
            config, clock.startOf(shared, sampleRate) - config.latencyOffsetFrames, 0L, bars,
            shared.intervalMicros
        )

    /** Goes on at the tick of the shared beat nearest to the click that was due next. */
    private fun join(next: NativeMetronomeConfig, frame: Long) {
        val joined = next.copy(initialTick = -1, resetPhase = false)
        val songBars = songBars(joined)
        val clock = clock
        if (clock == null) {
            waiting = true
            grid = Grid(joined, 0L, 0L, songBars)
            return
        }
        val shared = sharedGrid(joined, joined.grid!!, clock, songBars)
        val due = if (waiting || next.resetPhase) {
            frame
        } else {
            min(
                grid.frameOf(grid.firstTick(frame)),
                frame + (shared.intervalMicros * sampleRate / 1_000_000.0).toLong()
            )
        }
        var tick = shared.firstTick(due)
        if (tick > 0) {
            val before = shared.frameOf(tick - 1)
            if (before >= frame && due - before < shared.frameOf(tick) - due) tick--
        }
        val steady = Grid(joined, 0L, tick, songBars)
        val moved = Grid(joined, shared.frameOf(tick) - steady.frameOf(tick), tick, songBars)
        if (waiting) grid = moved else replace(moved, grid.firstTick(frame))
        waiting = false
        lock.reset()
        nextBar = ((tick + joined.ticksPerBar - 1) / joined.ticksPerBar).toInt()
    }

    private fun rebase(next: NativeMetronomeConfig, frame: Long) {
        val songBars = songBars(next)
        val anchor = rebaseGrid(
            config, epochFrame, grid.startTick, next, frame, nextBar, sampleRate, grid.bars, songBars
        )
        replace(Grid(anchor.config, anchor.epochFrame, anchor.gridStartTick, songBars), anchor.oldGridEndTick)
    }

    /** [endTick]: the ticks of the old grid before it have started; their tails still ring out. */
    private fun replace(next: Grid, endTick: Long) {
        tail = grid
        tailEndTick = endTick
        grid = next
    }

    /**
     * Mixes the ticks of [grid] up to [toTick] that sound in this chunk, tails of earlier
     * onsets included.
     */
    private fun mixTicks(out: DoubleArray, grid: Grid, toTick: Long, chunkStart: Long, report: Boolean) {
        val config = grid.config
        if (config.ticks.isEmpty()) return
        val chunkEnd = chunkStart + out.size
        val size = config.ticks.size
        var j = if (grid.bars == null) {
            floor(
                (chunkStart - grid.epochFrame - renderer.voiceLen) /
                    (grid.intervalMicros * sampleRate / 1_000_000.0)
            ).toLong().coerceAtLeast(grid.startTick)
        } else {
            grid.firstTick(chunkStart - renderer.voiceLen)
        }
        while (j <= toTick) {
            val tickFrame = grid.frameOf(j)
            if (tickFrame + renderer.voiceLen > chunkStart && tickFrame < chunkEnd) {
                val tick = config.ticks[((config.initialTick + 1 + j).mod(size.toLong())).toInt()]
                if (tick.shouldPlay) {
                    renderer.mixVoice(
                        out,
                        (tickFrame - chunkStart).toInt(),
                        tick.frequency,
                        (config.volume.toDouble() * tick.gain).coerceIn(0.0, 1.0),
                        config.waveType
                    )
                }
                // Only for the chunk it starts in. Silent ticks move the light on screen too.
                if (report && tickFrame >= chunkStart) {
                    ticks.addLast(
                        HeardTick(
                            tickFrame, tick.index,
                            isCountIn = j < countInBars.toLong() * config.ticksPerBar,
                            vibrate = config.hapticsEnabled && tick.shouldPlay
                        )
                    )
                }
            }
            j++
        }
    }
}
