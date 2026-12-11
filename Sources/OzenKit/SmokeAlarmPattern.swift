import Foundation

/// Hears a smoke or fire alarm by its beat rather than by how it sounds:
/// the "temporal-three" evacuation signal, three half-second beeps a second
/// apart and then a pause, a new round every four seconds, at the beeper's
/// pitch (2-4.5 kHz).
///
/// The sound classifier knows a smoke alarm in a quiet room, but under a TV,
/// talk or kitchen noise as loud as the alarm it mostly scores it below the
/// alert floor, the same scores it gives kitchen timers and alarm clocks, so
/// no floor can be lowered without false fire alarms. A narrow tone stays
/// well above broadband noise, and the beat is the alarm's own: a microwave
/// beeps three times once, a reversing truck or an alarm clock beeps evenly.
///
/// The timing is held close to the standard signal (beeps and gaps of half a
/// second, rounds four seconds apart, each within about 10%; an echo lengthens
/// a beep and shortens the gap after it, so beeps up to 0.72 s and gaps of
/// 0.3 to 0.65 s are kept; some alarms run up to about 20% fast, beeps 0.8 s
/// apart and rounds 3.2 s apart, as two recorded alarms do), and every other
/// clear tone counts: three beeps followed by a long tone, a short blip or a
/// low chime (down to 300 Hz) are not three beeps and a pause.
///
/// A horn's pitch need not sit still. A beep that has started may glide just
/// under 2 kHz (down to 1.9 kHz), and a buzzing horn whose loudest overtone
/// moves from one to its neighbour is still one beep when the same overtone is
/// clearly there for most of it. Beeps of one alarm are within 11% of each
/// other, as a slow wobble leaves them.
///
/// Low-frequency alarms, made for people who sleep through high beeps, sound a
/// 520 Hz square wave in the same beat. They are listened for separately, from
/// 470 to 600 Hz, and a beep there must carry the square wave's third harmonic,
/// which stops with the beep: it must stand clear of what that pitch held in
/// most of the last two seconds between beeps, not just dip once, so a hum, a pure
/// low tone, or a pure tone beside steady or beating ones at three times its
/// pitch is not taken for one.
///
/// All six beeps of the two rounds must share a pitch.
///
/// Feed it 16 kHz mono audio as it arrives; an empty chunk is a break in
/// the sound and starts the count again. It answers true once it has heard
/// two rounds, then needs two new rounds to answer true again. Same numbers
/// as the Android class of the same name.
public final class SmokeAlarmPattern {
    private let window: [Double]
    private let cosines: [Double]
    private let sines: [Double]
    private let reversed: [Int]
    private var real = [Double](repeating: 0, count: SmokeAlarmPattern.frame)
    private var imaginary = [Double](repeating: 0, count: SmokeAlarmPattern.frame)
    private var power = [Double](repeating: 0, count: SmokeAlarmPattern.frame / 2 + 1)
    private var context = [Double](repeating: 0, count: SmokeAlarmPattern.contextLast - SmokeAlarmPattern.contextFirst + 1)
    private var lowContext = [Double](repeating: 0, count: SmokeAlarmPattern.contextFirst - SmokeAlarmPattern.lowFirst + 1)
    private var peaks = [Bool](repeating: false, count: SmokeAlarmPattern.bandLast + 2)
    private var pending = [Float](repeating: 0, count: SmokeAlarmPattern.frame)
    private var filled = 0
    private var frameNumber = 0
    private var high = Beat(beepBinsHeld: SmokeAlarmPattern.bandLast + 2)
    private var deep = Beat(beepBinsHeld: 0)

    private struct Sound {
        let start: Double
        let end: Double
        let pitches: [Int]
        var beep: Bool { !pitches.isEmpty }
    }

    private struct Run {
        let shortest: Double
        let capacity: Int
        var start = -1
        var last = -1
        var bins: [Int]
        var framesWith: [Int]
        var framesOn: [Int]
        var overtones = 0
        var overtoneBins: [Int]
        var overtonePowers: [Double]
        var count = 0

        init(capacity: Int, shortest: Double, held: Int = 0) {
            self.capacity = capacity
            self.shortest = shortest
            bins = [Int](repeating: 0, count: capacity)
            framesWith = [Int](repeating: 0, count: held)
            framesOn = [Int](repeating: 0, count: held)
            overtoneBins = [Int](repeating: 0, count: capacity)
            overtonePowers = [Double](repeating: 0, count: capacity)
        }

        mutating func extend(_ now: Int, _ bin: Int) {
            if start < 0 { start = now }
            last = now
            if count < capacity { bins[count] = bin }
            count += 1
        }

        mutating func clear() {
            start = -1
            last = -1
            count = 0
            overtones = 0
            for i in framesWith.indices { framesWith[i] = 0 }
            for i in framesOn.indices { framesOn[i] = 0 }
        }

        func sortedBins() -> [Int] {
            Array(bins[0..<min(count, capacity)]).sorted()
        }
    }

    private struct Quiet {
        private var frames = [[Double]](
            repeating: [Double](repeating: 0, count: SmokeAlarmPattern.overtoneBinCount), count: SmokeAlarmPattern.quietFrames)
        private var count = 0

        mutating func hear(_ power: [Double]) {
            let slot = count % SmokeAlarmPattern.quietFrames
            for bin in 0..<SmokeAlarmPattern.overtoneBinCount { frames[slot][bin] = power[bin] }
            count += 1
        }

        mutating func clear() {
            count = 0
        }

        func standsClear(_ bin: Int, _ level: Double) -> Bool {
            let held = min(count, SmokeAlarmPattern.quietFrames)
            var loud = 0
            for i in 0..<held where frames[i][bin] * SmokeAlarmPattern.overtoneGapRatio >= level { loud += 1 }
            return Double(loud) <= Double(held) * SmokeAlarmPattern.quietLoudShare
        }
    }

    private struct Beat {
        var levels = [Double](repeating: -Double.infinity, count: SmokeAlarmPattern.levelFrames)
        var beepRun: Run
        var toneRun = Run(capacity: 0, shortest: SmokeAlarmPattern.otherSoundSeconds)
        var lowRun = Run(capacity: 0, shortest: SmokeAlarmPattern.lowSoundSeconds)
        var sounds: [Sound] = []
        var quiet = Quiet()

        init(beepBinsHeld: Int) {
            beepRun = Run(capacity: SmokeAlarmPattern.maximumBeepFrames, shortest: SmokeAlarmPattern.otherSoundSeconds, held: beepBinsHeld)
        }

        mutating func clear() {
            quiet.clear()
            for i in levels.indices { levels[i] = -Double.infinity }
            beepRun.clear()
            toneRun.clear()
            lowRun.clear()
            sounds.removeAll()
        }

        var heldCount: Int {
            sounds.count + beepRun.bins.count + toneRun.bins.count + lowRun.bins.count
        }
    }

    public init() {
        let n = Self.frame
        window = (0..<n).map { 0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(n)) }
        cosines = (0..<n / 2).map { cos(-2 * Double.pi * Double($0) / Double(n)) }
        sines = (0..<n / 2).map { sin(-2 * Double.pi * Double($0) / Double(n)) }
        reversed = (0..<n).map { index in
            var value = 0
            for bit in 0..<Self.frameBits where index & (1 << bit) != 0 {
                value |= 1 << (Self.frameBits - 1 - bit)
            }
            return value
        }
    }

    public var heldCount: Int {
        high.heldCount + deep.heldCount
    }

    public func add(_ chunk: [Float]) -> Bool {
        if chunk.isEmpty {
            reset()
            return false
        }
        var heard = false
        for sample in chunk {
            pending[filled] = sample
            filled += 1
            if filled == Self.frame {
                if step() { heard = true }
                for i in 0..<(Self.frame - Self.hop) { pending[i] = pending[i + Self.hop] }
                filled = Self.frame - Self.hop
            }
        }
        return heard
    }

    private func reset() {
        filled = 0
        frameNumber = 0
        high.clear()
        deep.clear()
    }

    private func step() -> Bool {
        for i in 0..<Self.frame {
            let j = reversed[i]
            real[j] = Double(pending[i]) * window[i]
            imaginary[j] = 0
        }
        fft()
        for bin in power.indices {
            power[bin] = real[bin] * real[bin] + imaginary[bin] * imaginary[bin] + Self.tiny
        }
        var bandBin = Self.bandFirst
        for bin in Self.bandFirst...Self.bandLast where power[bin] > power[bandBin] { bandBin = bin }
        var wideBin = Self.contextFirst
        for bin in Self.contextFirst...Self.contextLast where power[bin] > power[wideBin] { wideBin = bin }
        var lowBin = Self.lowFirst
        for bin in Self.lowFirst...Self.contextFirst where power[bin] > power[lowBin] { lowBin = bin }
        for i in 0..<context.count { context[i] = power[Self.contextFirst + i] }
        context.sort()
        let floor = context[context.count / 2]
        for i in 0..<lowContext.count { lowContext[i] = power[Self.lowFirst + i] }
        lowContext.sort()
        let lowFloor = lowContext[lowContext.count / 2]
        let now = frameNumber
        frameNumber += 1
        let seconds = Double(now) * Self.secondsPerHop

        var beepBin = bandBin
        var level = decibels(bandBin)
        var loudest = high.levels.max() ?? -Double.infinity
        // Within reach of the loudest beep of the last few seconds: a beep's
        // echo stays a clear tone in the gaps, but far quieter. Another tone
        // must be about as loud as the beeps to break their pattern, so talk or
        // music under the alarm does not.
        var beep = isTone(bandBin, floor, Self.prominenceDb) && level > loudest - Self.levelDropDb
        if !beep && high.beepRun.start >= 0 {
            var dipBin = Self.dipFirst
            for bin in Self.dipFirst..<Self.bandFirst where power[bin] > power[dipBin] { dipBin = bin }
            if isTone(dipBin, floor, Self.prominenceDb) && decibels(dipBin) > loudest - Self.levelDropDb {
                beep = true
                beepBin = dipBin
                level = decibels(dipBin)
            }
        }
        high.levels[now % Self.levelFrames] = level
        if beep { countPeaks(&high.beepRun, power[bandBin] * Self.partialShare) }
        track(&high, now, beep, beepBin, floor, lowFloor, loudest, wideBin, lowBin, deepPath: false)

        var deepBin = Self.deepFirst
        for bin in Self.deepFirst...Self.deepLast where power[bin] > power[deepBin] { deepBin = bin }
        level = decibels(deepBin)
        loudest = deep.levels.max() ?? -Double.infinity
        deep.levels[now % Self.levelFrames] = level
        beep = isTone(deepBin, lowFloor, Self.deepProminenceDb) && level > loudest - Self.levelDropDb
        let fine = finePitch(deepBin)
        if beep {
            countOvertone(&deep.beepRun, fine, level, floor)
        } else {
            deep.quiet.hear(power)
        }
        track(&deep, now, beep, fine, floor, lowFloor, loudest, wideBin, lowBin, deepPath: true)

        let heardHigh = heardTwoRounds(&high, seconds)
        let heardDeep = heardTwoRounds(&deep, seconds)
        if heardHigh || heardDeep {
            high.sounds.removeAll()
            deep.sounds.removeAll()
            return true
        }
        return false
    }

    private func track(
        _ beat: inout Beat, _ now: Int, _ beep: Bool, _ beepBin: Int, _ floor: Double, _ lowFloor: Double, _ loudest: Double,
        _ wideBin: Int, _ lowBin: Int, deepPath: Bool
    ) {
        let tone = !beep && isTone(wideBin, floor, Self.prominenceDb) && decibels(wideBin) > loudest - Self.otherToneDropDb
        let low = !beep && isTone(lowBin, lowFloor, Self.lowProminenceDb) && decibels(lowBin) > loudest - Self.otherToneDropDb
        follow(&beat.beepRun, &beat.sounds, beep, now, beepBin, beeps: true, deepPath: deepPath, quiet: beat.quiet)
        follow(&beat.toneRun, &beat.sounds, tone, now, wideBin, beeps: false, deepPath: deepPath, quiet: beat.quiet)
        follow(&beat.lowRun, &beat.sounds, low, now, lowBin, beeps: false, deepPath: deepPath, quiet: beat.quiet)
    }

    private func decibels(_ bin: Int) -> Double {
        10 * log10(power[bin])
    }

    private func isTone(_ bin: Int, _ floor: Double, _ prominence: Double) -> Bool {
        10 * log10(power[bin] / floor) > prominence && power[bin] >= power[bin - 1] && power[bin] >= power[bin + 1]
    }

    private func countPeaks(_ run: inout Run, _ least: Double) {
        for i in peaks.indices { peaks[i] = false }
        for bin in Self.bandFirst...Self.bandLast
        where power[bin] > least && power[bin] >= power[bin - 1] && power[bin] >= power[bin + 1] {
            run.framesOn[bin] += 1
            for near in (bin - 1)...(bin + 1) { peaks[near] = true }
        }
        for bin in peaks.indices where peaks[bin] { run.framesWith[bin] += 1 }
    }

    private func finePitch(_ bin: Int) -> Int {
        let below = log(power[bin - 1])
        let at = log(power[bin])
        let above = log(power[bin + 1])
        let curve = below - 2 * at + above
        let offset = curve < 0 ? min(max(0.5 * (below - above) / curve, -0.5), 0.5) : 0
        return Int(((Double(bin) + offset) * Double(Self.fineSteps)).rounded())
    }

    private func countOvertone(_ run: inout Run, _ fine: Int, _ level: Double, _ floor: Double) {
        let third = Int((3 * Double(fine) / Double(Self.fineSteps)).rounded())
        var peak = third - 1
        for bin in (third - 1)...(third + 1) where power[bin] > power[peak] { peak = bin }
        if isTone(peak, floor, Self.overtoneProminenceDb) && decibels(peak) > level - Self.overtoneDropDb {
            if run.overtones < run.overtoneBins.count {
                run.overtoneBins[run.overtones] = peak
                run.overtonePowers[run.overtones] = power[peak]
                run.overtones += 1
            }
        }
    }

    private func follow(_ run: inout Run, _ sounds: inout [Sound], _ on: Bool, _ now: Int, _ bin: Int, beeps: Bool, deepPath: Bool, quiet: Quiet) {
        if on {
            run.extend(now, bin)
            return
        }
        if run.start >= 0 && now - run.last >= Self.bridgedFrames {
            close(&run, &sounds, beeps: beeps, deepPath: deepPath, quiet: quiet)
        }
    }

    private func close(_ run: inout Run, _ sounds: inout [Sound], beeps: Bool, deepPath: Bool, quiet: Quiet) {
        let frames = run.last - run.start + 1
        let seconds = Double(frames) * Self.secondsPerHop
        let start = Double(run.start) * Self.secondsPerHop
        var pitches: [Int] = []
        if beeps && frames <= run.capacity && Self.beepSeconds.contains(seconds) {
            pitches = deepPath ? deepPitches(run, quiet) : highPitches(run)
        }
        if !pitches.isEmpty || seconds >= run.shortest {
            let sound = Sound(start: start, end: start + seconds, pitches: pitches)
            var at = sounds.count
            while at > 0 && sounds[at - 1].start > start { at -= 1 }
            sounds.insert(sound, at: at)
        }
        run.clear()
    }

    private func highPitches(_ run: Run) -> [Int] {
        let bins = run.sortedBins()
        let median = bins[run.count / 2]
        var pitches: [Int] = []
        // A glide may spend most of the beep below the band, so frames inside it
        // vouch for the beep when its middle pitch does not.
        let inBand = median >= Self.lowestBeepBin || bins.filter { $0 >= Self.bandFirst }.count >= Self.glideInBandFrames
        if steadyPitch(bins) && inBand { pitches.append(median) }
        for bin in Self.lowestBeepBin..<run.framesWith.count
        where Double(run.framesWith[bin]) >= Self.partialFrames * Double(run.count) {
            // Named by the bin the peak sat on, not its neighbours, which would
            // stretch how far apart two beeps may be.
            let own = run.framesOn[bin]
            let above = bin + 1 < run.framesOn.count ? run.framesOn[bin + 1] : 0
            if own > 0 && own >= run.framesOn[bin - 1] && own >= above { pitches.append(bin) }
        }
        return pitches
    }

    // The overtone is the beep's own only if it dies away when the beep does; a
    // steady tone at the same pitch stays, and two that beat only dip. A gliding
    // beep moves from bin to bin, so each frame is held to its own bin.
    private func deepPitches(_ run: Run, _ quiet: Quiet) -> [Int] {
        let bins = run.sortedBins()
        let faded = (0..<run.overtones).filter { quiet.standsClear(run.overtoneBins[$0], run.overtonePowers[$0]) }.count
        let square = Double(faded) >= Self.overtoneFrames * Double(run.count)
        return square && steadyPitch(bins) ? [bins[run.count / 2]] : []
    }

    private func steadyPitch(_ bins: [Int]) -> Bool {
        let trim = bins.count / 3
        return Double(bins[bins.count - 1 - trim]) / Double(bins[trim]) <= Self.steadyPitchRatio
    }

    private func heardTwoRounds(_ beat: inout Beat, _ now: Double) -> Bool {
        while let first = beat.sounds.first, now - first.start > Self.keptSeconds { beat.sounds.removeFirst() }
        let sounds = beat.sounds
        guard sounds.count >= 3 else { return false }
        var previousAt = -1
        for k in 0...(sounds.count - 3) {
            let a = sounds[k]
            let b = sounds[k + 1]
            let c = sounds[k + 2]
            if !a.beep || !b.beep || !c.beep { continue }
            if !Self.spacingSeconds.contains(b.start - a.start) || !Self.spacingSeconds.contains(c.start - b.start) { continue }
            if !Self.gapSeconds.contains(b.start - a.end) || !Self.gapSeconds.contains(c.start - b.end) { continue }
            if !samePitch(sounds[k..<(k + 3)]) { continue }
            let sounding = soundingSince(beat, now)
            let after = k + 3 < sounds.count ? min(sounds[k + 3].start, sounding) : sounding
            if after - c.start < Self.pauseSeconds { continue }
            if previousAt >= 0 && previousAt + 3 == k && Self.cycleSeconds.contains(a.start - sounds[previousAt].start)
                && samePitch(sounds[previousAt..<(k + 3)]) {
                return true
            }
            previousAt = k
        }
        return false
    }

    private func samePitch(_ beeps: ArraySlice<Sound>) -> Bool {
        beeps.contains { first in
            first.pitches.contains { low in
                beeps.allSatisfy { beep in
                    beep.pitches.contains { $0 >= low && Double($0) <= Double(low) * Self.samePitchRatio }
                }
            }
        }
    }

    private func soundingSince(_ beat: Beat, _ now: Double) -> Double {
        var since = now
        for run in [beat.beepRun, beat.toneRun, beat.lowRun] where run.start >= 0 {
            since = min(since, Double(run.start) * Self.secondsPerHop)
        }
        return since
    }

    private func fft() {
        let frame = Self.frame
        real.withUnsafeMutableBufferPointer { re in
            imaginary.withUnsafeMutableBufferPointer { im in
                cosines.withUnsafeBufferPointer { cs in
                    sines.withUnsafeBufferPointer { sn in
                        var length = 2
                        while length <= frame {
                            let half = length / 2
                            let stride = frame / length
                            var start = 0
                            while start < frame {
                                for k in 0..<half {
                                    let wr = cs[k * stride]
                                    let wi = sn[k * stride]
                                    let p = start + k
                                    let q = p + half
                                    let tr = re[q] * wr - im[q] * wi
                                    let ti = re[q] * wi + im[q] * wr
                                    re[q] = re[p] - tr
                                    im[q] = im[p] - ti
                                    re[p] += tr
                                    im[p] += ti
                                }
                                start += length
                            }
                            length <<= 1
                        }
                    }
                }
            }
        }
    }

    private static let rate = 16_000
    private static let frameBits = 9
    private static let frame = 1 << frameBits
    private static let hop = 256
    private static let secondsPerHop = Double(hop) / Double(rate)
    private static let bandFirst = 2_000 * frame / rate
    private static let bandLast = 4_500 * frame / rate
    private static let dipFirst = 1_900 * frame / rate + 1
    private static let lowestBeepBin = bandFirst - 1
    private static let glideInBandFrames = 3
    private static let partialShare = 0.1
    private static let partialFrames = 0.8
    private static let deepFirst = 470 * frame / rate
    private static let deepLast = 600 * frame / rate
    private static let deepProminenceDb = 17.0
    private static let overtoneProminenceDb = 12.0
    private static let overtoneDropDb = 20.0
    private static let overtoneFrames = 0.35
    private static let overtoneGapRatio = 2.5
    private static let overtoneBinCount = 3 * deepLast + 4
    private static let quietFrames = 112
    private static let quietLoudShare = 0.35
    private static let fineSteps = 16
    private static let lowFirst = 300 * frame / rate
    private static let contextFirst = 1_000 * frame / rate
    private static let contextLast = 7_000 * frame / rate
    private static let prominenceDb = 20.0
    private static let lowProminenceDb = 30.0
    private static let levelDropDb = 10.0
    private static let otherToneDropDb = 3.0
    private static let levelFrames = 250
    private static let bridgedFrames = 5
    private static let tiny = 1e-12
    private static let beepSeconds = 0.38...0.72
    private static let maximumBeepFrames = 64
    private static let otherSoundSeconds = 0.1
    private static let lowSoundSeconds = 0.25
    private static let steadyPitchRatio = 1.1
    private static let spacingSeconds = 0.80...1.15
    private static let gapSeconds = 0.3...0.65
    private static let samePitchRatio = 1.11
    private static let pauseSeconds = 1.6
    private static let cycleSeconds = 3.2...4.6
    private static let keptSeconds = 14.0
}
