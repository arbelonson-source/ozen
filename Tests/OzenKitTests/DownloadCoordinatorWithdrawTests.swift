import Foundation
import Testing
@testable import OzenKit

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = false
    var isSet: Bool { lock.withLock { stored } }
    func set() { lock.withLock { stored = true } }
}

private actor Entered {
    private var count = 0
    private var waiters: [(Int, CheckedContinuation<Void, Never>)] = []

    func enter() {
        count += 1
        waiters.removeAll { threshold, continuation in
            guard count >= threshold else { return false }
            continuation.resume()
            return true
        }
    }

    func waitFor(_ threshold: Int) async {
        if count >= threshold { return }
        await withCheckedContinuation { waiters.append((threshold, $0)) }
    }
}

@Suite("DownloadCoordinator withdrawals")
struct DownloadCoordinatorWithdrawTests {
    private let url = URL(fileURLWithPath: "/tmp/ozen-test/model-withdraw")

    private func operation(_ stopped: Flag, _ entered: Entered) -> @Sendable (@escaping @Sendable (Double) -> Void, @escaping @Sendable () -> Void) async throws -> URL {
        { [url] _, _ in
            await entered.enter()
            do {
                try await Task.sleep(for: .seconds(30))
            } catch {
                stopped.set()
                throw error
            }
            return url
        }
    }

    @Test("the only caller leaving ends the download")
    func lastCallerWithdrawing() async {
        let coordinator = DownloadCoordinator()
        let stopped = Flag()
        let entered = Entered()
        let run = Task { try await coordinator.run(for: url, owner: "captions", progress: { _ in }, checking: {}, operation(stopped, entered)) }
        await entered.waitFor(1)
        await coordinator.withdraw(for: url, owner: "captions")
        _ = try? await run.value
        #expect(stopped.isSet, "the download went on with nobody left to want it")
        #expect(await coordinator.progress(for: url) == nil)
    }

    @Test("a caller leaving does not end a download another caller started or joined")
    func otherCallerKeepsTheDownload() async {
        let coordinator = DownloadCoordinator()
        let stopped = Flag()
        let entered = Entered()
        let settings = Task { try await coordinator.run(for: url, owner: "settings", progress: { _ in }, checking: {}, operation(stopped, entered)) }
        await entered.waitFor(1)
        let captions = Task { try await coordinator.run(for: url, owner: "captions", progress: { _ in }, checking: {}, operation(stopped, entered)) }
        while await coordinator.joinCount < 1 { try? await Task.sleep(for: .milliseconds(5)) }
        await coordinator.withdraw(for: url, owner: "captions")
        try? await Task.sleep(for: .milliseconds(200))
        #expect(!stopped.isSet, "the other caller's download was ended")
        #expect(await coordinator.progress(for: url) != nil)
        await coordinator.withdraw(for: url, owner: "settings")
        _ = try? await settings.value
        _ = try? await captions.value
        #expect(stopped.isSet)
    }

    @Test("a caller that never named itself keeps the download alive against a withdrawal")
    func unnamedCallerKeepsTheDownload() async {
        let coordinator = DownloadCoordinator()
        let stopped = Flag()
        let entered = Entered()
        let unnamed = Task { try await coordinator.run(for: url, progress: { _ in }, checking: {}, operation(stopped, entered)) }
        await entered.waitFor(1)
        let captions = Task { try await coordinator.run(for: url, owner: "captions", progress: { _ in }, checking: {}, operation(stopped, entered)) }
        while await coordinator.joinCount < 1 { try? await Task.sleep(for: .milliseconds(5)) }
        await coordinator.withdraw(for: url, owner: "captions")
        try? await Task.sleep(for: .milliseconds(200))
        #expect(!stopped.isSet)
        await coordinator.cancel(for: url)
        _ = try? await unnamed.value
        _ = try? await captions.value
        #expect(stopped.isSet)
    }
}

private actor Transfers {
    private(set) var names: [String] = []
    private(set) var most = 0
    private var live = 0
    private var ends: [AsyncThrowingStream<Void, any Error>.Continuation] = []
    private var waiters: [(Int, CheckedContinuation<Void, Never>)] = []
    private var holding = false
    private var held: [CheckedContinuation<Void, Never>] = []

    func begin(_ name: String, _ end: AsyncThrowingStream<Void, any Error>.Continuation) {
        names.append(name)
        ends.append(end)
        live += 1
        most = max(most, live)
        waiters.removeAll { threshold, continuation in
            guard names.count >= threshold else { return false }
            continuation.resume()
            return true
        }
    }

    func ended() async {
        if holding { await withCheckedContinuation { held.append($0) } }
        live -= 1
    }

    func waitFor(_ threshold: Int) async {
        if names.count >= threshold { return }
        await withCheckedContinuation { waiters.append((threshold, $0)) }
    }

    func finish(_ index: Int, throwing error: (any Error)? = nil) {
        ends[index].finish(throwing: error)
    }

    func holdEndings() { holding = true }

    func releaseEndings() {
        holding = false
        held.forEach { $0.resume() }
        held.removeAll()
    }
}

private final class Reports: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Double] = []
    var values: [Double] { lock.withLock { stored } }
    func add(_ value: Double) { lock.withLock { stored.append(value) } }
}

@Suite("DownloadCoordinator mobile data permission")
struct DownloadCoordinatorPermissionTests {
    private let url = URL(fileURLWithPath: "/tmp/ozen-test/model-permission")

    private func ask(
        _ coordinator: DownloadCoordinator, _ log: Transfers, as name: String,
        permitted: @escaping @Sendable () -> Bool, fraction: Double = 0, reports: Reports = Reports()
    ) -> Task<URL, any Error> {
        Task { [url] in
            try await coordinator.run(
                for: url, owner: name, permitted: permitted, progress: { reports.add($0) }, checking: {}
            ) { report, _ in
                let (stream, end) = AsyncThrowingStream.makeStream(of: Void.self)
                report(fraction)
                await log.begin(name, end)
                do {
                    for try await _ in stream {}
                    try Task.checkCancellation()
                } catch {
                    await log.ended()
                    throw error
                }
                await log.ended()
                return url
            }
        }
    }

    private func joined(_ coordinator: DownloadCoordinator, _ count: Int) async {
        while await coordinator.joinCount < count { await Task.yield() }
    }

    @Test("a restricted caller joining, or one of two permitted callers leaving, does not interrupt the transfer", .timeLimit(.minutes(1)))
    func permittedTransferGoesOn() async throws {
        let coordinator = DownloadCoordinator()
        let log = Transfers()
        let first = ask(coordinator, log, as: "mobile", permitted: { true })
        await log.waitFor(1)
        let wifi = ask(coordinator, log, as: "wifi", permitted: { false })
        await joined(coordinator, 1)
        let second = ask(coordinator, log, as: "second", permitted: { true })
        await joined(coordinator, 2)

        await coordinator.withdraw(for: url, owner: "mobile")
        await #expect(throws: CancellationError.self) { try await first.value }
        await log.finish(0)

        #expect(try await wifi.value == url)
        #expect(try await second.value == url)
        #expect(await log.names == ["mobile"])
    }

    @Test("the last permitted caller leaving ends its transfer, and the restricted one starts its own after it", .timeLimit(.minutes(1)))
    func restrictedCallerStartsAgain() async throws {
        let coordinator = DownloadCoordinator()
        let log = Transfers()
        let reports = Reports()
        let mobile = ask(coordinator, log, as: "mobile", permitted: { true }, fraction: 0.1)
        await log.waitFor(1)
        let wifi = ask(coordinator, log, as: "wifi", permitted: { false }, fraction: 0.2, reports: reports)
        await joined(coordinator, 1)

        await coordinator.withdraw(for: url, owner: "mobile")
        await #expect(throws: CancellationError.self) { try await mobile.value }
        await log.waitFor(2)
        await log.finish(1, throwing: CellularDownloadStopped())

        await #expect(throws: CellularDownloadStopped.self) { try await wifi.value }
        #expect(await log.names == ["mobile", "wifi"])
        #expect(await log.most == 1)
        #expect(reports.values == [0.1, 0.2])
        #expect(await coordinator.progress(for: url) == nil)
    }

    @Test("an approval given after switch-off completes after the older restricted transfer is stopped", .timeLimit(.minutes(1)))
    func newApprovalStartsAgain() async throws {
        let coordinator = DownloadCoordinator()
        let log = Transfers()
        let policy = CellularDownloadPolicy()
        let oldMark = policy.mark
        policy.revoke()
        let newMark = policy.mark
        let old = ask(coordinator, log, as: "old", permitted: { !policy.isRevoked(since: oldMark) })
        await log.waitFor(1)
        let new = ask(coordinator, log, as: "new", permitted: { !policy.isRevoked(since: newMark) })
        await joined(coordinator, 1)

        await log.finish(0, throwing: CellularDownloadStopped())
        await #expect(throws: CellularDownloadStopped.self) { try await old.value }
        await log.waitFor(2)
        await log.finish(1)

        #expect(try await new.value == url)
        #expect(await log.names == ["old", "new"])
        #expect(await log.most == 1)
    }

    @Test("after switch-off neither an earlier approval nor a restricted caller starts again", .timeLimit(.minutes(1)))
    func switchOffStartsNothing() async {
        let coordinator = DownloadCoordinator()
        let log = Transfers()
        let policy = CellularDownloadPolicy()
        let mark = policy.mark
        let mobile = ask(coordinator, log, as: "mobile", permitted: { !policy.isRevoked(since: mark) })
        await log.waitFor(1)
        let earlier = ask(coordinator, log, as: "earlier", permitted: { !policy.isRevoked(since: mark) })
        await joined(coordinator, 1)
        let wifi = ask(coordinator, log, as: "wifi", permitted: { false })
        await joined(coordinator, 2)

        policy.revoke()
        await log.finish(0, throwing: CellularDownloadStopped())

        await #expect(throws: CellularDownloadStopped.self) { try await mobile.value }
        await #expect(throws: CellularDownloadStopped.self) { try await earlier.value }
        await #expect(throws: CellularDownloadStopped.self) { try await wifi.value }
        #expect(await log.names == ["mobile"])
    }

    @Test("an explicit cancel ends every caller and starts nothing again", .timeLimit(.minutes(1)))
    func cancelStartsNothing() async {
        let coordinator = DownloadCoordinator()
        let log = Transfers()
        let mobile = ask(coordinator, log, as: "mobile", permitted: { true })
        await log.waitFor(1)
        let wifi = ask(coordinator, log, as: "wifi", permitted: { false })
        await joined(coordinator, 1)

        await coordinator.cancel(for: url)

        await #expect(throws: CancellationError.self) { try await mobile.value }
        await #expect(throws: CancellationError.self) { try await wifi.value }
        #expect(await log.names == ["mobile"])
        #expect(await coordinator.progress(for: url) == nil)
    }

    @Test("a cancel while the permitted transfer is still ending stops the restricted caller from starting", .timeLimit(.minutes(1)))
    func cancelDuringHandover() async {
        let coordinator = DownloadCoordinator()
        let log = Transfers()
        let mobile = ask(coordinator, log, as: "mobile", permitted: { true })
        await log.waitFor(1)
        let wifi = ask(coordinator, log, as: "wifi", permitted: { false })
        await joined(coordinator, 1)
        await log.holdEndings()

        let withdrawal = Task { [url] in await coordinator.withdraw(for: url, owner: "mobile") }
        await #expect(throws: CancellationError.self) { try await mobile.value }
        #expect(await coordinator.progress(for: url) != nil)
        #expect(await log.names == ["mobile"])
        let cancel = Task { [url] in await coordinator.cancel(for: url) }
        while await coordinator.progress(for: url) != nil { await Task.yield() }
        await log.releaseEndings()
        await withdrawal.value
        await cancel.value

        await #expect(throws: CancellationError.self) { try await wifi.value }
        #expect(await log.names == ["mobile"])
    }
}
