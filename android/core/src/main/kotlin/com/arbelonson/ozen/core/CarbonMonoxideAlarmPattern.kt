package com.arbelonson.ozen.core

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.log10
import kotlin.math.sin

/**
 * Hears a carbon monoxide alarm by its beat rather than by how it sounds:
 * the "temporal-four" signal, four short beeps (about a tenth of a second
 * each, a fifth of a second apart) and then a pause of about five seconds,
 * over and over, at the beeper's pitch (2-4.5 kHz, in practice 2.9-3.7 kHz).
 *
 * The sound classifier has no label for it and scores it as a beeper or a
 * kitchen timer, so no score can tell it from one. A narrow tone stays well
 * above broadband noise, and the beat is the alarm's own: a smoke alarm
 * beeps three times for half a second, a microwave beeps a few times once,
 * a countdown or a reversing truck beeps evenly without the long pause.
 *
 * It is the machinery of [SmokeAlarmPattern]'s beeper listener with the
 * timing of the four-beep signal: beeps of 0.06 to 0.22 s, 0.15 to 0.30 s
 * apart, a pause of at least 2.5 s after the fourth, two rounds 4.4 to 7 s
 * apart, and every other clear tone counts, so a chime in the pause or a
 * fifth beep is not four beeps and a pause. All eight beeps of the two rounds
 * must share a pitch, within 11% as a slow wobble leaves them. There is no
 * low 520 Hz listener: that alarm sounds the three-beep signal, not this one.
 *
 * Feed it 16 kHz mono audio as it arrives; an empty chunk is a break in
 * the sound and starts the count again. It answers true once it has heard
 * two rounds. A confirmed alarm can slow to one matching round a minute.
 */
class CarbonMonoxideAlarmPattern(private val history: History = History()) {
    private val window = DoubleArray(FRAME) { 0.5 - 0.5 * cos(2 * PI * it / FRAME) }
    private val cosines = DoubleArray(FRAME / 2) { cos(-2 * PI * it / FRAME) }
    private val sines = DoubleArray(FRAME / 2) { sin(-2 * PI * it / FRAME) }
    private val reversed = IntArray(FRAME) { Integer.reverse(it) ushr (Int.SIZE_BITS - FRAME_BITS) }
    private val real = DoubleArray(FRAME)
    private val imaginary = DoubleArray(FRAME)
    private val power = DoubleArray(FRAME / 2 + 1)
    private val context = DoubleArray(CONTEXT_LAST - CONTEXT_FIRST + 1)
    private val lowContext = DoubleArray(CONTEXT_FIRST - LOW_FIRST + 1)
    private val peaks = BooleanArray(BAND_LAST + 2)
    private val pending = FloatArray(FRAME)
    private var filled = 0
    private var frame = 0L
    private val levels = DoubleArray(LEVEL_FRAMES) { Double.NEGATIVE_INFINITY }
    private val beepRun = Run(MAXIMUM_BEEP_FRAMES, OTHER_SOUND_SECONDS, BAND_LAST + 2)
    private val toneRun = Run(0, OTHER_SOUND_SECONDS)
    private val lowRun = Run(0, LOW_SOUND_SECONDS)
    private val sounds = ArrayList<Sound>()
    private var confirmed: Confirmation? = null

    // Only the confirmed pitches and time cross a stream boundary. A cancelled
    // listener can still be finishing a chunk when its replacement starts.
    class History {
        @Volatile
        internal var latest: Confirmation? = null
            private set

        @Synchronized
        internal fun save(match: Confirmation) {
            if (match.lastStart > (latest?.lastStart ?: Double.NEGATIVE_INFINITY)) latest = match
        }
    }

    internal data class Confirmation(val beeps: List<Sound>, val lastStart: Double)

    internal class Sound(val start: Double, val end: Double, val pitches: IntArray) {
        val beep get() = pitches.isNotEmpty()
    }

    private class Run(capacity: Int, val shortest: Double, held: Int = 0) {
        var start = -1L
        var last = -1L
        val bins = IntArray(capacity)
        val framesWith = IntArray(held)
        val framesOn = IntArray(held)
        var count = 0

        fun extend(now: Long, bin: Int) {
            if (start < 0) start = now
            last = now
            if (count < bins.size) bins[count] = bin
            count++
        }

        fun clear() {
            start = -1
            last = -1
            count = 0
            framesWith.fill(0)
            framesOn.fill(0)
        }
    }

    fun add(chunk: FloatArray): Boolean = add(chunk, System.nanoTime() / 1e9)

    fun add(chunk: FloatArray, endingAt: Double): Boolean {
        if (chunk.isEmpty()) {
            reset()
            return false
        }
        if (frame == 0L && filled == 0) {
            // Translate the real start time to this stream's sample timeline.
            val origin = endingAt - chunk.size.toDouble() / RATE
            val match = history.latest
            if (match != null && origin - match.lastStart <= EXPIRY_SECONDS) {
                // A beep starting immediately needs the same overlapping window
                // as one after silence. Never reuse samples from before the gap.
                filled = FRAME - HOP
                pending.fill(0f, 0, filled)
                confirmed = match.copy(lastStart = match.lastStart - origin + filled.toDouble() / RATE)
            }
        }
        val previous = confirmed
        var heard = false
        for (sample in chunk) {
            pending[filled++] = sample
            if (filled == FRAME) {
                if (step()) heard = true
                pending.copyInto(pending, 0, HOP, FRAME)
                filled = FRAME - HOP
            }
        }
        val match = confirmed
        if (match != null && match !== previous) {
            val audioEnd = (frame * HOP + filled).toDouble() / RATE
            history.save(match.copy(lastStart = match.lastStart + endingAt - audioEnd))
        }
        return heard
    }

    private fun reset() {
        filled = 0
        frame = 0
        levels.fill(Double.NEGATIVE_INFINITY)
        beepRun.clear()
        toneRun.clear()
        lowRun.clear()
        sounds.clear()
        confirmed = null
    }

    private fun step(): Boolean {
        for (i in 0 until FRAME) {
            val j = reversed[i]
            real[j] = pending[i] * window[i]
            imaginary[j] = 0.0
        }
        fft()
        for (bin in power.indices) power[bin] = real[bin] * real[bin] + imaginary[bin] * imaginary[bin] + TINY
        var bandBin = BAND_FIRST
        for (bin in BAND_FIRST..BAND_LAST) if (power[bin] > power[bandBin]) bandBin = bin
        var wideBin = CONTEXT_FIRST
        for (bin in CONTEXT_FIRST..CONTEXT_LAST) if (power[bin] > power[wideBin]) wideBin = bin
        var lowBin = LOW_FIRST
        for (bin in LOW_FIRST..CONTEXT_FIRST) if (power[bin] > power[lowBin]) lowBin = bin
        power.copyInto(context, 0, CONTEXT_FIRST, CONTEXT_LAST + 1)
        context.sort()
        val floor = context[context.size / 2]
        power.copyInto(lowContext, 0, LOW_FIRST, CONTEXT_FIRST + 1)
        lowContext.sort()
        val lowFloor = lowContext[lowContext.size / 2]
        val now = frame
        frame++
        val seconds = now * SECONDS_PER_HOP

        var beepBin = bandBin
        var level = decibels(bandBin)
        val loudest = levels.max()
        var beep = isTone(bandBin, floor, PROMINENCE_DB) && level > loudest - LEVEL_DROP_DB
        if (!beep && beepRun.start >= 0) {
            var dipBin = DIP_FIRST
            for (bin in DIP_FIRST until BAND_FIRST) if (power[bin] > power[dipBin]) dipBin = bin
            if (isTone(dipBin, floor, PROMINENCE_DB) && decibels(dipBin) > loudest - LEVEL_DROP_DB) {
                beep = true
                beepBin = dipBin
                level = decibels(dipBin)
            }
        }
        levels[(now % LEVEL_FRAMES).toInt()] = level
        if (beep) countPeaks(power[bandBin] * PARTIAL_SHARE)
        val tone = !beep && isTone(wideBin, floor, PROMINENCE_DB) && decibels(wideBin) > loudest - OTHER_TONE_DROP_DB
        val low = !beep && isTone(lowBin, lowFloor, LOW_PROMINENCE_DB) && decibels(lowBin) > loudest - OTHER_TONE_DROP_DB
        follow(beepRun, beep, now, beepBin)
        follow(toneRun, tone, now, wideBin)
        follow(lowRun, low, now, lowBin)

        if (heardAlarm(seconds)) {
            sounds.clear()
            return true
        }
        return false
    }

    private fun decibels(bin: Int) = 10 * log10(power[bin])

    private fun isTone(bin: Int, floor: Double, prominence: Double) =
        10 * log10(power[bin] / floor) > prominence && power[bin] >= power[bin - 1] && power[bin] >= power[bin + 1]

    private fun countPeaks(least: Double) {
        peaks.fill(false)
        for (bin in BAND_FIRST..BAND_LAST) {
            if (power[bin] > least && power[bin] >= power[bin - 1] && power[bin] >= power[bin + 1]) {
                beepRun.framesOn[bin]++
                for (near in bin - 1..bin + 1) peaks[near] = true
            }
        }
        for (bin in peaks.indices) if (peaks[bin]) beepRun.framesWith[bin]++
    }

    private fun follow(run: Run, on: Boolean, now: Long, bin: Int) {
        if (on) {
            run.extend(now, bin)
            return
        }
        if (run.start >= 0 && now - run.last >= BRIDGED_FRAMES) close(run)
    }

    private fun close(run: Run) {
        val frames = (run.last - run.start + 1).toInt()
        val seconds = frames * SECONDS_PER_HOP
        val start = run.start * SECONDS_PER_HOP
        val pitches = if (run === beepRun && frames <= run.bins.size && seconds in BEEP_SECONDS) pitchesOf(run) else NO_PITCH
        if (pitches.isNotEmpty() || seconds >= run.shortest) {
            val sound = Sound(start, start + seconds, pitches)
            var at = sounds.size
            while (at > 0 && sounds[at - 1].start > start) at--
            sounds.add(at, sound)
        }
        run.clear()
    }

    private fun pitchesOf(run: Run): IntArray {
        val bins = run.bins.copyOf(run.count).also { it.sort() }
        val median = bins[run.count / 2]
        val pitches = ArrayList<Int>()
        val inBand = median >= LOWEST_BEEP_BIN || bins.count { it >= BAND_FIRST } >= GLIDE_IN_BAND_FRAMES
        if (steadyPitch(bins) && inBand) pitches.add(median)
        for (bin in LOWEST_BEEP_BIN until run.framesWith.size) {
            val own = run.framesOn[bin]
            if (run.framesWith[bin] >= PARTIAL_FRAMES * run.count && own > 0 &&
                own >= run.framesOn[bin - 1] && own >= run.framesOn.getOrElse(bin + 1) { 0 }
            ) {
                pitches.add(bin)
            }
        }
        return pitches.toIntArray()
    }

    private fun steadyPitch(bins: IntArray): Boolean {
        val trim = bins.size / 3
        return bins[bins.size - 1 - trim].toDouble() / bins[trim] <= STEADY_PITCH
    }

    private fun heardAlarm(now: Double): Boolean {
        while (sounds.isNotEmpty() && now - sounds.first().start > KEPT_SECONDS) sounds.removeAt(0)
        val alarm = confirmed
        if (alarm != null && now - alarm.lastStart > EXPIRY_SECONDS) confirmed = null
        var previousAt = -1
        for (k in 0..sounds.size - BEEPS) {
            val round = sounds.subList(k, k + BEEPS)
            if (!round.all { it.beep } || !spaced(round) || !samePitch(round)) continue
            val last = round[BEEPS - 1]
            val sounding = soundingSince(now)
            val after = if (k + BEEPS < sounds.size) minOf(sounds[k + BEEPS].start, sounding) else sounding
            if (after - last.start < PAUSE_SECONDS) continue
            if (previousAt >= 0 && previousAt + BEEPS == k && round[0].start - sounds[previousAt].start in CYCLE_SECONDS &&
                samePitch(sounds.subList(previousAt, k + BEEPS))
            ) {
                confirmed = Confirmation(sounds.subList(previousAt, k + BEEPS).toList(), round.first().start)
                return true
            }
            // Don't count the last four beeps of a longer train. Keep the original
            // pitch evidence so successive minute rounds can't drift into another alarm.
            val active = confirmed
            // Decide while the preceding sounds are still in the history.
            if (active != null && now - round.first().start <= ROUND_COMPLETION_SECONDS &&
                (k == 0 || round.first().start - sounds[k - 1].end >= PAUSE_SECONDS)
            ) {
                val interval = round.first().start - active.lastStart
                val slow = SLOW_INTERVALS.any { interval in it }
                if ((interval in CYCLE_SECONDS || slow) && samePitch(active.beeps + round)) {
                    confirmed = active.copy(lastStart = round.first().start)
                    if (slow) return true
                }
            }
            previousAt = k
        }
        return false
    }

    private fun spaced(round: List<Sound>): Boolean {
        for (j in 1 until round.size) {
            if (round[j].start - round[j - 1].start !in SPACING_SECONDS || round[j].start - round[j - 1].end !in GAP_SECONDS) return false
        }
        return true
    }

    private fun samePitch(beeps: List<Sound>) = beeps.any { first ->
        first.pitches.any { low -> beeps.all { beep -> beep.pitches.any { it >= low && it <= low * SAME_PITCH } } }
    }

    private fun soundingSince(now: Double): Double {
        var since = now
        for (run in listOf(beepRun, toneRun, lowRun)) {
            if (run.start >= 0) since = minOf(since, run.start * SECONDS_PER_HOP)
        }
        return since
    }

    private fun fft() {
        var length = 2
        while (length <= FRAME) {
            val half = length / 2
            val stride = FRAME / length
            for (start in 0 until FRAME step length) {
                for (k in 0 until half) {
                    val wr = cosines[k * stride]
                    val wi = sines[k * stride]
                    val p = start + k
                    val q = p + half
                    val tr = real[q] * wr - imaginary[q] * wi
                    val ti = real[q] * wi + imaginary[q] * wr
                    real[q] = real[p] - tr
                    imaginary[q] = imaginary[p] - ti
                    real[p] += tr
                    imaginary[p] += ti
                }
            }
            length = length shl 1
        }
    }

    companion object {
        private const val BEEPS = 4
        private const val RATE = 16_000
        private const val FRAME_BITS = 9
        private const val FRAME = 1 shl FRAME_BITS
        private const val HOP = 256
        private const val SECONDS_PER_HOP = HOP.toDouble() / RATE
        private const val BAND_FIRST = 2_000 * FRAME / RATE
        private const val BAND_LAST = 4_500 * FRAME / RATE
        private const val DIP_FIRST = 1_900 * FRAME / RATE + 1
        private const val LOWEST_BEEP_BIN = BAND_FIRST - 1
        private const val GLIDE_IN_BAND_FRAMES = 3
        private const val PARTIAL_SHARE = 0.1
        private const val PARTIAL_FRAMES = 0.8
        private const val LOW_FIRST = 300 * FRAME / RATE
        private const val CONTEXT_FIRST = 1_000 * FRAME / RATE
        private const val CONTEXT_LAST = 7_000 * FRAME / RATE
        private const val PROMINENCE_DB = 20.0
        private const val LOW_PROMINENCE_DB = 30.0
        private const val LEVEL_DROP_DB = 10.0
        private const val OTHER_TONE_DROP_DB = 3.0
        private const val LEVEL_FRAMES = 250
        private const val BRIDGED_FRAMES = 2
        private const val TINY = 1e-12
        private val BEEP_SECONDS = 0.06..0.22
        private const val MAXIMUM_BEEP_FRAMES = 24
        private const val OTHER_SOUND_SECONDS = 0.1
        private const val LOW_SOUND_SECONDS = 0.25
        private const val STEADY_PITCH = 1.1
        private val SPACING_SECONDS = 0.15..0.30
        private val GAP_SECONDS = 0.04..0.19
        private const val SAME_PITCH = 1.11
        private const val PAUSE_SECONDS = 2.5
        private val CYCLE_SECONDS = 4.4..7.0
        // Up to four missed rounds. Starts are measured one hop at a time,
        // so allow one hop of rounding at either end of the whole interval.
        private val SLOW_INTERVALS = (1..5).map { cycles ->
            (53 * cycles - SECONDS_PER_HOP)..(67 * cycles + SECONDS_PER_HOP)
        }
        private const val ROUND_COMPLETION_SECONDS = 4.0 // Four beeps and the closing pause.
        private val EXPIRY_SECONDS = SLOW_INTERVALS.last().endInclusive + ROUND_COMPLETION_SECONDS
        private const val KEPT_SECONDS = 18.0
        private val NO_PITCH = IntArray(0)
    }
}
