import Foundation
import Testing
@testable import OzenKit

@MainActor
private final class FakeLight: TorchLight {
    var calls: [Bool] = []
    var refuses = false
    var isLit = false
    var offFailures = 0

    func set(_ on: Bool) -> Bool {
        calls.append(on)
        if on && refuses { return false }
        if !on && offFailures > 0 {
            offFailures -= 1
            return false
        }
        isLit = on
        return true
    }
}

@MainActor
private final class Clock {
    var waits: [Double] = []
    func sleep(_ seconds: Double) async throws {
        waits.append(seconds)
        try Task.checkCancellation()
    }
}

@MainActor
private final class Held {
    var waits: [Double] = []
    func sleep(_ seconds: Double) async throws {
        waits.append(seconds)
        var never = AsyncStream<Void> { _ in }.makeAsyncIterator()
        _ = await never.next()
        try Task.checkCancellation()
    }
}

@MainActor
private func yieldUntil(_ condition: () -> Bool) async {
    for _ in 0..<10_000 where !condition() { await Task.yield() }
}

@Suite("TorchFlash")
@MainActor
struct TorchFlashTests {
    @Test("an emergency blinks eight times, the door's rhythm and a name twice as short ones; everyday sounds never")
    func pattern() throws {
        let critical = try #require(TorchFlash.pattern(for: .critical, reduceMotion: false))
        #expect(critical == Array(repeating: TorchFlash.Step(onSeconds: 0.7, offSeconds: 0.5), count: 8))
        let high = try #require(TorchFlash.pattern(for: .high, reduceMotion: false))
        #expect(high.count == 8)
        #expect(high.prefix(2) == [TorchFlash.Step(onSeconds: 0.2, offSeconds: 0.3), TorchFlash.Step(onSeconds: 0.2, offSeconds: 1.8)])
        #expect(TorchFlash.pattern(for: .medium, reduceMotion: false) == nil)
        #expect(TorchFlash.pattern(for: .low, reduceMotion: true) == nil)
    }

    @Test("with reduce motion the light blinks slowly and only a few times")
    func reducedMotion() throws {
        #expect(try #require(TorchFlash.pattern(for: .critical, reduceMotion: true)) == Array(repeating: TorchFlash.Step(onSeconds: 2, offSeconds: 1.5), count: 3))
        #expect(try #require(TorchFlash.pattern(for: .high, reduceMotion: true)).count == 2)
    }

    @Test("no pattern blinks faster than the seizure guideline")
    func slowEnough() {
        for importance in SoundEvent.Importance.allCases {
            for reduceMotion in [false, true] {
                for step in TorchFlash.pattern(for: importance, reduceMotion: reduceMotion) ?? [] {
                    #expect(1 / (step.onSeconds + step.offSeconds) < AlertFlash.maximumFlashesPerSecond)
                }
            }
        }
    }

    @Test("only a switched-on light flashes, and only for an emergency")
    func shouldFlash() {
        #expect(TorchFlash.shouldFlash(isOn: true, importance: .critical))
        #expect(!TorchFlash.shouldFlash(isOn: false, importance: .critical))
        #expect(!TorchFlash.shouldFlash(isOn: true, importance: .high))
        #expect(!TorchFlash.shouldFlash(isOn: true, importance: .medium))
    }

    @Test("the light follows the pattern exactly and ends dark")
    func runnerFollowsPattern() async {
        let light = FakeLight()
        let clock = Clock()
        let runner = TorchRunner(light: light, sleep: clock.sleep)
        let steps = [TorchFlash.Step(onSeconds: 0.2, offSeconds: 0.3), TorchFlash.Step(onSeconds: 0.2, offSeconds: 1.8)]
        #expect(runner.run(steps, importance: .high))
        await runner.finished()
        #expect(light.calls == [true, false, true, false])
        #expect(clock.waits == [0.2, 0.3, 0.2, 1.8])
        #expect(!light.isLit)
        #expect(!runner.isRunning)
    }

    @Test("a light that is busy or missing is reported and the screen flash is left to carry the alert")
    func refusedFallsBack() async {
        let light = FakeLight()
        light.refuses = true
        var refusals = 0
        let runner = TorchRunner(light: light, sleep: Clock().sleep)
        #expect(runner.run([TorchFlash.Step(onSeconds: 0.7, offSeconds: 0.5)], importance: .critical, onRefused: { refusals += 1 }))
        await runner.finished()
        #expect(refusals == 1)
        #expect(light.calls == [true])
        #expect(!light.isLit)
    }

    @Test("stopping while lit turns the light off", .timeLimit(.minutes(1)))
    func stopWhileLit() async {
        let light = FakeLight()
        let held = Held()
        let runner = TorchRunner(light: light, sleep: held.sleep)
        _ = runner.run([TorchFlash.Step(onSeconds: 5, offSeconds: 5)], importance: .critical)
        await yieldUntil { light.isLit }
        #expect(light.isLit)
        runner.stop()
        await runner.finished()
        #expect(!light.isLit)
    }

    @Test("a failed switch-off is tried again, so the light is not left on")
    func failedOffRetries() async {
        let light = FakeLight()
        light.offFailures = 2
        let runner = TorchRunner(light: light, sleep: Clock().sleep)
        _ = runner.run([TorchFlash.Step(onSeconds: 0.7, offSeconds: 0.5)], importance: .critical)
        await runner.finished()
        #expect(!light.isLit)
    }

    @Test("a switch-off that keeps failing is still tried again when the pattern ends")
    func failedOffKeepsOwnership() async {
        let light = FakeLight()
        light.offFailures = 4
        let runner = TorchRunner(light: light, sleep: Clock().sleep)
        _ = runner.run([TorchFlash.Step(onSeconds: 0.7, offSeconds: 0.5)], importance: .critical)
        await runner.finished()
        #expect(!light.isLit)
    }

    @Test("stop turns the light off at once, without waiting for the pattern's task to run", .timeLimit(.minutes(1)))
    func stopIsImmediate() async {
        let light = FakeLight()
        let held = Held()
        let runner = TorchRunner(light: light, sleep: held.sleep)
        _ = runner.run([TorchFlash.Step(onSeconds: 5, offSeconds: 5)], importance: .critical)
        await yieldUntil { light.isLit }
        #expect(light.isLit)
        runner.stop()
        #expect(!light.isLit)
        await runner.finished()
    }

    @Test("stopping before the first step ends the pattern at once and the light is never switched on", .timeLimit(.minutes(1)))
    func stopBeforeFirstStep() async {
        let light = FakeLight()
        let held = Held()
        let runner = TorchRunner(light: light, sleep: held.sleep)
        _ = runner.run(Array(repeating: TorchFlash.Step(onSeconds: 60, offSeconds: 60), count: 8), importance: .critical)
        runner.stop()
        await runner.finished()
        #expect(!light.calls.contains(true))
        #expect(held.waits.isEmpty)
        #expect(!light.isLit)
        #expect(!runner.isRunning)
    }

    @Test("stopping in the middle of a long pattern ends all of it at once, without starting the next step", .timeLimit(.minutes(1)))
    func stopMidPattern() async {
        let light = FakeLight()
        let held = Held()
        let runner = TorchRunner(light: light, sleep: held.sleep)
        _ = runner.run(Array(repeating: TorchFlash.Step(onSeconds: 60, offSeconds: 60), count: 8), importance: .critical)
        await yieldUntil { held.waits.count == 1 }
        runner.stop()
        await runner.finished()
        #expect(held.waits == [60])
        #expect(light.calls.filter { $0 }.count == 1)
        #expect(!light.isLit)
        #expect(!runner.isRunning)
    }

    @Test("a door heard during an emergency's flashing doesn't cut it short, but another emergency does", .timeLimit(.minutes(1)))
    func takeover() async {
        let light = FakeLight()
        let held = Held()
        let runner = TorchRunner(light: light, sleep: held.sleep)
        let step = [TorchFlash.Step(onSeconds: 5, offSeconds: 5)]
        #expect(runner.run(step, importance: .critical))
        await yieldUntil { light.isLit }
        #expect(!runner.run(step, importance: .high))
        #expect(runner.run(step, importance: .critical))
        runner.stop()
        await runner.finished()
        #expect(!light.isLit)
    }

    @Test("the switch is off until the person turns it on, and old saved settings load with it off")
    func setting() throws {
        #expect(AppSettings.default.flashCameraLight == false)
        let old = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(old.flashCameraLight == false)
        var on = AppSettings.default
        on.flashCameraLight = true
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(on))
        #expect(back.flashCameraLight)
    }

    @Test("the camera light never starts while the app is off the screen")
    func noFlashWhileAway() {
        #expect(TorchFlash.mayFlash(isOn: true, appIsActive: true))
        #expect(!TorchFlash.mayFlash(isOn: true, appIsActive: false))
        #expect(!TorchFlash.mayFlash(isOn: false, appIsActive: true))
    }
}
