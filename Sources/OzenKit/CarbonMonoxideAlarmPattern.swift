import Foundation

/// Hears a carbon monoxide alarm by its beat rather than by how it sounds:
/// the "temporal-four" signal, four short beeps (about a tenth of a second
/// each, a fifth of a second apart) and then a pause of about five seconds,
/// over and over, at the beeper's pitch (2-4.5 kHz, in practice 2.9-3.7 kHz).
///
/// The sound classifier has no label for it and scores it as a beeper or a
/// kitchen timer, so no score can tell it from one. A narrow tone stays well
/// above broadband noise, and the beat is the alarm's own: a smoke alarm
/// beeps three times for half a second, a microwave beeps a few times once,
/// a countdown or a reversing truck beeps evenly without the long pause.
///
/// It is the machinery of `SmokeAlarmPattern`'s beeper listener with the
/// timing of the four-beep signal: beeps of 0.06 to 0.22 s, 0.15 to 0.30 s
/// apart, a pause of at least 2.5 s after the fourth, two rounds 4.4 to 7 s
/// apart, and every other clear tone counts, so a chime in the pause or a
/// fifth beep is not four beeps and a pause. All eight beeps of the two rounds
/// must share a pitch, within 11% as a slow wobble leaves them. There is no
/// low 520 Hz listener: that alarm sounds the three-beep signal, not this one.
///
/// Feed it 16 kHz mono audio as it arrives; an empty chunk is a break in
/// the sound and starts the count again. It answers true once it has heard
/// two rounds. A confirmed alarm can slow to one matching round a minute.
public final class CarbonMonoxideAlarmPattern {
    private let window: [Double]
    private let cosines: [Double]
    private let sines: [Double]
    private let reversed: [Int]
    private var real = [Double](repeating: 0, count: CarbonMonoxideAlarmPattern.frame)
    private var imaginary = [Double](repeating: 0, count: CarbonMonoxideAlarmPattern.frame)
    private var power = [Double](repeating: 0, count: CarbonMonoxideAlarmPattern.frame / 2 + 1)
    private var context = [Double](repeating: 0, count: CarbonMonoxideAlarmPattern.contextLast - CarbonMonoxideAlarmPattern.contextFirst + 1)
    private var lowContext = [Double](repeating: 0, count: CarbonMonoxideAlarmPattern.contextFirst - CarbonMonoxideAlarmPattern.lowFirst + 1)
    private var peaks = [Bool](repeating: false, count: CarbonMonoxideAlarmPattern.bandLast + 2)
    private var pending = [Float](repeating: 0, count: CarbonMonoxideAlarmPattern.frame)
    private var filled = 0
    private var frameNumber = 0
    private var levels = [Double](repeating: -Double.infinity, count: CarbonMonoxideAlarmPattern.levelFrames)
    private var beepRun = Run(capacity: CarbonMonoxideAlarmPattern.maximumBeepFrames, shortest: CarbonMonoxideAlarmPattern.otherSoundSeconds, held: CarbonMonoxideAlarmPattern.bandLast + 2)
    private var toneRun = Run(capacity: 0, shortest: CarbonMonoxideAlarmPattern.otherSoundSeconds)
    private var lowRun = Run(capacity: 0, shortest: CarbonMonoxideAlarmPattern.lowSoundSeconds)
    private var sounds: [Sound] = []
    private var confirmed: Confirmation?

    // Only the confirmed pitches and time cross a stream boundary. A cancelled
    // listener can still be finishing a chunk when its replacement starts.
    public final class History: @unchecked Sendable {
        fileprivate let lock = NSLock()
        fileprivate var latest: Confirmation?
        public init() {}
    }

    private let history: History
    private static let origin = ContinuousClock.now

    fileprivate struct Confirmation {
        let beeps: [Sound]
        var lastStart: Double
    }

    fileprivate struct Sound {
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
        var count = 0

        init(capacity: Int, shortest: Double, held: Int = 0) {
            self.capacity = capacity
            self.shortest = shortest
            bins = [Int](repeating: 0, count: capacity)
            framesWith = [Int](repeating: 0, count: held)
            framesOn = [Int](repeating: 0, count: held)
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
            for i in framesWith.indices { framesWith[i] = 0 }
            for i in framesOn.indices { framesOn[i] = 0 }
        }

        func sortedBins() -> [Int] {
            Array(bins[0..<min(count, capacity)]).sorted()
        }
    }

    public init(history: History = History()) {
        self.history = history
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
        sounds.count + beepRun.bins.count + toneRun.bins.count + lowRun.bins.count
    }

    public func add(_ chunk: [Float]) -> Bool {
        let elapsed = (ContinuousClock.now - Self.origin).components
        return add(chunk, endingAt: Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18)
    }

    func add(_ chunk: [Float], endingAt time: Double) -> Bool {
        if chunk.isEmpty {
            reset()
            return false
        }
        let duration = Double(chunk.count) / Double(Self.rate)
        if frameNumber == 0 && filled == 0 {
            // Translate the real start time to this stream's sample timeline.
            confirmed = history.lock.withLock { history.latest }
            if let match = confirmed, time - duration - match.lastStart <= Self.expirySeconds {
                // A beep starting immediately needs the same overlapping window
                // as one after silence. Never reuse samples from before the gap.
                filled = Self.frame - Self.hop
                for i in 0..<filled { pending[i] = 0 }
                confirmed?.lastStart -= time - duration - Double(filled) / Double(Self.rate)
            } else {
                confirmed = nil
            }
        }
        let previous = confirmed?.lastStart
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
        if var match = confirmed, match.lastStart != previous {
            let audioEnd = Double(frameNumber * Self.hop + filled) / Double(Self.rate)
            match.lastStart += time - audioEnd
            history.lock.withLock {
                if match.lastStart > (history.latest?.lastStart ?? -Double.infinity) { history.latest = match }
            }
        }
        return heard
    }

    private func reset() {
        filled = 0
        frameNumber = 0
        for i in levels.indices { levels[i] = -Double.infinity }
        beepRun.clear()
        toneRun.clear()
        lowRun.clear()
        sounds.removeAll()
        confirmed = nil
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
        let loudest = levels.max() ?? -Double.infinity
        var beep = isTone(bandBin, floor, Self.prominenceDb) && level > loudest - Self.levelDropDb
        if !beep && beepRun.start >= 0 {
            var dipBin = Self.dipFirst
            for bin in Self.dipFirst..<Self.bandFirst where power[bin] > power[dipBin] { dipBin = bin }
            if isTone(dipBin, floor, Self.prominenceDb) && decibels(dipBin) > loudest - Self.levelDropDb {
                beep = true
                beepBin = dipBin
                level = decibels(dipBin)
            }
        }
        levels[now % Self.levelFrames] = level
        if beep { countPeaks(power[bandBin] * Self.partialShare) }
        let tone = !beep && isTone(wideBin, floor, Self.prominenceDb) && decibels(wideBin) > loudest - Self.otherToneDropDb
        let low = !beep && isTone(lowBin, lowFloor, Self.lowProminenceDb) && decibels(lowBin) > loudest - Self.otherToneDropDb
        follow(&beepRun, beep, now, beepBin, beeps: true)
        follow(&toneRun, tone, now, wideBin, beeps: false)
        follow(&lowRun, low, now, lowBin, beeps: false)

        if heardAlarm(seconds) {
            sounds.removeAll()
            return true
        }
        return false
    }

    private func decibels(_ bin: Int) -> Double {
        10 * log10(power[bin])
    }

    private func isTone(_ bin: Int, _ floor: Double, _ prominence: Double) -> Bool {
        10 * log10(power[bin] / floor) > prominence && power[bin] >= power[bin - 1] && power[bin] >= power[bin + 1]
    }

    private func countPeaks(_ least: Double) {
        for i in peaks.indices { peaks[i] = false }
        for bin in Self.bandFirst...Self.bandLast
        where power[bin] > least && power[bin] >= power[bin - 1] && power[bin] >= power[bin + 1] {
            beepRun.framesOn[bin] += 1
            for near in (bin - 1)...(bin + 1) { peaks[near] = true }
        }
        for bin in peaks.indices where peaks[bin] { beepRun.framesWith[bin] += 1 }
    }

    private func follow(_ run: inout Run, _ on: Bool, _ now: Int, _ bin: Int, beeps: Bool) {
        if on {
            run.extend(now, bin)
            return
        }
        if run.start >= 0 && now - run.last >= Self.bridgedFrames {
            close(&run, beeps: beeps)
        }
    }

    private func close(_ run: inout Run, beeps: Bool) {
        let frames = run.last - run.start + 1
        let seconds = Double(frames) * Self.secondsPerHop
        let start = Double(run.start) * Self.secondsPerHop
        var pitches: [Int] = []
        if beeps && frames <= run.capacity && Self.beepSeconds.contains(seconds) {
            pitches = pitchesOf(run)
        }
        if !pitches.isEmpty || seconds >= run.shortest {
            let sound = Sound(start: start, end: start + seconds, pitches: pitches)
            var at = sounds.count
            while at > 0 && sounds[at - 1].start > start { at -= 1 }
            sounds.insert(sound, at: at)
        }
        run.clear()
    }

    private func pitchesOf(_ run: Run) -> [Int] {
        let bins = run.sortedBins()
        let median = bins[run.count / 2]
        var pitches: [Int] = []
        let inBand = median >= Self.lowestBeepBin || bins.filter { $0 >= Self.bandFirst }.count >= Self.glideInBandFrames
        if steadyPitch(bins) && inBand { pitches.append(median) }
        for bin in Self.lowestBeepBin..<run.framesWith.count
        where Double(run.framesWith[bin]) >= Self.partialFrames * Double(run.count) {
            let own = run.framesOn[bin]
            let above = bin + 1 < run.framesOn.count ? run.framesOn[bin + 1] : 0
            if own > 0 && own >= run.framesOn[bin - 1] && own >= above { pitches.append(bin) }
        }
        return pitches
    }

    private func steadyPitch(_ bins: [Int]) -> Bool {
        let trim = bins.count / 3
        return Double(bins[bins.count - 1 - trim]) / Double(bins[trim]) <= Self.steadyPitchRatio
    }

    private func heardAlarm(_ now: Double) -> Bool {
        while let first = sounds.first, now - first.start > Self.keptSeconds { sounds.removeFirst() }
        if let confirmed, now - confirmed.lastStart > Self.expirySeconds { self.confirmed = nil }
        guard sounds.count >= Self.beeps else { return false }
        var previousAt = -1
        for k in 0...(sounds.count - Self.beeps) {
            let round = sounds[k..<(k + Self.beeps)]
            if !round.allSatisfy(\.beep) || !spaced(round) || !samePitch(round) { continue }
            let last = sounds[k + Self.beeps - 1]
            let sounding = soundingSince(now)
            let after = k + Self.beeps < sounds.count ? min(sounds[k + Self.beeps].start, sounding) : sounding
            if after - last.start < Self.pauseSeconds { continue }
            if previousAt >= 0 && previousAt + Self.beeps == k && Self.cycleSeconds.contains(sounds[k].start - sounds[previousAt].start)
                && samePitch(sounds[previousAt..<(k + Self.beeps)]) {
                confirmed = Confirmation(beeps: Array(sounds[previousAt..<(k + Self.beeps)]), lastStart: sounds[k].start)
                return true
            }
            // Don't count the last four beeps of a longer train. Keep the original
            // pitch evidence so successive minute rounds can't drift into another alarm.
            // Decide while the preceding sounds are still in the history.
            if let active = confirmed, now - sounds[k].start <= Self.roundCompletionSeconds,
               k == 0 || sounds[k].start - sounds[k - 1].end >= Self.pauseSeconds {
                let interval = sounds[k].start - active.lastStart
                let slow = Self.slowIntervals.contains { $0.contains(interval) }
                if (Self.cycleSeconds.contains(interval) || slow),
                   samePitch((active.beeps + round)[...]) {
                    confirmed?.lastStart = sounds[k].start
                    if slow { return true }
                }
            }
            previousAt = k
        }
        return false
    }

    private func spaced(_ round: ArraySlice<Sound>) -> Bool {
        for j in (round.startIndex + 1)..<round.endIndex {
            let before = round[j - 1]
            let beep = round[j]
            if !Self.spacingSeconds.contains(beep.start - before.start) || !Self.gapSeconds.contains(beep.start - before.end) { return false }
        }
        return true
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

    private func soundingSince(_ now: Double) -> Double {
        var since = now
        for run in [beepRun, toneRun, lowRun] where run.start >= 0 {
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

    private static let beeps = 4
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
    private static let lowFirst = 300 * frame / rate
    private static let contextFirst = 1_000 * frame / rate
    private static let contextLast = 7_000 * frame / rate
    private static let prominenceDb = 20.0
    private static let lowProminenceDb = 30.0
    private static let levelDropDb = 10.0
    private static let otherToneDropDb = 3.0
    private static let levelFrames = 250
    private static let bridgedFrames = 2
    private static let tiny = 1e-12
    private static let beepSeconds = 0.06...0.22
    private static let maximumBeepFrames = 24
    private static let otherSoundSeconds = 0.1
    private static let lowSoundSeconds = 0.25
    private static let steadyPitchRatio = 1.1
    private static let spacingSeconds = 0.15...0.30
    private static let gapSeconds = 0.04...0.19
    private static let samePitchRatio = 1.11
    private static let pauseSeconds = 2.5
    private static let cycleSeconds = 4.4...7.0
    // Up to four missed rounds. Starts are measured one hop at a time,
    // so allow one hop of rounding at either end of the whole interval.
    private static let slowIntervals: [ClosedRange<Double>] = (1...5).map { cycles in
        let count = Double(cycles)
        return (53 * count - secondsPerHop)...(67 * count + secondsPerHop)
    }
    private static let roundCompletionSeconds = 4.0 // Four beeps and the closing pause.
    private static let expirySeconds = slowIntervals.last!.upperBound + roundCompletionSeconds
    private static let keptSeconds = 18.0
}
