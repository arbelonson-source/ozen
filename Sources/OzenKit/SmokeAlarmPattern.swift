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
    private var pending = [Float](repeating: 0, count: SmokeAlarmPattern.frame)
    private var filled = 0
    private var frameNumber = 0
    private var levels = [Double](repeating: -Double.infinity, count: SmokeAlarmPattern.levelFrames)
    private var beepRun = Run(capacity: SmokeAlarmPattern.maximumBeepFrames, shortest: SmokeAlarmPattern.otherSoundSeconds)
    private var toneRun = Run(capacity: 0, shortest: SmokeAlarmPattern.otherSoundSeconds)
    private var lowRun = Run(capacity: 0, shortest: SmokeAlarmPattern.lowSoundSeconds)
    private var sounds: [Sound] = []

    private struct Sound {
        let start: Double
        let end: Double
        let bin: Int
        let beep: Bool
    }

    private struct Run {
        let shortest: Double
        let capacity: Int
        var start = -1
        var last = -1
        var bins: [Int]
        var count = 0

        init(capacity: Int, shortest: Double) {
            self.capacity = capacity
            self.shortest = shortest
            bins = [Int](repeating: 0, count: capacity)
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
        }

        func sortedBins() -> [Int] {
            Array(bins[0..<min(count, capacity)]).sorted()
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
        sounds.count + beepRun.bins.count + toneRun.bins.count + lowRun.bins.count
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
        for i in levels.indices { levels[i] = -Double.infinity }
        beepRun.clear()
        toneRun.clear()
        lowRun.clear()
        sounds.removeAll()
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
        let level = 10 * log10(power[bandBin])
        let loudest = levels.max() ?? -Double.infinity
        levels[now % Self.levelFrames] = level
        let beep = isTone(bandBin, floor, Self.prominenceDb) && level > loudest - Self.levelDropDb
        let tone = !beep && isTone(wideBin, floor, Self.prominenceDb) && 10 * log10(power[wideBin]) > loudest - Self.otherToneDropDb
        let low = !beep && isTone(lowBin, lowFloor, Self.lowProminenceDb) && 10 * log10(power[lowBin]) > loudest - Self.otherToneDropDb
        frameNumber += 1
        track(&beepRun, beep, now, bandBin, beeps: true)
        track(&toneRun, tone, now, wideBin, beeps: false)
        track(&lowRun, low, now, lowBin, beeps: false)
        return heardTwoRounds(Double(now) * Self.secondsPerHop)
    }

    private func isTone(_ bin: Int, _ floor: Double, _ prominence: Double) -> Bool {
        10 * log10(power[bin] / floor) > prominence && power[bin] >= power[bin - 1] && power[bin] >= power[bin + 1]
    }

    private func track(_ run: inout Run, _ on: Bool, _ now: Int, _ bin: Int, beeps: Bool) {
        if on {
            run.extend(now, bin)
        } else if run.start >= 0 && now - run.last >= Self.bridgedFrames {
            close(&run, beeps: beeps)
        }
    }

    private func close(_ run: inout Run, beeps: Bool) {
        let frames = run.last - run.start + 1
        let seconds = Double(frames) * Self.secondsPerHop
        let start = Double(run.start) * Self.secondsPerHop
        let steady = beeps && frames <= run.capacity && steadyPitch(run)
        let beep = steady && Self.beepSeconds.contains(seconds)
        if beep || seconds >= run.shortest {
            let sound = Sound(start: start, end: start + seconds, bin: beep ? median(run) : 0, beep: beep)
            var at = sounds.count
            while at > 0 && sounds[at - 1].start > start { at -= 1 }
            sounds.insert(sound, at: at)
        }
        run.clear()
    }

    private func steadyPitch(_ run: Run) -> Bool {
        let bins = run.sortedBins()
        let trim = bins.count / 3
        return Double(bins[bins.count - 1 - trim]) / Double(bins[trim]) <= Self.steadyPitchRatio
    }

    private func median(_ run: Run) -> Int {
        run.sortedBins()[run.count / 2]
    }

    private func heardTwoRounds(_ now: Double) -> Bool {
        while let first = sounds.first, now - first.start > Self.keptSeconds { sounds.removeFirst() }
        guard sounds.count >= 3 else { return false }
        var previous: Sound?
        var previousAt = -1
        for k in 0...(sounds.count - 3) {
            let a = sounds[k]
            let b = sounds[k + 1]
            let c = sounds[k + 2]
            if !a.beep || !b.beep || !c.beep { continue }
            if !Self.spacingSeconds.contains(b.start - a.start) || !Self.spacingSeconds.contains(c.start - b.start) { continue }
            if !Self.gapSeconds.contains(b.start - a.end) || !Self.gapSeconds.contains(c.start - b.end) { continue }
            if !samePitch(a.bin, b.bin, c.bin) { continue }
            let after = k + 3 < sounds.count ? min(sounds[k + 3].start, soundingSince(now)) : soundingSince(now)
            if after - c.start < Self.pauseSeconds { continue }
            if let previous, previousAt + 3 == k, Self.cycleSeconds.contains(a.start - previous.start), samePitch(previous.bin, a.bin, a.bin) {
                sounds.removeAll()
                return true
            }
            previous = a
            previousAt = k
        }
        return false
    }

    private func samePitch(_ a: Int, _ b: Int, _ c: Int) -> Bool {
        Double(max(a, b, c)) / Double(min(a, b, c)) <= Self.samePitchRatio
    }

    private func soundingSince(_ now: Double) -> Double {
        var since = now
        if beepRun.start >= 0 { since = min(since, Double(beepRun.start) * Self.secondsPerHop) }
        if toneRun.start >= 0 { since = min(since, Double(toneRun.start) * Self.secondsPerHop) }
        if lowRun.start >= 0 { since = min(since, Double(lowRun.start) * Self.secondsPerHop) }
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
    private static let samePitchRatio = 1.06
    private static let pauseSeconds = 1.6
    private static let cycleSeconds = 3.2...4.6
    private static let keptSeconds = 14.0
}
