import Foundation
import Testing
@testable import Ozen
@testable import OzenKit

@Suite("Saved speakers on iPhone and iPad")
@MainActor
struct HiddenSpeakerSettingsTests {
    private let file = FileManager.default.temporaryDirectory
        .appendingPathComponent("ozen-hidden-speaker-\(UUID()).json")

    private func openModel(embedder: any SpeakerEmbedding = FakeEmbedder()) -> LiveCaptionViewModel {
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { FakeEngine(kind: $0.engine) },
            embedder: embedder
        )
        return LiveCaptionViewModel(settingsStore: SettingsStore(fileURL: file), pipeline: pipeline)
    }

    @Test("An unusable hidden voice warns that words can still appear until a matching recording is added")
    func hiddenVoiceNeedsRecording() throws {
        defer { try? FileManager.default.removeItem(at: file) }
        var settings = AppSettings.default
        // The test embedder produces three values. Two cannot match any incoming voice.
        settings.speakerProfiles = [SpeakerProfile(name: "Reader", embedding: [1, 0], hidden: true)]
        try SettingsStore(fileURL: file).save(settings)
        let model = openModel()
        let screen = SettingsView(viewModel: model)
        func speaker() throws -> SavedSpeaker {
            try #require(SavedSpeaker.grouping(model.settings.speakerProfiles).first)
        }
        let warning = "This voice cannot be recognized. Their words may still appear. Choose “Add speaker” and use the same name."
        try Localization.$override.withValue(.english) {
            let original = try speaker()
            try #require(original.isHidden)
            #expect(screen.speakerRecordingNote(for: original) == warning)
            model.setSpeakerHidden(false, named: "Reader")
            let visible = try speaker()
            #expect(!visible.isHidden)
            #expect(screen.speakerRecordingNote(for: visible) != warning)
            model.setSpeakerHidden(true, named: "Reader")
            try #require(model.enroll(name: "Reader", samples: [Float](repeating: 0.25, count: 96_000)))
            let updated = try speaker()
            #expect(updated.isHidden)
            #expect(screen.speakerRecordingNote(for: updated) == nil)
        }
    }

    @Test("Hiding starts off, covers every recording of just one speaker and survives reopening in both directions")
    func switchSurvivesReopening() throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let model = openModel()
        try #require(model.enroll(name: "דנה", samples: [Float](repeating: 0.25, count: 96_000)))
        try #require(model.enroll(name: "דנה לוי", samples: [Float](repeating: -0.5, count: 96_000)))
        try #require(model.enroll(name: "דנה", samples: [Float](repeating: 0.3, count: 96_000)))
        let original = model.settings.speakerProfiles
        #expect(original.map(\.hidden) == [false, false, false])
        #expect(SavedSpeaker.grouping(original).map(\.isHidden) == [false, false])

        model.setSpeakerHidden(true, named: "דנה")
        let reopened = openModel()
        let saved = reopened.settings.speakerProfiles
        #expect(saved == model.settings.speakerProfiles)
        #expect(saved.map(\.id) == original.map(\.id))
        #expect(saved.map(\.embedding) == original.map(\.embedding))
        #expect(saved.map(\.hidden) == [true, false, true])
        #expect(SavedSpeaker.grouping(saved).map(\.isHidden) == [true, false])
        #expect(HiddenVoice.window([0, 0, 1], saved: saved) == .hidden)
        #expect(HiddenVoice.window([0, 1, 0], saved: saved) == .someoneElse)

        reopened.setSpeakerHidden(true, named: "דנה")
        #expect(reopened.settings.speakerProfiles == saved)
        reopened.setSpeakerHidden(true, named: "דנה לוי")
        reopened.setSpeakerHidden(false, named: "דנה")
        let guestOnly = openModel()
        #expect(guestOnly.settings.speakerProfiles.map(\.hidden) == [false, true, false])
        guestOnly.setSpeakerHidden(false, named: "דנה לוי")
        #expect(guestOnly.settings.speakerProfiles == original)
        #expect(openModel().settings.speakerProfiles == original)
    }

    @Test("New recordings keep the hidden speaker's spelling unless a visible speaker matches exactly",
          arguments: ["Guest", "mom"])
    func recordingUsesSavedChoice(visibleName: String) async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        var settings = AppSettings.default
        settings.speakerProfiles = [
            SpeakerProfile(name: "Mom", embedding: [0, 0, 1], hidden: true),
            SpeakerProfile(name: visibleName, embedding: [0, 1, 0])
        ]
        try SettingsStore(fileURL: file).save(settings)
        let model = openModel()
        let shouldHide = visibleName != "mom"
        let savedName = shouldHide ? "Mom" : "mom"
        let samples = [Float](repeating: shouldHide ? 0.25 : -0.5, count: 96_000)
        try #require(model.enroll(name: "mom", samples: samples))
        let recording = file.deletingLastPathComponent().appendingPathComponent("mom 2.m4a")
        let result = await model.enroll(recordings: [recording]) { _ in samples }
        #expect(result.added == [savedName: 1])
        #expect(result.unusable.isEmpty)

        let saved = openModel().settings.speakerProfiles
        #expect(saved.map(\.name) == ["Mom", visibleName, savedName, savedName])
        #expect(saved.map(\.hidden) == [true, false, shouldHide, shouldHide])
        #expect(SavedSpeaker.grouping(saved).map(\.isHidden) == [true, false])
    }

    @Test("A visible speaker keeps one saved name across recordings and imports")
    func visibleSpeakerKeepsSavedSpelling() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let model = openModel()
        let samples = [Float](repeating: 0.25, count: 96_000)
        try #require(model.enroll(name: "Mom", samples: samples))
        try #require(model.enroll(name: "mom", samples: samples))
        let url = file.deletingLastPathComponent().appendingPathComponent("MOM 2.m4a")
        let result = await model.enroll(recordings: [url]) { _ in samples }
        #expect(result.added == ["Mom": 1])
        let saved = openModel().settings.speakerProfiles
        #expect(saved.map(\.name) == ["Mom", "Mom", "Mom"])
        #expect(Set(saved.map(\.id)).count == 3)
        #expect(saved.allSatisfy { !$0.hidden })
    }

    private struct SlowRecording: SpeakerEmbedding {
        let gate = BlockingEmbedder()
        var embeddingLength: Int? { 3 }

        func embed(samples: [Float], sampleRate: Double) -> [Float]? {
            if samples.first == 0.25 { return [1, 0, 0] }
            return gate.embed(samples: samples, sampleRate: sampleRate)
        }
    }

    @Test("Settings can reopen during an import without losing its result or adding a voice twice")
    func importOutlivesSettings() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let slow = SlowRecording()
        let model = openModel(embedder: slow)
        let url = file.deletingLastPathComponent().appendingPathComponent("Dana.wav")
        let load: @Sendable (URL) -> [Float]? = { _ in [Float](repeating: 0.5, count: 96_000) }

        #expect(!model.startRecordingImport([], load: load))
        #expect(model.startRecordingImport([url], load: load))
        #expect(model.importingRecordings)
        #expect(await eventually { slow.gate.state.started })
        #expect(!model.startRecordingImport([url], load: load))
        slow.gate.letGo()
        try #require(await eventually { !model.importingRecordings })
        #expect(model.recordingImport?.added == ["Dana": 1])
        #expect(!model.startRecordingImport([url], load: load))
        #expect(model.settings.speakerProfiles.count == 1)

        model.recordingImport = nil
        let retry = model.startRecordingImport([url]) { _ in nil }
        #expect(retry)
        try #require(await eventually { !model.importingRecordings })
        #expect(model.recordingImport?.unusable == ["Dana.wav"])
        #expect(model.settings.speakerProfiles.count == 1)
    }

    enum Edit: CaseIterable, Sendable {
        case rename, renameAndShow, delete, hideAndDelete, hideAndRename, renameVisible, hideFirstImport
        case hiddenGuestTakesName, visibleGuestTakesName, unknownNameClaimed
    }

    @Test("A pending import follows the original speaker or skips a name claimed by someone else", .serialized,
          arguments: Edit.allCases)
    func editDuringImport(_ edit: Edit) async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let startsHidden = edit == .rename || edit == .renameAndShow || edit == .delete
        let reader = SpeakerProfile(name: "Dana", embedding: [1, 0, 0], hidden: startsHidden)
        let guestHidden = edit == .hiddenGuestTakesName || edit == .unknownNameClaimed
        let guest = SpeakerProfile(name: "Guest", embedding: [0, 1, 0], hidden: guestHidden)
        var settings = AppSettings.default
        settings.speakerProfiles = edit == .hideFirstImport || edit == .unknownNameClaimed ? [guest] : [reader, guest]
        try SettingsStore(fileURL: file).save(settings)

        let slow = SlowRecording()
        let model = openModel(embedder: slow)
        let names = switch edit {
        case .visibleGuestTakesName: ["dana 1.m4a"]
        case .unknownNameClaimed: ["dana.wav"]
        case .renameVisible: ["Dana.wav", "Dana 2.wav", "dana 3.wav"]
        default: ["Dana.wav", "dana 2.wav"]
        }
        let urls = names.map { file.deletingLastPathComponent().appendingPathComponent($0) }
        let importing = Task { @MainActor in
            await model.enroll(recordings: urls) { url in
                let finishFirst = edit == .hideFirstImport && url == urls.first
                return [Float](repeating: finishFirst ? 0.25 : 0.5, count: 96_000)
            }
        }
        #expect(await eventually { slow.gate.state.started })
        let original = model.settings.speakerProfiles.first { $0.name == reader.name }
        if edit == .unknownNameClaimed {
            #expect(original == nil)
        } else {
            #expect(original?.hidden == startsHidden)
        }
        if edit == .delete || edit == .hideAndDelete {
            if edit == .hideAndDelete { model.setSpeakerHidden(true, named: reader.name) }
            model.removeSpeaker(named: reader.name)
        } else if let original {
            if edit == .hideAndRename || edit == .hideFirstImport { model.setSpeakerHidden(true, named: reader.name) }
            model.renameProfile(id: original.id, to: "Reader")
            if edit == .renameAndShow { model.setSpeakerHidden(false, named: "Reader") }
        }
        if edit != .renameVisible { model.renameProfile(id: guest.id, to: reader.name) }
        #expect(!slow.gate.state.finished)
        slow.gate.letGo()

        let result = await importing.value
        let saved = openModel().settings.speakerProfiles
        let keptGuest = saved.filter { $0.name == (edit == .renameVisible ? guest.name : reader.name) }
        #expect(keptGuest.map(\.id) == [guest.id])
        #expect(keptGuest.map(\.hidden) == [guest.hidden])
        if edit == .delete || edit == .hideAndDelete || edit == .unknownNameClaimed {
            #expect(result.added.isEmpty)
            #expect(result.unusable == names)
            #expect(saved.count == 1)
        } else if edit == .renameVisible {
            #expect(result.added == ["Dana": 2, "dana": 1])
            #expect(result.unusable.isEmpty)
            #expect(saved.map(\.name) == ["Reader", "Guest", "Dana", "Dana", "dana"])
            #expect(saved.allSatisfy { !$0.hidden })
        } else if edit == .visibleGuestTakesName {
            #expect(result.added == ["Reader": 1])
            #expect(result.unusable.isEmpty)
            #expect(saved.map(\.name) == ["Reader", "Dana", "Reader"])
            #expect(saved.map(\.hidden) == [false, false, false])
            #expect(saved.first?.id == reader.id)
        } else {
            let expected = edit == .hideFirstImport ? ["Dana": 1, "Reader": 1] : ["Reader": 2]
            #expect(result.added == expected)
            #expect(result.unusable.isEmpty)
            let prints = saved.filter { $0.name == "Reader" }
            let count = edit == .hideFirstImport ? 2 : 3
            let readerHidden = edit != .renameAndShow && edit != .hiddenGuestTakesName
            #expect(prints.map(\.hidden) == Array(repeating: readerHidden, count: count))
            if edit == .hiddenGuestTakesName { #expect(prints.contains { $0.id == reader.id }) }
        }
    }

    @Test("A merge warns in either direction only when the two speakers have different caption settings")
    func mergeExplainsWhenHidingTurnsOff() {
        let reader = SpeakerProfile(name: "Reader", embedding: [1, 0, 0], hidden: true)
        let other = SpeakerProfile(name: "Dana", embedding: [0, 1, 0], hidden: true)
        let mixed = SpeakerProfile(name: "Dana ", embedding: [0, 0, 1], hidden: true)
        let guest = SpeakerProfile(name: "Guest", embedding: [0, 1, 0])
        let profiles = [reader, other, mixed, SpeakerProfile(name: mixed.name, embedding: [1, 1, 0]), guest]
        func message(_ source: SpeakerProfile, _ target: String) -> String {
            SettingsView.speakerMergeMessage(from: source.id, into: target, profiles: profiles)
        }

        Localization.$override.withValue(.english) {
            let off = "\n\nDon't caption this person — Off"
            let dana = SavedPersonMerge.question(mergingInto: "Dana").message
            #expect(message(reader, mixed.name) == dana + off)
            #expect(message(mixed, reader.name) == SavedPersonMerge.question(mergingInto: reader.name).message + off)
            #expect(message(reader, other.name) == dana)
            #expect(message(guest, mixed.name) == dana)
            #expect(message(reader, "reader") == SavedPersonMerge.question(mergingInto: "reader").message)
            let removed = SpeakerProfile(name: reader.name, embedding: [1, 0, 0], hidden: true)
            #expect(message(removed, mixed.name) == dana)
        }
        Localization.$override.withValue(.hebrew) {
            #expect(message(reader, guest.name).hasSuffix("\n\nלא להציג בכתוביות את המילים של האדם הזה — כבוי"))
        }
    }

    @Test("Deleting warns about returning captions only when the exact speaker is hidden across all recordings")
    func removalExplainsWhenCaptionsMayReturn() {
        let profiles = [
            SpeakerProfile(name: "Reader", embedding: [1, 0, 0], hidden: true),
            SpeakerProfile(name: "Dana", embedding: [0, 1, 0], hidden: true),
            SpeakerProfile(name: "Guest", embedding: [0, 0, 1]),
            SpeakerProfile(name: "Reader", embedding: [1, 1, 0], hidden: true),
            SpeakerProfile(name: "Dana", embedding: [0, 1, 1])
        ]
        func message(_ name: String) -> String {
            SettingsView.speakerRemovalMessage(for: name, profiles: profiles)
        }

        Localization.$override.withValue(.english) {
            let ordinary = "To be recognized by name again, their voice needs to be recorded again."
            #expect(message("Reader") == "Ozen may caption this person again. To hide their words, record their voice again and turn on “Don't caption this person”.")
            for name in ["Dana", "Guest", "reader", "Unknown"] {
                #expect(message(name) == ordinary)
            }
        }
        Localization.$override.withValue(.hebrew) {
            #expect(message("Reader") == "המילים של האדם הזה עלולות להופיע שוב בכתוביות. כדי להסתיר אותן, צריך להקליט את הקול מחדש ולהפעיל את האפשרות ״לא להציג בכתוביות את המילים של האדם הזה״.")
            #expect(message("Guest") == "כדי שיזוהו שוב בשמם, צריך להקליט את הקול שלהם מחדש.")
        }
    }

    @Test("A merged speaker stays visible until all the recordings are explicitly hidden")
    func mixedMergeKeepsGuestVisible() throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let reader = SpeakerProfile(name: "Reader", embedding: [1, 0, 0])
        let guest = SpeakerProfile(name: "Guest", embedding: [0, 1, 0])
        var settings = AppSettings.default
        settings.speakerProfiles = [reader, guest]
        try SettingsStore(fileURL: file).save(settings)
        let model = openModel()
        model.setSpeakerHidden(true, named: reader.name)
        model.renameProfile(id: reader.id, to: guest.name)
        let merged = openModel()
        let prints = merged.settings.speakerProfiles
        #expect(prints.map(\.hidden) == [true, false])
        #expect(SavedSpeaker.grouping(prints).map(\.isHidden) == [false])
        #expect(HiddenVoice.window(reader.embedding, saved: prints) == .someoneElse)

        merged.setSpeakerHidden(true, named: reader.name)
        #expect(merged.settings.speakerProfiles == prints)
        merged.setSpeakerHidden(true, named: guest.name)
        let hidden = openModel().settings.speakerProfiles
        #expect(hidden.map(\.hidden) == [true, true])
        #expect(HiddenVoice.window(guest.embedding, saved: hidden) == .hidden)
        merged.setSpeakerHidden(false, named: guest.name)
        #expect(openModel().settings.speakerProfiles.map(\.hidden) == [false, false])
    }
}
