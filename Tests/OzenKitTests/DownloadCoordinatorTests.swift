import Foundation
import Testing
@testable import OzenKit

/// Counts calls and can be awaited up to a threshold, so a test can prove a
/// second `run(for:_:)` call was issued only after the first's operation had
/// genuinely started -- no sleep-based guessing about scheduling order.
private actor Counter {
    private(set) var value = 0
    private var waiters: [(id: UUID, threshold: Int, continuation: CheckedContinuation<Void, Never>)] = []

    func increment() {
        value += 1
        waiters.removeAll { waiter in
            guard value >= waiter.threshold else { return false }
            waiter.continuation.resume()
            return true
        }
    }

    func waitUntilAtLeast(_ threshold: Int) async {
        if value >= threshold { return }
        await withCheckedContinuation { waiters.append((UUID(), threshold, $0)) }
    }

    /// Also ends when the waiting task is cancelled, as a test is once its
    /// time limit runs out: for a count that a call cancelled before it
    /// started never makes, a plain wait held the test, and the whole run
    /// with it, for good.
    func waitUntilAtLeastUnlessCancelled(_ threshold: Int) async {
        if value >= threshold { return }
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled { continuation.resume() } else { waiters.append((id, threshold, continuation)) }
            }
        } onCancel: {
            Task { await self.stopWaiting(id) }
        }
    }

    private func stopWaiting(_ id: UUID) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        waiters.remove(at: index).continuation.resume()
    }
}

/// Lets a test hold an in-flight operation open until every caller meant to
/// join it has actually joined, then release them all at once.
private actor Gate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        waiters.forEach { $0.resume() }
        waiters.removeAll()
    }
}

private final class Checks: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = 0
    var count: Int { lock.withLock { stored } }
    func add() { lock.withLock { stored += 1 } }
}

private struct Failure: Error, Equatable {}

private final class Heard: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Double] = []
    var values: [Double] { lock.withLock { stored } }
    func add(_ value: Double) { lock.withLock { stored.append(value) } }
}

@Suite("DownloadCoordinator")
struct DownloadCoordinatorTests {
    @Test("the check stage reaches the caller that started the download and one that joined it, and ends with the download")
    func checkingReachesEveryone() async throws {
        let coordinator = DownloadCoordinator()
        let url = URL(fileURLWithPath: "/tmp/ozen-test/model-check")
        let runs = Counter()
        let gate = Gate()
        let starter = Checks()
        let joiner = Checks()

        async let first: URL = coordinator.run(for: url, progress: { _ in }, checking: { starter.add() }) { _, checking in
            checking()
            await runs.increment()
            await gate.wait()
            return url
        }
        await runs.waitUntilAtLeast(1)
        #expect(await coordinator.isChecking(for: url))
        async let second: URL = coordinator.run(for: url, progress: { _ in }, checking: { joiner.add() }) { _, _ in url }
        while await coordinator.joinCount < 1 { await Task.yield() }
        await gate.open()
        _ = try await (first, second)

        #expect(starter.count == 1)
        #expect(joiner.count == 1)
        #expect(await coordinator.isChecking(for: url) == false)
    }

    @Test("the bar moving again after the check, as the model compiles, ends the check stage")
    func progressAfterCheckingEndsIt() async throws {
        let coordinator = DownloadCoordinator()
        let url = URL(fileURLWithPath: "/tmp/ozen-test/model-compile")
        let runs = Counter()
        let checked = Gate()
        let gate = Gate()

        async let done: URL = coordinator.run(for: url, progress: { _ in }, checking: {}) { report, checking in
            checking()
            await runs.increment()
            await checked.wait()
            report(0.96)
            await runs.increment()
            await gate.wait()
            return url
        }
        await runs.waitUntilAtLeast(1)
        #expect(await coordinator.isChecking(for: url))
        await checked.open()
        await runs.waitUntilAtLeast(2)
        #expect(await coordinator.isChecking(for: url) == false)
        #expect(await coordinator.progress(for: url) == 0.96)
        await gate.open()
        _ = try await done
    }

    @Test("a second call for the same URL joins the first instead of running its own operation")
    func joinsInFlight() async throws {
        let coordinator = DownloadCoordinator()
        let url = URL(fileURLWithPath: "/tmp/ozen-test/model-a")
        let runs = Counter()
        let gate = Gate()

        async let first: URL = coordinator.run(for: url) {
            await runs.increment()
            await gate.wait()
            return url
        }
        // Only issue the second call once the first's operation has
        // genuinely started, so it's guaranteed to find it already
        // in flight rather than racing to register its own.
        await runs.waitUntilAtLeast(1)
        async let second: URL = coordinator.run(for: url) {
            await runs.increment()
            return url
        }
        // `async let` only starts the second call; opening the gate before
        // it has reached the coordinator lets the first finish, and the
        // second then rightly runs an operation of its own.
        while await coordinator.joinCount < 1 { await Task.yield() }
        await gate.open()

        let (a, b) = try await (first, second)
        #expect(a == url)
        #expect(b == url)
        #expect(await runs.value == 1)
    }

    @Test("calls for different URLs never wait on each other")
    func independentURLsRunConcurrently() async throws {
        let coordinator = DownloadCoordinator()
        let urlA = URL(fileURLWithPath: "/tmp/ozen-test/model-a")
        let urlB = URL(fileURLWithPath: "/tmp/ozen-test/model-b")
        let runs = Counter()
        let gateA = Gate()

        // If B's call had to wait on A's coordinator-wide, this would
        // deadlock: A never opens its gate until B's run is observed.
        async let a: URL = coordinator.run(for: urlA) {
            await runs.increment()
            await gateA.wait()
            return urlA
        }
        await runs.waitUntilAtLeast(1)
        let b = try await coordinator.run(for: urlB) {
            await runs.increment()
            return urlB
        }
        #expect(b == urlB)
        await gateA.open()
        #expect(try await a == urlA)
        #expect(await runs.value == 2)
    }

    @Test("a later call for the same URL, after the first finished, runs its own fresh operation")
    func startsFreshOnceThePriorCallFinished() async throws {
        let coordinator = DownloadCoordinator()
        let url = URL(fileURLWithPath: "/tmp/ozen-test/model-a")
        let runs = Counter()

        _ = try await coordinator.run(for: url) {
            await runs.increment()
            return url
        }
        _ = try await coordinator.run(for: url) {
            await runs.increment()
            return url
        }
        #expect(await runs.value == 2)
    }

    @Test("a joining caller sees the same failure the running operation threw, and a later call gets a fresh attempt")
    func propagatesFailureAndRecovers() async throws {
        let coordinator = DownloadCoordinator()
        let url = URL(fileURLWithPath: "/tmp/ozen-test/model-a")
        let runs = Counter()
        let gate = Gate()

        async let first: URL = coordinator.run(for: url) {
            await runs.increment()
            await gate.wait()
            throw Failure()
        }
        await runs.waitUntilAtLeast(1)
        async let second: URL = coordinator.run(for: url) {
            await runs.increment()
            return url
        }
        while await coordinator.joinCount < 1 { await Task.yield() }
        await gate.open()

        // #expect(throws:) can't capture an `async let` binding directly,
        // so each result is caught by hand instead.
        var firstError: (any Error)?
        do { _ = try await first } catch { firstError = error }
        var secondError: (any Error)?
        do { _ = try await second } catch { secondError = error }
        #expect(firstError is Failure)
        #expect(secondError is Failure)
        #expect(await runs.value == 1)

        // The failed attempt must not be remembered: a retry for the same
        // URL should try again, not replay the old failure forever.
        let recovered = try await coordinator.run(for: url) {
            await runs.increment()
            return url
        }
        #expect(recovered == url)
        #expect(await runs.value == 2)
    }

    @Test("a caller joining a download in flight hears its progress, from where it has got to")
    func joinerHearsProgress() async throws {
        let coordinator = DownloadCoordinator()
        let url = URL(fileURLWithPath: "/tmp/ozen-test/model-progress")
        let started = Counter()
        let gate = Gate()
        let first = Heard()
        let joined = Heard()

        async let a: URL = coordinator.run(for: url, progress: { first.add($0) }) { report in
            report(0.4)
            await started.increment()
            await gate.wait()
            report(0.9)
            return url
        }
        await started.waitUntilAtLeast(1)
        async let b: URL = coordinator.run(for: url, progress: { joined.add($0) }) { _ in url }
        while await coordinator.joinCount < 1 { await Task.yield() }
        await gate.open()

        _ = try await (a, b)
        #expect(first.values == [0.4, 0.9])
        #expect(joined.values == [0.4, 0.9])
    }

    @Test("a download left running after its captions stopped is stopped for good before a delete goes ahead", .timeLimit(.minutes(1)))
    func cancelWaitsForTheEnd() async throws {
        let coordinator = DownloadCoordinator()
        let url = URL(fileURLWithPath: "/tmp/ozen-test/model-cancel")
        let started = Counter()
        let ended = Counter()

        let captions = Task {
            try await coordinator.run(for: url) {
                await started.increment()
                while !Task.isCancelled { await Task.yield() }
                // Closing the file it was writing takes a moment, and
                // cancelling doesn't hurry it.
                await withCheckedContinuation { done in
                    DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { done.resume() }
                }
                await ended.increment()
                throw CancellationError()
            }
        }
        await started.waitUntilAtLeast(1)
        captions.cancel()

        await coordinator.cancel(for: url)
        #expect(await ended.value == 1)
        await #expect(throws: CancellationError.self) { try await captions.value }
        #expect(try await coordinator.run(for: url) { url } == url)
    }

    @Test("a download asked for again right after one was stopped (the model deleted and fetched anew) runs on its own", .timeLimit(.minutes(1)))
    func runRightAfterCancel() async throws {
        let url = URL(fileURLWithPath: "/tmp/ozen-test/model-again")
        var joinedTheStoppedOne = 0
        for _ in 0..<100 {
            let coordinator = DownloadCoordinator()
            let started = Counter()
            let stopped = Task {
                try await coordinator.run(for: url) {
                    await started.increment()
                    while !Task.isCancelled { await Task.yield() }
                    throw CancellationError()
                }
            }
            await started.waitUntilAtLeast(1)
            await coordinator.cancel(for: url)
            do { _ = try await coordinator.run(for: url) { url } } catch { joinedTheStoppedOne += 1 }
            _ = try? await stopped.value
        }
        #expect(joinedTheStoppedOne == 0, "joined the stopped download \(joinedTheStoppedOne) times in 100")
    }

    @Test("the stopped download ending late doesn't forget the one that replaced it", .timeLimit(.minutes(1)))
    func lateEndKeepsTheReplacement() async throws {
        let url = URL(fileURLWithPath: "/tmp/ozen-test/model-replaced")
        var forgotten = 0
        for _ in 0..<100 {
            let coordinator = DownloadCoordinator()
            let started = Counter()
            let replacement = Gate()
            let stopped = Task {
                try await coordinator.run(for: url) {
                    await started.increment()
                    while !Task.isCancelled { await Task.yield() }
                    throw CancellationError()
                }
            }
            await started.waitUntilAtLeast(1)
            await coordinator.cancel(for: url)
            async let fresh: URL = coordinator.run(for: url) {
                await started.increment()
                await replacement.wait()
                return url
            }
            // Past its time limit the test is cancelled and the replacement
            // may never start. The stopped one has ended by now, and the
            // open gate lets a replacement that did start end too, so
            // nothing is left running when the test stops here.
            await started.waitUntilAtLeastUnlessCancelled(2)
            guard !Task.isCancelled else {
                await replacement.open()
                throw CancellationError()
            }
            _ = try? await stopped.value
            if await coordinator.progress(for: url) == nil { forgotten += 1 }
            await replacement.open()
            _ = try await fresh
        }
        #expect(forgotten == 0, "the running download was forgotten \(forgotten) times in 100")
    }

    @Test("a download's progress can be read while it runs, and nothing once it has ended")
    func progressWhileRunning() async throws {
        let coordinator = DownloadCoordinator()
        let url = URL(fileURLWithPath: "/tmp/ozen-test/model-progress-read")
        let steps = Counter()
        let first = Gate()
        let second = Gate()
        #expect(await coordinator.progress(for: url) == nil)

        async let done: URL = coordinator.run(for: url, progress: { _ in }) { report in
            await steps.increment()
            await first.wait()
            report(0.4)
            await steps.increment()
            await second.wait()
            return url
        }
        await steps.waitUntilAtLeast(1)
        #expect(await coordinator.progress(for: url) == 0)
        await first.open()
        await steps.waitUntilAtLeast(2)
        #expect(await coordinator.progress(for: url) == 0.4)
        await second.open()
        _ = try await done
        #expect(await coordinator.progress(for: url) == nil)
    }

    @Test("stopping a download that isn't running does nothing")
    func cancelNothing() async {
        await DownloadCoordinator().cancel(for: URL(fileURLWithPath: "/tmp/ozen-test/model-idle"))
    }
    @Test("a caller already cancelled when it asks starts no download")
    func cancelledCallerStartsNothing() async {
        let coordinator = DownloadCoordinator()
        let url = URL(fileURLWithPath: "/tmp/ozen-test/model-cancelled-caller")
        let runs = Checks()
        let go = Gate()

        let caller = Task { () -> Bool in
            await go.wait()
            do {
                _ = try await coordinator.run(for: url) {
                    runs.add()
                    return url
                }
                return false
            } catch is CancellationError {
                return true
            } catch {
                return false
            }
        }
        caller.cancel()
        await go.open()
        #expect(await caller.value, "the cancelled caller was not refused")
        #expect(runs.count == 0, "a download started for a caller that was already cancelled")
        #expect(await coordinator.progress(for: url) == nil)
    }
}
