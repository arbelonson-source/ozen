import Testing
@testable import OzenKit

@Suite("Audio stall watchdog")
struct AudioStallWatchdogTests {
    @Test("the stall window is rounded up to whole ticks")
    func ticksFromSeconds() {
        #expect(AudioStallWatchdog(stallSeconds: 6).stallTicks == 24)
        #expect(AudioStallWatchdog(stallSeconds: 0.3).stallTicks == 2)
        #expect(AudioStallWatchdog(stallSeconds: 0).stallTicks == 1)
    }

    @Test("it fires on the tick that completes the window, and only once")
    func firesOnce() {
        var watchdog = AudioStallWatchdog(stallSeconds: 0.75)
        var fired: [Bool] = []
        for _ in 0..<6 {
            fired.append(watchdog.tick(chunksReceived: 10, systemInterrupted: false))
        }
        // First tick records the count; then three quiet ticks make a stall.
        #expect(fired == [false, false, false, true, false, false])
    }

    @Test("any new chunk starts the count over")
    func newAudioResets() {
        var watchdog = AudioStallWatchdog(stallSeconds: 0.75)
        var count = 0
        for _ in 0..<20 {
            count += 1
            _ = watchdog.tick(chunksReceived: count, systemInterrupted: false)
            _ = watchdog.tick(chunksReceived: count, systemInterrupted: false)
            let fired = watchdog.tick(chunksReceived: count, systemInterrupted: false)
            #expect(fired == false)
        }
    }

    @Test("a phone call holding the audio session is not a stall, and the count restarts after it")
    func interruptionIsNotAStall() {
        var watchdog = AudioStallWatchdog(stallSeconds: 0.75)
        _ = watchdog.tick(chunksReceived: 5, systemInterrupted: false)
        _ = watchdog.tick(chunksReceived: 5, systemInterrupted: false)
        var duringCall: [Bool] = []
        for _ in 0..<40 {
            duringCall.append(watchdog.tick(chunksReceived: 5, systemInterrupted: true))
        }
        #expect(!duringCall.contains(true))
        // The window starts when the call ends: three quiet ticks after it.
        var afterCall: [Bool] = []
        for _ in 0..<4 {
            afterCall.append(watchdog.tick(chunksReceived: 5, systemInterrupted: false))
        }
        #expect(afterCall == [false, false, true, false])
    }

    @Test("reset forgets earlier quiet ticks")
    func resetForgets() {
        var watchdog = AudioStallWatchdog(stallSeconds: 0.5)
        _ = watchdog.tick(chunksReceived: 1, systemInterrupted: false)
        _ = watchdog.tick(chunksReceived: 1, systemInterrupted: false)
        watchdog.reset()
        var fired: [Bool] = []
        for _ in 0..<3 {
            fired.append(watchdog.tick(chunksReceived: 1, systemInterrupted: false))
        }
        #expect(fired == [false, false, true])
    }

    @Test("a disabled watchdog never fires")
    func disabled() {
        var watchdog = AudioStallWatchdog.disabled
        var fired = false
        for _ in 0..<1_000 {
            fired = watchdog.tick(chunksReceived: 0, systemInterrupted: false) || fired
        }
        #expect(fired == false)
    }
}

@Suite("Audio stall watchdog, exact zeros")
struct AudioStallWatchdogSilenceTests {
    private let second = [Float](repeating: 0, count: 16_000)

    @Test("eight seconds of exact zeros are silent, seven are not")
    func eightSecondsOfZeros() {
        var watchdog = AudioStallWatchdog(stallSeconds: 6, silenceSeconds: 8)
        for _ in 0..<7 { watchdog.heard(second, systemInterrupted: false) }
        #expect(!watchdog.isSilent)
        watchdog.heard(second, systemInterrupted: false)
        #expect(watchdog.isSilent)
        #expect(watchdog.silenceSeconds == 8)
    }

    @Test("one sample that is not zero starts the count over")
    func realAudioResets() {
        var watchdog = AudioStallWatchdog(stallSeconds: 6, silenceSeconds: 8)
        for _ in 0..<7 { watchdog.heard(second, systemInterrupted: false) }
        var noisy = second
        noisy[100] = 0.0001
        watchdog.heard(noisy, systemInterrupted: false)
        for _ in 0..<7 { watchdog.heard(second, systemInterrupted: false) }
        #expect(!watchdog.isSilent)
    }

    @Test("zeros before a phone call are not added to zeros after it")
    func callForgetsEarlierZeros() {
        var watchdog = AudioStallWatchdog(stallSeconds: 6, silenceSeconds: 8)
        for _ in 0..<7 { watchdog.heard(second, systemInterrupted: false) }
        watchdog.heard(second, systemInterrupted: true)
        for _ in 0..<2 { watchdog.heard(second, systemInterrupted: false) }
        #expect(!watchdog.isSilent)
        for _ in 0..<6 { watchdog.heard(second, systemInterrupted: false) }
        #expect(watchdog.isSilent)
    }

    @Test("a call that pauses the microphone entirely still forgets the zeros before it")
    func tickDuringCallForgets() {
        var watchdog = AudioStallWatchdog(stallSeconds: 6, silenceSeconds: 8)
        for _ in 0..<7 { watchdog.heard(second, systemInterrupted: false) }
        _ = watchdog.tick(chunksReceived: 7, systemInterrupted: true)
        watchdog.heard(second, systemInterrupted: false)
        #expect(!watchdog.isSilent)
    }

    @Test("reset forgets the zeros, and a disabled watchdog is never silent")
    func resetAndDisabled() {
        var watchdog = AudioStallWatchdog(stallSeconds: 6, silenceSeconds: 8)
        for _ in 0..<9 { watchdog.heard(second, systemInterrupted: false) }
        #expect(watchdog.isSilent)
        watchdog.reset()
        #expect(!watchdog.isSilent)
        var off = AudioStallWatchdog.disabled
        for _ in 0..<20 { off.heard(second, systemInterrupted: false) }
        #expect(!off.isSilent)
    }
}

@Suite("Audio stall watchdog with a longer tick")
struct AudioStallWatchdogLongTickTests {
    @Test("four ticks of elapsed time count as four, and the stall is reported once, on the call that crosses the limit")
    func countsElapsedTicks() {
        var watchdog = AudioStallWatchdog(stallSeconds: 6)
        var fired: [Bool] = []
        for _ in 0..<9 {
            fired.append(watchdog.tick(chunksReceived: 3, systemInterrupted: false, elapsedTicks: 4))
        }
        #expect(fired == [false, false, false, false, false, false, true, false, false])
    }

    @Test("switching between one-tick and four-tick calls mid-stall neither reports early nor misses the stall")
    func mixedRhythm() {
        var watchdog = AudioStallWatchdog(stallSeconds: 6)
        _ = watchdog.tick(chunksReceived: 1, systemInterrupted: false, elapsedTicks: 4)
        var quarterTicks = 0
        var firedAt: Int?
        let rhythm = [4, 4, 1, 1, 1, 1, 1, 1, 4, 4, 4, 4, 4, 4]
        for step in rhythm where firedAt == nil {
            quarterTicks += step
            if watchdog.tick(chunksReceived: 1, systemInterrupted: false, elapsedTicks: step) { firedAt = quarterTicks }
        }
        #expect(firedAt != nil)
        #expect(firedAt! >= 24)
        #expect(firedAt! < 24 + 4)
    }

    @Test("a call that covers no time never completes a stall, and elapsed time converts to whole ticks")
    func zeroAndConversion() {
        var watchdog = AudioStallWatchdog(stallSeconds: 0.5)
        _ = watchdog.tick(chunksReceived: 1, systemInterrupted: false, elapsedTicks: 0)
        #expect(watchdog.tick(chunksReceived: 1, systemInterrupted: false, elapsedTicks: 0) == false)
        #expect(watchdog.ticks(forElapsed: 1.0) == 4)
        #expect(watchdog.ticks(forElapsed: 0.49) == 1)
        #expect(watchdog.ticks(forElapsed: -1) == 0)
    }
}
