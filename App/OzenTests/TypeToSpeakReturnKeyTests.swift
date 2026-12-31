import SwiftUI
import Testing
import UIKit
@testable import Ozen
@testable import OzenKit

@Suite("Say screen return key")
@MainActor
struct TypeToSpeakReturnKeyTests {
    private final class Voice: SpeechSynthesizing {
        var isSpeaking = false
        var isBusy = false
        var hasHebrewVoice = true
        func refreshVoice() {}
        var spoken: [String] = []
        var onSpeakingChanged: (@MainActor (Bool, Int) -> Void)?
        func speak(_ text: String, rate: Float, generation: Int) { spoken.append(text) }
        func stop() {}
    }

    @MainActor
    private struct Screen {
        let viewModel: LiveCaptionViewModel
        let window: UIWindow

        init(voice: Voice, draft: String) throws {
            viewModel = LiveCaptionViewModel(
                settingsStore: SettingsStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-return-\(UUID()).json")),
                pipeline: CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { FakeEngine(kind: $0.engine) }, embedder: FakeEmbedder()),
                synthesizer: voice
            )
            viewModel.typeToSpeakDraft = draft
            window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
            window.rootViewController = UIHostingController(rootView: TypeToSpeakView(viewModel: viewModel))
            window.makeKeyAndVisible()
        }

        private func textView(in view: UIView) -> UITextView? {
            if let found = view as? UITextView { return found }
            return view.subviews.lazy.compactMap { textView(in: $0) }.first
        }

        func field() async throws -> UITextView {
            try #require(await eventually { textView(in: window) != nil })
            let field = try #require(textView(in: window))
            try #require(field.becomeFirstResponder())
            try await Task.sleep(for: .milliseconds(500))
            return field
        }

        func close() {
            window.endEditing(true)
            window.isHidden = true
            window.rootViewController = nil
        }
    }

    @Test("The keyboard's Send key speaks the reply and adds no new line")
    func sendSpeaks() async throws {
        let voice = Voice(), screen = try Screen(voice: voice, draft: "Hello")
        defer { screen.close() }
        let viewModel = screen.viewModel, field = try await screen.field()
        #expect(field.returnKeyType == .send)
        field.selectedRange = NSRange(location: field.text.utf16.count, length: 0)
        field.insertText("\n")
        _ = await eventually { !voice.spoken.isEmpty }
        #expect(voice.spoken == ["Hello"])
        #expect(viewModel.typeToSpeakDraft == "Hello", "draft is \(String(reflecting: viewModel.typeToSpeakDraft))")
        #expect(field.text == "Hello", "field shows \(String(reflecting: field.text))")

        field.insertText(" and\nbye")
        try await Task.sleep(for: .milliseconds(500))
        #expect(viewModel.typeToSpeakDraft == "Hello and\nbye")
        #expect(voice.spoken == ["Hello"])
    }

    @Test("Send pressed as iOS corrects the last word speaks the corrected reply, and adds no new line")
    func sendRightAfterACorrection() async throws {
        let voice = Voice(), screen = try Screen(voice: voice, draft: "See you tomorow")
        defer { screen.close() }
        let field = try await screen.field()
        let end = field.text.utf16.count
        field.selectedRange = NSRange(location: end - 7, length: 7)
        field.insertText("tomorrow")
        field.insertText("\n")
        _ = await eventually { !voice.spoken.isEmpty }
        #expect(voice.spoken == ["See you tomorrow"])
        #expect(screen.viewModel.typeToSpeakDraft == "See you tomorrow", "draft is \(String(reflecting: screen.viewModel.typeToSpeakDraft))")
        #expect(field.text == "See you tomorrow", "field shows \(String(reflecting: field.text))")

        field.insertText("\n")
        field.insertText("\n")
        try await Task.sleep(for: .milliseconds(500))
        #expect(screen.viewModel.typeToSpeakDraft == "See you tomorrow" && field.text == "See you tomorrow", "field shows \(String(reflecting: field.text))")
    }
}
