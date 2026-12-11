package com.arbelonson.ozen.core

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.ln
import kotlin.math.log10
import kotlin.math.roundToInt
import kotlin.math.sin

/**
 * Hears a smoke or fire alarm by its beat rather than by how it sounds:
 * the "temporal-three" evacuation signal, three half-second beeps a second
 * apart and then a pause, a new round every four seconds, at the beeper's
 * pitch (2-4.5 kHz).
 *
 * The sound classifier knows a smoke alarm in a quiet room, but under a TV,
 * talk or kitchen noise as loud as the alarm it mostly scores it below the
 * alert floor, the same scores it gives kitchen timers and alarm clocks, so
 * no floor can be lowered without false fire alarms. A narrow tone stays
 * well above broadband noise, and the beat is the alarm's own: a microwave
 * beeps three times once, a reversing truck or an alarm clock beeps evenly.
 *
 * The timing is held close to the standard signal (beeps and gaps of half a
 * second, rounds four seconds apart, each within about 10%; an echo lengthens
 * a beep and shortens the gap after it, so beeps up to 0.72 s and gaps of
 * 0.3 to 0.65 s are kept; some alarms run up to about 20% fast, beeps 0.8 s
 * apart and rounds 3.2 s apart, as two recorded alarms do), and every other
 * clear tone counts: three beeps followed by a long tone, a short blip or a
 * low chime (down to 300 Hz) are not three beeps and a pause.
 *
 * A horn's pitch need not sit still. A beep that has started may glide just
 * under 2 kHz (down to 1.9 kHz), and a buzzing horn whose loudest overtone
 * moves from one to its neighbour is still one beep when the same overtone is
 * clearly there for most of it. Beeps of one alarm are within 11% of each
 * other, as a slow wobble leaves them.
 *
 * Low-frequency alarms, made for people who sleep through high beeps, sound a
 * 520 Hz square wave in the same beat. They are listened for separately, from
 * 470 to 600 Hz, and a beep there must carry the square wave's third harmonic,
 * which stops with the beep: it must stand clear of what that pitch held in
 * most of the last two seconds between beeps, not just dip once, so a hum, a pure
 * low tone, or a pure tone beside steady or beating ones at three times its
 * pitch is not taken for one.
 *
 * All six beeps of the two rounds must share a pitch.
 *
 * Feed it 16 kHz mono audio as it arrives; an empty chunk is a break in
 * the sound and starts the count again. It answers true once it has heard
 * two rounds, then needs two new rounds to answer true again.
 */
class SmokeAlarmPattern {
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
    private val beepRun = Run(MAXIMUM_BEEP_FRAMES, OTHER_SOUND_SECONDS, BAND_LAST + 2)
    private val toneRun = Run(0, OTHER_SOUND_SECONDS)
    private val lowRun = Run(0, LOW_SOUND_SECONDS)
    private val sounds = ArrayList<Sound>()
    private val high = Beat(beepRun, toneRun, lowRun, sounds)
    private val deep = Beat(Run(MAXIMUM_BEEP_FRAMES, OTHER_SOUND_SECONDS), Run(0, OTHER_SOUND_SECONDS), Run(0, LOW_SOUND_SECONDS), ArrayList())

    private class Sound(val start: Double, val end: Double, val pitches: IntArray) {
        val beep get() = pitches.isNotEmpty()
    }

    private class Run(capacity: Int, val shortest: Double, held: Int = 0) {
        var start = -1L
        var last = -1L
        val bins = IntArray(capacity)
        val framesWith = IntArray(held)
        val framesOn = IntArray(held)
        var overtones = 0
        val overtoneBins = IntArray(capacity)
        val overtonePowers = DoubleArray(capacity)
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
            overtones = 0
            framesWith.fill(0)
            framesOn.fill(0)
        }
    }

    private class Beat(val beepRun: Run, val toneRun: Run, val lowRun: Run, val sounds: ArrayList<Sound>) {
        val levels = DoubleArray(LEVEL_FRAMES) { Double.NEGATIVE_INFINITY }
        val quiet = Array(QUIET_FRAMES) { DoubleArray(OVERTONE_BINS) }
        var quietCount = 0

        fun hear(power: DoubleArray) {
            power.copyInto(quiet[quietCount % QUIET_FRAMES], 0, 0, OVERTONE_BINS)
            quietCount++
        }

        fun standsClear(bin: Int, level: Double): Boolean {
            val held = minOf(quietCount, QUIET_FRAMES)
            var loud = 0
            for (i in 0 until held) if (quiet[i][bin] * OVERTONE_GAP_RATIO >= level) loud++
            return loud <= held * QUIET_LOUD_SHARE
        }

        fun clear() {
            quietCount = 0
            levels.fill(Double.NEGATIVE_INFINITY)
            beepRun.clear()
            toneRun.clear()
            lowRun.clear()
            sounds.clear()
        }
    }

    fun add(chunk: FloatArray): Boolean {
        if (chunk.isEmpty()) {
            reset()
            return false
        }
        var heard = false
        for (sample in chunk) {
            pending[filled++] = sample
            if (filled == FRAME) {
                if (step()) heard = true
                pending.copyInto(pending, 0, HOP, FRAME)
                filled = FRAME - HOP
            }
        }
        return heard
    }

    private fun reset() {
        filled = 0
        frame = 0
        high.clear()
        deep.clear()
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
        var loudest = high.levels.max()
        // Within reach of the loudest beep of the last few seconds: a beep's
        // echo stays a clear tone in the gaps, but far quieter. Another tone
        // must be about as loud as the beeps to break their pattern, so talk or
        // music under the alarm does not.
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
        high.levels[(now % LEVEL_FRAMES).toInt()] = level
        if (beep) countPeaks(beepRun, power[bandBin] * PARTIAL_SHARE)
        track(high, now, beep, beepBin, floor, lowFloor, loudest, wideBin, lowBin)

        var deepBin = DEEP_FIRST
        for (bin in DEEP_FIRST..DEEP_LAST) if (power[bin] > power[deepBin]) deepBin = bin
        level = decibels(deepBin)
        loudest = deep.levels.max()
        deep.levels[(now % LEVEL_FRAMES).toInt()] = level
        beep = isTone(deepBin, lowFloor, DEEP_PROMINENCE_DB) && level > loudest - LEVEL_DROP_DB
        val fine = finePitch(deepBin)
        if (beep) countOvertone(deep.beepRun, fine, level, floor) else deep.hear(power)
        track(deep, now, beep, fine, floor, lowFloor, loudest, wideBin, lowBin)

        val heardHigh = heardTwoRounds(high, seconds)
        val heardDeep = heardTwoRounds(deep, seconds)
        if (heardHigh || heardDeep) {
            high.sounds.clear()
            deep.sounds.clear()
            return true
        }
        return false
    }

    private fun track(
        beat: Beat, now: Long, beep: Boolean, beepBin: Int, floor: Double, lowFloor: Double, loudest: Double, wideBin: Int, lowBin: Int,
    ) {
        val tone = !beep && isTone(wideBin, floor, PROMINENCE_DB) && decibels(wideBin) > loudest - OTHER_TONE_DROP_DB
        val low = !beep && isTone(lowBin, lowFloor, LOW_PROMINENCE_DB) && decibels(lowBin) > loudest - OTHER_TONE_DROP_DB
        follow(beat, beat.beepRun, beep, now, beepBin)
        follow(beat, beat.toneRun, tone, now, wideBin)
        follow(beat, beat.lowRun, low, now, lowBin)
    }

    private fun decibels(bin: Int) = 10 * log10(power[bin])

    private fun isTone(bin: Int, floor: Double, prominence: Double) =
        10 * log10(power[bin] / floor) > prominence && power[bin] >= power[bin - 1] && power[bin] >= power[bin + 1]

    private fun countPeaks(run: Run, least: Double) {
        peaks.fill(false)
        for (bin in BAND_FIRST..BAND_LAST) {
            if (power[bin] > least && power[bin] >= power[bin - 1] && power[bin] >= power[bin + 1]) {
                run.framesOn[bin]++
                for (near in bin - 1..bin + 1) peaks[near] = true
            }
        }
        for (bin in peaks.indices) if (peaks[bin]) run.framesWith[bin]++
    }

    private fun finePitch(bin: Int): Int {
        val below = ln(power[bin - 1])
        val at = ln(power[bin])
        val above = ln(power[bin + 1])
        val curve = below - 2 * at + above
        val offset = if (curve < 0) (0.5 * (below - above) / curve).coerceIn(-0.5, 0.5) else 0.0
        return ((bin + offset) * FINE_STEPS).roundToInt()
    }

    private fun countOvertone(run: Run, fine: Int, level: Double, floor: Double) {
        val third = (3.0 * fine / FINE_STEPS).roundToInt()
        var peak = third - 1
        for (bin in third - 1..third + 1) if (power[bin] > power[peak]) peak = bin
        if (isTone(peak, floor, OVERTONE_PROMINENCE_DB) && decibels(peak) > level - OVERTONE_DROP_DB) {
            if (run.overtones < run.overtoneBins.size) {
                run.overtoneBins[run.overtones] = peak
                run.overtonePowers[run.overtones] = power[peak]
                run.overtones++
            }
        }
    }

    private fun follow(beat: Beat, run: Run, on: Boolean, now: Long, bin: Int) {
        if (on) {
            run.extend(now, bin)
            return
        }
        if (run.start >= 0 && now - run.last >= BRIDGED_FRAMES) {
            close(beat, run)
        }
    }

    private fun close(beat: Beat, run: Run) {
        val frames = (run.last - run.start + 1).toInt()
        val seconds = frames * SECONDS_PER_HOP
        val start = run.start * SECONDS_PER_HOP
        val beeps = run === beat.beepRun && frames <= run.bins.size && seconds in BEEP_SECONDS
        val pitches = if (!beeps) NO_PITCH else if (beat === deep) deepPitches(beat, run) else highPitches(run)
        if (pitches.isNotEmpty() || seconds >= run.shortest) {
            val sound = Sound(start, start + seconds, pitches)
            var at = beat.sounds.size
            while (at > 0 && beat.sounds[at - 1].start > start) at--
            beat.sounds.add(at, sound)
        }
        run.clear()
    }

    private fun highPitches(run: Run): IntArray {
        val bins = sortedBins(run)
        val median = bins[run.count / 2]
        val pitches = ArrayList<Int>()
        // A glide may spend most of the beep below the band, so frames inside it
        // vouch for the beep when its middle pitch does not.
        val inBand = median >= LOWEST_BEEP_BIN || bins.count { it >= BAND_FIRST } >= GLIDE_IN_BAND_FRAMES
        if (steadyPitch(bins) && inBand) pitches.add(median)
        for (bin in LOWEST_BEEP_BIN until run.framesWith.size) {
            // Named by the bin the peak sat on, not its neighbours, which would
            // stretch how far apart two beeps may be.
            val own = run.framesOn[bin]
            if (run.framesWith[bin] >= PARTIAL_FRAMES * run.count && own > 0 &&
                own >= run.framesOn[bin - 1] && own >= run.framesOn.getOrElse(bin + 1) { 0 }
            ) {
                pitches.add(bin)
            }
        }
        return pitches.toIntArray()
    }

    // The overtone is the beep's own only if it dies away when the beep does; a
    // steady tone at the same pitch stays, and two that beat only dip. A gliding
    // beep moves from bin to bin, so each frame is held to its own bin.
    private fun deepPitches(beat: Beat, run: Run): IntArray {
        val bins = sortedBins(run)
        val faded = (0 until run.overtones).count { beat.standsClear(run.overtoneBins[it], run.overtonePowers[it]) }
        val square = faded >= OVERTONE_FRAMES * run.count
        return if (square && steadyPitch(bins)) intArrayOf(bins[run.count / 2]) else NO_PITCH
    }

    private fun sortedBins(run: Run) = run.bins.copyOf(run.count).also { it.sort() }

    private fun steadyPitch(bins: IntArray): Boolean {
        val trim = bins.size / 3
        return bins[bins.size - 1 - trim].toDouble() / bins[trim] <= STEADY_PITCH
    }

    private fun heardTwoRounds(beat: Beat, now: Double): Boolean {
        val sounds = beat.sounds
        while (sounds.isNotEmpty() && now - sounds.first().start > KEPT_SECONDS) sounds.removeAt(0)
        var previousAt = -1
        for (k in 0..sounds.size - 3) {
            val a = sounds[k]
            val b = sounds[k + 1]
            val c = sounds[k + 2]
            if (!a.beep || !b.beep || !c.beep) continue
            if (b.start - a.start !in SPACING_SECONDS || c.start - b.start !in SPACING_SECONDS) continue
            if (b.start - a.end !in GAP_SECONDS || c.start - b.end !in GAP_SECONDS) continue
            val round = sounds.subList(k, k + 3)
            if (!samePitch(round)) continue
            val sounding = soundingSince(beat, now)
            val after = if (k + 3 < sounds.size) minOf(sounds[k + 3].start, sounding) else sounding
            if (after - c.start < PAUSE_SECONDS) continue
            if (previousAt >= 0 && previousAt + 3 == k && a.start - sounds[previousAt].start in CYCLE_SECONDS &&
                samePitch(sounds.subList(previousAt, k + 3))
            ) {
                return true
            }
            previousAt = k
        }
        return false
    }

    private fun samePitch(beeps: List<Sound>) = beeps.any { first ->
        first.pitches.any { low -> beeps.all { beep -> beep.pitches.any { it >= low && it <= low * SAME_PITCH } } }
    }

    private fun soundingSince(beat: Beat, now: Double): Double {
        var since = now
        for (run in listOf(beat.beepRun, beat.toneRun, beat.lowRun)) {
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
        private const val DEEP_FIRST = 470 * FRAME / RATE
        private const val DEEP_LAST = 600 * FRAME / RATE
        private const val DEEP_PROMINENCE_DB = 17.0
        private const val OVERTONE_PROMINENCE_DB = 12.0
        private const val OVERTONE_DROP_DB = 20.0
        private const val OVERTONE_FRAMES = 0.35
        private const val OVERTONE_GAP_RATIO = 2.5
        private const val OVERTONE_BINS = 3 * DEEP_LAST + 4
        private const val QUIET_FRAMES = 112
        private const val QUIET_LOUD_SHARE = 0.35
        private const val FINE_STEPS = 16
        private const val LOW_FIRST = 300 * FRAME / RATE
        private const val CONTEXT_FIRST = 1_000 * FRAME / RATE
        private const val CONTEXT_LAST = 7_000 * FRAME / RATE
        private const val PROMINENCE_DB = 20.0
        private const val LOW_PROMINENCE_DB = 30.0
        private const val LEVEL_DROP_DB = 10.0
        private const val OTHER_TONE_DROP_DB = 3.0
        private const val LEVEL_FRAMES = 250
        private const val BRIDGED_FRAMES = 5
        private const val TINY = 1e-12
        private val BEEP_SECONDS = 0.38..0.72
        private const val MAXIMUM_BEEP_FRAMES = 64
        private const val OTHER_SOUND_SECONDS = 0.1
        private const val LOW_SOUND_SECONDS = 0.25
        private const val STEADY_PITCH = 1.1
        private val SPACING_SECONDS = 0.80..1.15
        private val GAP_SECONDS = 0.3..0.65
        private const val SAME_PITCH = 1.11
        private const val PAUSE_SECONDS = 1.6
        private val CYCLE_SECONDS = 3.2..4.6
        private const val KEPT_SECONDS = 14.0
        private val NO_PITCH = IntArray(0)
    }
}
