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
