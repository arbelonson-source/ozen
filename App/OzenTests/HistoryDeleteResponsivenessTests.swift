import Foundation
import os
import Testing
@testable import OzenKit
@testable import Ozen

@MainActor
struct HistoryDeleteResponsivenessTests {
    @Test func refusedDeleteKeepsSavingToSameConversation() async throws {
        let disk = FileManager.default
        let root = disk.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? disk.removeItem(at: root) }
        let folder = root.appendingPathComponent("history")
        let history = TranscriptHistoryStore(directoryURL: folder)
        let engine = FakeEngine()
        let vm = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: root.appendingPathComponent("settings.json")),
            pipeline: CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder()),
            historyStore: history
        )
        await vm.start()
        let now = Date().timeIntervalSince1970
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "Before", isFinal: true, timestamp: now))
        try #require(await eventually(within: .seconds(3)) { vm.segments.count == 1 })
        vm.persistHistory(ended: false)
        let id = try #require(history.listSummaries().first?.id)
        try disk.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        defer { try? disk.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
        do {
            try await vm.deleteConversation(id: id)
            Issue.record("A read-only directory allowed deletion")
        } catch {}
        try disk.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "After", isFinal: true, timestamp: now + 1))
        try #require(await eventually(within: .seconds(3)) { vm.segments.count == 2 })
        vm.persistHistory(ended: false)
        #expect(history.load(id: id)?.segments.map(\.text) == ["Before", "After"])
    }

    @Test func captionsAndAutosaveDuringDeletion() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let reading = OSAllocatedUnfairLock(initialState: false)
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let history = TranscriptHistoryStore(directoryURL: root.appendingPathComponent("history")) {
            let first = reading.withLock { value in
                defer { value = true }
                return !value
            }
            if first {
                #expect(release.wait(timeout: .now() + 5) == .success)
            }
            return Date()
        }
        let engine = FakeEngine()
        let vm = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: root.appendingPathComponent("settings.json")),
            pipeline: CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder()),
            historyStore: history,
            journal: SessionJournal(fileURL: root.appendingPathComponent("events"))
        )
        await vm.start()
        let now = Date().timeIntervalSince1970
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "Before", isFinal: true, timestamp: now))
        try #require(await eventually(within: .seconds(3)) { vm.segments.count == 1 })
        vm.persistHistory(ended: false)
        let id = try #require(history.listSummaries().first?.id)
        let deletion = Task { try await vm.deleteConversation(id: id) }
        try #require(await eventually(within: .seconds(3)) { reading.withLock { $0 } })
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "After", isFinal: true, timestamp: now + 1))
        try #require(await eventually(within: .seconds(3)) { vm.segments.count == 2 })
        vm.persistHistory(ended: false, inBackground: true)
        release.signal()
        try await deletion.value
        vm.persistHistory(ended: false)
        #expect(history.load(id: id) == nil)
        #expect(history.listSummaries().map(\.preview) == ["After"])
    }
}

extension HistoryDeleteResponsivenessTests {
    private func duringRefusedDeletion(
        _ action: @MainActor (LiveCaptionViewModel, UUID, DispatchSemaphore) async -> Void
    ) async throws -> [String]? {
        let disk = FileManager.default
        let root = disk.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? disk.removeItem(at: root) }
        let folder = root.appendingPathComponent("history")
        let reading = OSAllocatedUnfairLock(initialState: false)
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let history = TranscriptHistoryStore(directoryURL: folder) {
            let first = reading.withLock { value in
                defer { value = true }
                return !value
            }
            if first { #expect(release.wait(timeout: .now() + 5) == .success) }
            return Date()
        }
        let engine = FakeEngine()
        let vm = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: root.appendingPathComponent("settings.json")),
            pipeline: CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder()),
            historyStore: history, journal: SessionJournal(fileURL: root.appendingPathComponent("events"))
        )
        await vm.start()
        let now = Date().timeIntervalSince1970
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "Saved", isFinal: true, timestamp: now))
        try #require(await eventually(within: .seconds(3)) { vm.segments.count == 1 })
        vm.persistHistory(ended: false)
        let id = try #require(history.listSummaries().first?.id)
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "Unsaved", isFinal: true, timestamp: now + 1))
        try #require(await eventually(within: .seconds(3)) { vm.segments.count == 2 })
        try disk.createDirectory(at: folder.appendingPathComponent(".pending-caption-removals"), withIntermediateDirectories: false)
        let first = Task { try await vm.deleteConversation(id: id) }
        try #require(await eventually(within: .seconds(3)) { reading.withLock { $0 } })
        await action(vm, id, release)
        do {
            try await first.value
            Issue.record("Deletion should have failed")
        } catch {}
        vm.waitForHistorySaves()
        return history.load(id: id)?.segments.map(\.text)
    }

    @Test func failedDeletionAfterStartingAnotherConversationKeepsLastWords() async throws {
        let words = try await duringRefusedDeletion { vm, _, release in
            vm.clearTranscript()
            release.signal()
        }
        #expect(words == ["Saved", "Unsaved"])
    }

    @Test func secondDeleteReportsTheFirstFailure() async throws {
        _ = try await duringRefusedDeletion { vm, id, release in
            release.signal()
            do {
                try await vm.deleteConversation(id: id)
                Issue.record("Second delete reported success before the first failed")
            } catch {}
        }
    }
}
