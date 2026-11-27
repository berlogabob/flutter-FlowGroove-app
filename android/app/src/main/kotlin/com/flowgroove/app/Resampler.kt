package com.flowgroove.app

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Audio from one sample rate to another, a piece at a time, interleaved
 * 16-bit in and out.
 *
 * Nothing is delayed: output sample n is the input at time n / [toRate], so a
 * song stays on its own time. And nothing folds back: everything up to
 * 20 kHz (or 0.45 of the lower rate) passes at its own level, and what a
 * lower rate cannot hold, or would echo when coming up from one, is 70 dB
 * down. Taking every n-th sample does neither.
 */
class Resampler(private val fromRate: Int, private val toRate: Int, private val channels: Int) {
    private val same = fromRate == toRate

    // Output n sits at input position n * down / up.
    private val up: Int
    private val down: Int

    // Input samples either side of that position that make one output sample.
    private val half: Int

    // One row of weights for each place between two input samples.
    private val taps: Array<FloatArray>

    // The input still needed, interleaved; `first` is the input frame it starts at.
    private var held = ShortArray(0)
    private var first = 0L
    private var received = 0L
    private var produced = 0L

    init {
        require(fromRate > 0 && toRate > 0 && channels > 0) { "bad rate or channels" }
        var (a, b) = fromRate to toRate
        while (b != 0) a = b.also { b = a % b }
        up = toRate / a
        down = fromRate / a
        // Every rate a file comes at has a few hundred places at most.
        require(same || up <= 4096) { "no table for $fromRate to $toRate Hz" }

        val low = min(fromRate, toRate).toDouble()
        val pass = min(20_000.0, 0.45 * low)
        // A Kaiser-windowed sinc: 70 dB down from `low - pass` on.
        val attenuation = 70.0
        val beta = 0.1102 * (attenuation - 8.7)
        val width = 2 * PI * (low - 2 * pass) / fromRate
        half = if (same) 0 else ceil(((attenuation - 8) / (2.285 * width) + 1) / 2).toInt()
        val cutoff = low / fromRate
        taps = Array(if (same) 0 else up) { phase ->
            val row = DoubleArray(2 * half) { i ->
                val t = (i - half + 1) - phase.toDouble() / up
                val x = PI * cutoff * t
                val sinc = if (abs(x) < 1e-12) 1.0 else sin(x) / x
                val u = t / half
                sinc * if (abs(u) >= 1) 0.0 else bessel(beta * sqrt(1 - u * u)) / bessel(beta)
            }
            // A steady level comes out as it went in.
            val sum = row.sum()
            FloatArray(row.size) { (row[it] / sum).toFloat() }
        }
    }

    /** More input; what can be made of the input so far. */
    fun feed(input: ShortArray): ShortArray = process(input, end = false)

    /** The rest, once the input has ended. */
    fun flush(): ShortArray = process(ShortArray(0), end = true)

    private fun process(input: ShortArray, end: Boolean): ShortArray {
        if (same) return input
        if (input.isNotEmpty()) {
            held += input
            received += input.size / channels
        }
        // Outputs whose input is all here; at the end, silence stands in for
        // what would come after the last sample.
        val reach = if (end) received else received - half
        val until = if (reach <= 0) 0L else (reach * up + down - 1) / down
        if (until <= produced) return ShortArray(0)

        val out = ShortArray(((until - produced) * channels).toInt())
        var at = 0
        for (n in produced until until) {
            val position = n * down
            val centre = position / up
            val row = taps[(position % up).toInt()]
            val start = centre - half + 1
            for (channel in 0 until channels) {
                var sum = 0f
                for (i in row.indices) {
                    val frame = start + i
                    if (frame < 0 || frame >= received) continue
                    sum += row[i] * held[((frame - first) * channels + channel).toInt()]
                }
                out[at++] = sum.roundToInt().coerceIn(-32768, 32767).toShort()
            }
        }
        produced = until

        // Let go of the input no later output reaches back to.
        val keep = maxOf(first, minOf(received, produced * down / up - half + 1))
        if (keep > first) {
            held = held.copyOfRange(((keep - first) * channels).toInt(), held.size)
            first = keep
        }
        return out
    }

    /** The modified Bessel function of the first kind, order 0. */
    private fun bessel(x: Double): Double {
        var sum = 1.0
        var term = 1.0
        var k = 1
        while (term > sum * 1e-12) {
            term *= (x / (2 * k)) * (x / (2 * k))
            sum += term
            k++
        }
        return sum
    }
}
