package com.flowgroove.app

import java.io.File
import kotlin.math.abs
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Plays the examples of test/fixtures/click_contract.json, which the Dart engines play
 * too (test/contract/click_contract_test.dart), and listens to the samples.
 */
class ClickContractTest {
    private val data = JSONObject(
        File(requireNotNull(System.getProperty("user.dir")) + "/../../test/fixtures/click_contract.json").readText()
    )
    private val sounds = data.getJSONObject("sounds")
    private val rate = 48_000
    private val chunk = 256
    private val tolerance = data.getDouble("toleranceMs")

    private inline fun <reified T> items(array: JSONArray) = List(array.length()) { array.get(it) as T }

    /** The arguments Dart sends for this setup (MetronomePlaybackConfig.toPlatformMap). */
    private fun args(vararg setups: JSONObject): Map<String, Any?> {
        val s = JSONObject(data.getJSONObject("defaults").toString())
        for (setup in setups) for (key in setup.keys()) s.put(key, setup.get(key))
        val beats = s.getInt("beats")
        val perBeat = s.getInt("perBeat")
        val pattern = s.getJSONArray("pattern")
        val bpm = s.optDouble("exactBpm", s.getDouble("bpm"))
        return mapOf(
            "initialTick" to -1,
            "bpm" to bpm,
            "ticksPerBar" to beats * perBeat,
            "intervalMicros" to Math.round(60_000_000 / bpm / perBeat),
            "waveType" to s.getString("sound"),
            "volume" to s.getDouble("volume"),
            "hapticsEnabled" to true,
            "countInBars" to s.getInt("countInBars"),
            "ticks" to List(beats * perBeat) { i ->
                val mode = pattern.optJSONArray(i / perBeat)?.optString(i % perBeat) ?: "normal"
                val sound = if (mode == "accent") "accent" else if (i % perBeat == 0) "main" else "part"
                mapOf(
                    "index" to i,
                    "shouldPlay" to (mode != "silent"),
                    "frequency" to sounds.getDouble(sound),
                    "gain" to if (sound == "part") sounds.getDouble("partGain") else 1.0
                )
            }
        )
    }

    private fun config(vararg setups: JSONObject) = NativeMetronomeConfig.from(args(*setups))

    /** Plays a timeline chunk by chunk and keeps what it gave. */
    private inner class Player(val timeline: ClickTimeline) {
        var frame = 0L
        val ticks = mutableListOf<HeardTick>()
        private val sound = mutableListOf<DoubleArray>()

        fun until(ms: Double) {
            while (frame < ms * rate / 1000) {
                val out = DoubleArray(chunk)
                timeline.mix(out, frame)
                sound.add(out)
                frame += chunk
                while (timeline.ticks.isNotEmpty()) ticks.add(timeline.ticks.removeFirst())
            }
        }

        private fun sample(at: Long) = sound[(at / chunk).toInt()][(at % chunk).toInt()]

        /** Where sound begins after at least 5 ms of silence. */
        val onsets: List<Long>
            get() {
                val found = mutableListOf<Long>()
                var quiet = rate / 200
                for (at in 0 until frame) {
                    if (abs(sample(at)) < 1e-9) quiet++ else {
                        // The first sample of a click is 0.
                        if (quiet >= rate / 200) found.add(at - 1)
                        quiet = 0
                    }
                }
                return found
            }

        /** That the click at [start] has the pitch and loudness of [name]. */
        fun checkSound(context: String, start: Long, name: String, volume: Double) {
            val want = DoubleArray(400)
            val gain = if (name == "part") sounds.getDouble("partGain") else 1.0
            ClickRenderer(rate).mixVoice(want, 0, sounds.getDouble(name), volume * gain, "sine")
            for (i in want.indices) assertEquals("$context, sample $i", want[i], sample(start + i), 1e-6)
        }
    }

    private fun ms(frame: Long) = frame * 1000.0 / rate

    /** [from] is when the first click of [want] sounded, in ms. */
    private fun check(name: String, player: Player, onsets: List<Long>, from: Double, want: JSONArray, volume: Double) {
        assertEquals("$name: clicks at ${onsets.map(::ms)}", want.length(), onsets.size)
        for (i in onsets.indices) {
            val click = want.getJSONArray(i)
            val context = "$name, click $i"
            assertEquals(context, click.getDouble(0), ms(onsets[i]) - from, tolerance)
            player.checkSound(context, onsets[i], click.getString(1), volume)
            val tick = player.ticks.single { abs(it.frame - onsets[i]) <= 1 }
            assertEquals("$context counts in", click.optBoolean(2), tick.isCountIn)
        }
    }

    private fun last(clicks: JSONArray) = clicks.getJSONArray(clicks.length() - 1).getDouble(0)

    @Test
    fun everyExample() {
        for (c in items<JSONObject>(data.getJSONArray("cases"))) {
            val name = c.getString("name")
            val setup = c.getJSONObject("setup")
            val first = config(setup)
            val player = Player(ClickTimeline(first, rate))
            val clicks = c.getJSONArray("clicks")
            val change = c.optJSONObject("change")
            if (change == null) {
                player.until(last(clicks) + 20)
                check(name, player, player.onsets, 0.0, clicks, first.volume.toDouble())
                continue
            }
            val at = change.getDouble("atMs")
            player.until(at)
            check("$name, before", player, player.onsets, 0.0, clicks, first.volume.toDouble())
            val changedAt = player.frame
            val reset = change.optBoolean("resetPhase")
            // Dart sends the place it saw last.
            val next = NativeMetronomeConfig.from(
                args(setup, change.getJSONObject("setup")) +
                    mapOf("initialTick" to if (reset) -1 else player.ticks.last().index, "resetPhase" to reset)
            )
            player.timeline.change(next, player.frame)
            val window = change.getJSONArray("next")
            val after = change.getJSONArray("clicks")
            player.until(window.getDouble(1) + last(after) + 20)
            val heard = player.onsets.filter { it >= changedAt - 1 }.take(after.length())
            val start = ms(heard.first())
            assertTrue(
                "$name: next click at $start",
                start >= window.getDouble(0) - tolerance && start <= window.getDouble(1) + chunk * 1000.0 / rate
            )
            check("$name, after", player, heard, start, after, next.volume.toDouble())
        }
    }

    @Test
    fun silentTicksAreReportedToo() {
        val report = data.getJSONObject("report")
        val player = Player(ClickTimeline(config(report.getJSONObject("setup")), rate))
        player.until(2_700.0)
        val want = (items<JSONArray>(report.getJSONArray("heard")) + items<JSONArray>(report.getJSONArray("silent")))
            .sortedBy { it.getInt(0) }
        assertEquals(want.map { it.getInt(1) }, player.ticks.map { it.index })
        for ((tick, example) in player.ticks.zip(want)) {
            assertEquals(example.getDouble(0), ms(tick.frame), tolerance)
        }
        // A silent tick moves the light, not the phone.
        assertEquals(listOf(true, false, true, true, false, true), player.ticks.map { it.vibrate })
    }

    @Test
    fun joinsASharedGridAtTheNextTick() {
        val example = data.getJSONObject("grid")
        val setup = example.getJSONObject("setup")
        val startedMsAgo = example.getLong("startedMsAgo")
        val shared = SharedGrid(5_000 - startedMsAgo, -startedMsAgo * 1_000_000, 500_000.0)
        val grid = config(setup).copy(grid = shared)
        val player = Player(ClickTimeline(grid, rate))
        // The first frame is heard at once.
        player.timeline.read(FrameClock(0, 0), 0)
        val clicks = example.getJSONArray("clicksFromStart")
        player.until(last(clicks) + 20)
        check("grid", player, player.onsets, 0.0, clicks, grid.volume.toDouble())

        // It waits in silence until it knows when it is heard, then takes the next tick.
        val late = Player(ClickTimeline(grid, rate))
        late.until(400.0)
        assertTrue(late.timeline.waiting && late.onsets.isEmpty())
        late.timeline.read(FrameClock(0, 0), late.frame)
        late.until(last(clicks) + 20)
        assertEquals(listOf(870.0, 1370.0), late.onsets.map { Math.round(ms(it)).toDouble() })
        assertEquals(listOf(0, 1), late.ticks.map { it.index })
    }

    @Test
    fun theOutputDelayMovesTheClickNotTheReport() {
        val example = data.getJSONObject("delay")
        val delay = example.getInt("outputDelayMs")
        val want = example.getDouble("clickBeforeReportMs")
        val args = args(example.getJSONObject("setup"))
        val delayed = NativeMetronomeConfig.from(args + mapOf("outputDelayMs" to delay), rate)

        // On its own beat the first click is whole and at once, its report comes later.
        val player = Player(ClickTimeline(delayed, rate))
        player.until(1_200.0)
        assertEquals(listOf(0L, 500L, 1000L), player.onsets.map { Math.round(ms(it)) })
        player.checkSound("first click", player.onsets.first(), "main", delayed.volume.toDouble())
        val reports = player.onsets.map { onset ->
            (onset until onset + rate).first { player.timeline.heard(it) >= onset } - onset
        }
        for (late in reports) assertEquals(want, ms(late), tolerance)

        // Another delay while it plays leaves no gap and starts no new bar.
        player.timeline.change(delayed.copy(initialTick = 2, latencyOffsetFrames = 0), player.frame)
        player.until(2_700.0)
        assertEquals(
            listOf(0L, 500L, 1000L, 1500L, 2000L, 2500L), player.onsets.map { Math.round(ms(it)) }
        )
        assertEquals(listOf(0, 1, 2, 3, 0, 1), player.ticks.map { it.index })

        // On a shared beat the click leaves early and is heard on the beat.
        val shared = data.getJSONObject("grid")
        val ago = shared.getLong("startedMsAgo")
        val grid = SharedGrid(5_000 - ago, -ago * 1_000_000, 500_000.0)
        val joined = Player(ClickTimeline(delayed.copy(grid = grid), rate))
        joined.timeline.read(FrameClock(0, 0), 0)
        joined.until(800.0)
        assertEquals(listOf(370.0 - want, 870.0 - want), joined.onsets.map { Math.round(ms(it)).toDouble() })
        // A new delay moves it on the beat it follows.
        joined.timeline.change(delayed.copy(grid = grid, latencyOffsetFrames = 0), joined.frame)
        joined.until(1_900.0)
        assertEquals(listOf(1370L, 1870L), joined.onsets.drop(2).map { Math.round(ms(it)) })
    }

    @Test
    fun theCountInIsTheFirstBarsOfTheSharedGrid() {
        val config = config(JSONObject("""{"beats": 2, "countInBars": 2}"""))
        // 1.2 s old: in the second of two count-in bars of 1 s.
        val player = Player(ClickTimeline(config.copy(grid = SharedGrid(0, -1_200_000_000, 500_000.0)), rate))
        player.timeline.read(FrameClock(0, 0), 0)
        player.until(1_400.0)
        assertEquals(listOf(1 to true, 0 to false, 1 to false), player.ticks.map { it.index to it.isCountIn })
        assertEquals(listOf(2 to 800L), player.timeline.bars.map { it.second to Math.round(ms(it.first)) })
    }
}
