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

    private func textView(in view: UIView) -> UITextView? {
        if let found = view as? UITextView { return found }
        return view.subviews.lazy.compactMap { textView(in: $0) }.first
    }

    @Test("The keyboard's Send key speaks the reply and adds no new line")
    func sendSpeaks() async throws {
        let voice = Voice()
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-return-\(UUID()).json")),
            pipeline: CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { FakeEngine(kind: $0.engine) }, embedder: FakeEmbedder()),
            synthesizer: voice
        )
        viewModel.typeToSpeakDraft = "Hello"
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: TypeToSpeakView(viewModel: viewModel))
        window.makeKeyAndVisible()
        defer {
            window.endEditing(true)
            window.isHidden = true
            window.rootViewController = nil
        }
        try #require(await eventually { textView(in: window) != nil })
        let field = try #require(textView(in: window))
        #expect(field.returnKeyType == .send)
        try #require(field.becomeFirstResponder())
        try await Task.sleep(for: .milliseconds(500))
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
}
