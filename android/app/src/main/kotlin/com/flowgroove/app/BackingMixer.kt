package com.flowgroove.app

import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min

/**
 * A recorded song's own bars, for a song that holds no one tempo: bar `i` starts
 * [starts]`[i]` seconds after bar 0 (`starts[0]` is 0). Bars before the first and
 * after the last are as long as the one next to them, as in Dart's `AudioGrid.bars`.
 */
class SongBars(private val starts: DoubleArray) {
    init {
        require(starts.size >= 2 && starts.all { it.isFinite() }) { "A bar map needs two bars" }
        for (i in 1 until starts.size) require(starts[i] > starts[i - 1]) { "Bars must rise" }
    }

    /** Seconds after bar 0 where [bar] starts; a fraction is a place inside it. */
    fun seconds(bar: Double): Double {
        val i = floor(bar).toLong().coerceIn(0L, starts.size - 2L).toInt()
        return starts[i] + (bar - i) * (starts[i + 1] - starts[i])
    }
}

/**
 * Frame of absolute tick [index] on the engine grid; click and backing both use this.
 * With [bars] the ticks follow the song's own bars, [ticksPerBar] to a bar, evenly
 * inside each; without, they are [intervalMicros] apart.
 */
fun absoluteTickFrame(
    index: Long,
    intervalMicros: Double,
    sampleRate: Int,
    epochFrame: Long,
    bars: SongBars? = null,
    ticksPerBar: Int = 1
): Long = if (bars == null) {
    epochFrame + Math.round(index * (intervalMicros * sampleRate / 1_000_000.0))
} else {
    epochFrame + Math.round(bars.seconds(index.toDouble() / ticksPerBar) * sampleRate)
}

/** Uses the same absolute tick grid as MetronomeEngine, without accumulating drift. */
fun barStartFrame(
    bar: Int,
    ticksPerBar: Int,
    intervalMicros: Double,
    sampleRate: Int,
    epochFrame: Long,
    bars: SongBars? = null
): Long = absoluteTickFrame(bar.toLong() * ticksPerBar, intervalMicros, sampleRate, epochFrame, bars, ticksPerBar)

/** Additive backing playback on the engine's absolute frame grid. */
class BackingMixer(val sampleRate: Int) {
    init {
        require(sampleRate > 0) { "Invalid sampleRate" }
    }

    var onState: ((token: String, state: String, transportBar: Int) -> Unit)? = null

    /** Set before a stopped callback; `epoch` means the engine grid changed. */
    var stopReason: String? = null
        private set

    private var stems: Map<String, ShortArray> = emptyMap()
    private var channels: Map<String, Int> = emptyMap()
    private val gains = mutableMapOf<String, Gain>()
    private val commands = mutableListOf<Command>()
    private var playing: Command? = null
    private var renderBpm = 0.0
    private var renderInterval = 0.0
    private var renderTicks = 0
    private var songBars: SongBars? = null
    private var epoch: Long? = null
    private var interval: Double? = null
    private var nextFrame: Long? = null

    fun load(
        stems: Map<String, ShortArray>,
        renderBpm: Double,
        ticksPerBar: Int,
        intervalMicros: Double,
        channels: Map<String, Int> = emptyMap(),
        barStarts: DoubleArray? = null
    ) {
        require(stems.all { (key, pcm) -> (channels[key] ?: 1) in 1..2 && pcm.size % (channels[key] ?: 1) == 0 })
        validateGrid(ticksPerBar, intervalMicros)
        require(renderBpm.isFinite() && renderBpm > 0) { "Invalid renderBpm" }
        val bars = barStarts?.let { SongBars(it) }
        // Nothing is refused from here on: a refused load leaves the old one whole.
        this.channels = channels.toMap()
        this.stems = stems.toMap()
        gains.clear()
        stems.keys.forEach { gains[it] = Gain() }
        this.renderBpm = renderBpm
        renderTicks = ticksPerBar
        renderInterval = intervalMicros
        songBars = bars
        commands.clear()
        playing = null
        epoch = null
        interval = null
        nextFrame = null
        stopReason = null
    }

    /**
     * The loaded song's own bars, when the engine runs the grid the stems were
     * rendered on ([audible]): the click then follows them. Null otherwise.
     */
    fun clickBars(engineBpm: Double, intervalMicros: Double): SongBars? =
        songBars?.takeIf { audible(engineBpm, intervalMicros) }

    private fun audible(engineBpm: Double, intervalMicros: Double) =
        kotlin.math.abs(renderBpm - engineBpm) < 0.001 && renderInterval == intervalMicros

    // Commands sharing a bar take effect in submission order.
    fun command(token: String, kind: String, fromBar: Int, bars: Int, loop: Boolean, atBar: Int) {
        require(kind == "launch" || kind == "stop") { "Invalid command kind" }
        require(atBar >= 0 && (kind != "launch" || (fromBar >= 0 && bars > 0))) {
            "Invalid backing bar range"
        }
        val command = Command(token, kind, fromBar, bars, loop, atBar)
        val index = commands.indexOfFirst { it.atBar > atBar }
        commands.add(if (index < 0) commands.size else index, command)
        onState?.invoke(token, "queued", atBar)
    }

    fun cancel(token: String) { commands.removeAll { it.token == token } }

    /**
     * Ends an engine session: drops queued commands and the playing one, keeps the
     * stems and gains. A stop the render thread never got to mix, or the old playing
     * pad, would otherwise act on the next session, whose bars start again at 0.
     */
    fun endSession() {
        commands.clear()
        playing = null
        epoch = null
        interval = null
        nextFrame = null
    }

    /** The engine moved its bars a little to stay on a shared beat; the pads go on. */
    fun moveEpoch(frames: Long) {
        epoch = epoch?.plus(frames)
    }

    fun setGain(stem: String, gain: Double) {
        val envelope = requireNotNull(gains[stem]) { "Unknown stem: $stem" }
        require(gain.isFinite()) { "Invalid gain" }
        envelope.target = gain
        envelope.remaining = max(1L, Math.round(sampleRate * 0.005))
    }

    fun mix(
        out: DoubleArray,
        chunkStart: Long,
        engineBpm: Double,
        epochFrame: Long,
        ticksPerBar: Int,
        intervalMicros: Double,
        right: DoubleArray? = null
    ) {
        require(right == null || right.size == out.size)
        validateGrid(ticksPerBar, intervalMicros)
        val audible = audible(engineBpm, intervalMicros)
        // Engine bars and song bars are the same bars: the click follows the song's.
        val bars = if (audible) songBars else null
        fun start(bar: Int) = barStartFrame(bar, ticksPerBar, intervalMicros, sampleRate, epochFrame, bars)
        fun barAt(frame: Long): Int {
            var bar = floor(
                (frame - epochFrame) / (ticksPerBar * (intervalMicros * sampleRate / 1_000_000.0))
            ).toInt()
            while (start(bar) > frame) bar--
            while (start(bar + 1) <= frame) bar++
            return bar
        }

        if (epoch != null && (epoch != epochFrame || interval != intervalMicros)) {
            val cancelled = listOfNotNull(playing) + commands
            playing = null
            commands.clear()
            for (command in cancelled) stopped(command.token, barAt(chunkStart), "epoch")
        }
        epoch = epochFrame
        interval = intervalMicros
        val skipped = max(0L, chunkStart - (nextFrame ?: chunkStart))
        gains.values.forEach { it.advance(skipped) }
        var offset = 0
        while (offset < out.size) {
            val frame = chunkStart + offset
            val bar = barAt(frame)
            advance(bar)
            val count = min((out.size - offset).toLong(), start(bar + 1) - frame).toInt()
            val active = playing
            // Never before its own bar: a negative elapsed would index the stem backwards.
            if (audible && active != null && bar >= active.atBar) {
                val elapsed = bar - active.atBar
                val songBar = active.fromBar + if (active.loop) elapsed % active.bars else elapsed
                fun songStart(b: Int) = barStartFrame(b, renderTicks, renderInterval, sampleRate, 0L, bars)
                val sourceStart = songStart(songBar)
                val sourceEnd = songStart(songBar + 1)
                val source = sourceStart + frame - start(bar)
                for ((stem, pcm) in stems) {
                    val gain = gains.getValue(stem)
                    val channelCount = channels[stem] ?: 1
                    for (i in 0 until count) {
                        val sample = source + i
                        if (sample >= sourceStart && sample < sourceEnd && sample < pcm.size / channelCount) {
                            val index = sample.toInt() * channelCount
                            val scale = gain.at(i.toLong()) / 32768.0
                            out[offset + i] += pcm[index] * scale
                            if (right != null) right[offset + i] += pcm[index + channelCount - 1] * scale
                        }
                    }
                }
            }
            gains.values.forEach { it.advance(count.toLong()) }
            offset += count
        }
        nextFrame = chunkStart + out.size
    }

    private fun advance(bar: Int) {
        while (commands.isNotEmpty() && commands.first().atBar <= bar) {
            val command = commands.removeAt(0)
            finish(command.atBar)
            if (command.kind == "stop") {
                playing = null
                stopped(command.token, command.atBar, "command")
            } else {
                playing = command
                stopReason = null
                onState?.invoke(command.token, "playing", command.atBar)
            }
        }
        finish(bar)
    }

    private fun finish(bar: Int) {
        val active = playing
        if (active != null && !active.loop && bar >= active.atBar + active.bars) {
            playing = null
            stopped(active.token, active.atBar + active.bars, "ended")
        }
    }

    private fun stopped(token: String, bar: Int, reason: String) {
        stopReason = reason
        onState?.invoke(token, "stopped", bar)
    }

    private fun validateGrid(ticks: Int, interval: Double) {
        require(ticks > 0 && interval.isFinite() && interval > 0 &&
            ticks * (interval * sampleRate / 1_000_000.0) >= 1) { "Invalid backing grid" }
    }

    private data class Command(
        val token: String,
        val kind: String,
        val fromBar: Int,
        val bars: Int,
        val loop: Boolean,
        val atBar: Int
    )

    private class Gain {
        var value = 1.0
        var target = 1.0
        var remaining = 0L

        // The first frame retains the current gain; the target is reached at 5 ms.
        fun at(offset: Long): Double = if (remaining == 0L || offset >= remaining) target
            else value + (target - value) * offset / remaining

        fun advance(frames: Long) {
            value = at(frames)
            remaining = max(0L, remaining - frames)
        }
    }
}
