import SwiftUI
import Testing
import UIKit
@testable import Ozen
@testable import OzenKit

/// The bar in a real window: it chooses its shape by the width it gets there.
@Suite("The bar under the captions keeps its buttons and leaves room for captions")
@MainActor
struct CaptionBarLayoutTests {
    private final class Measured {
        var size = CGSize.zero
        var frames: [String: CGRect] = [:]
    }

    private static let buttons = ["settings", "say", "history", "microphone"]
    private static let longName = "Grandmother’s hearing aid in the kitchen"
    private static let longReason = String(repeating: "Das Netzwerk verlangt vielleicht eine Anmeldung oder blockiert den Dienst. ", count: 4)
        + "· Tippen, um es erneut zu versuchen"

    private func captions() -> LiveCaptionViewModel {
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-bar-test-\(UUID()).json")),
            pipeline: CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { FakeEngine(kind: $0.engine) }, embedder: FakeEmbedder())
        )
        viewModel.pipeline.seedForScreenshots()
        return viewModel
    }

    private func state(_ phase: PipelinePhase) -> PhasePresentation {
        PhasePresentation(phase: phase, engine: nil, interruptedBySystem: false)
    }

    /// The bar's height and where its buttons stand, at the bottom of a screen of this size.
    private func show(_ screen: CGSize, _ current: PhasePresentation, detail: String?, microphone: String = "Mic", type: DynamicTypeSize = .large) async throws -> (height: CGFloat, frames: [String: CGRect]) {
        let measured = Measured()
        let sideways = screen.width > screen.height
        let bar = CaptionBar(
            viewModel: captions(), current: current, microphone: AudioInputDescriptor(uid: "x", portName: microphone, portType: .bluetooth),
            detail: detail, failureReason: "", theme: CaptionTheme(.dark), solid: false, isShown: true, secondly: SecondlySoundLevel(),
            onPress: {}, onOpen: { _ in }, onClear: {}, onPlace: { measured.frames[$0] = $1 }
        )
        let page = VStack(spacing: 0) {
            Spacer(minLength: 0)
            bar.onGeometryChange(for: CGSize.self) { $0.size } action: { measured.size = $0 }
        }
        .ignoresSafeArea()
        .environment(\.verticalSizeClass, sideways ? .compact : .regular)
        .environment(\.horizontalSizeClass, .compact)
        .environment(\.dynamicTypeSize, type)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: screen)
        window.rootViewController = UIHostingController(rootView: page)
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(250))
        try #require(abs(measured.size.width - screen.width) < 1, "the bar is \(measured.size), the screen \(screen)")
        return (measured.size.height, measured.frames)
    }

    @Test("a 40-letter microphone name moves and shrinks no button on the smallest iPhone, upright or sideways")
    func longMicrophoneName() async throws {
        #expect(Self.longName.count == 40)
        let listening = state(.listening)
        for screen in [CGSize(width: 667, height: 375), CGSize(width: 375, height: 667)] {
            let short = try await show(screen, listening, detail: listening.lineDetail)
            let long = try await show(screen, listening, detail: listening.lineDetail, microphone: Self.longName)
            #expect(abs(short.height - long.height) < 0.5, "\(screen)")
            for id in Self.buttons + ["clear"] {
                let before = try #require(short.frames[id], "\(id) is missing: \(short.frames.keys)")
                let after = try #require(long.frames[id], "\(id) is missing: \(long.frames.keys)")
                #expect(abs(before.minX - after.minX) < 0.5 && abs(before.width - after.width) < 0.5, "\(screen) \(id): \(before), \(after)")
                #expect(after.width >= 59.5 && after.minX >= -0.5 && after.maxX <= screen.width + 0.5, "\(screen) \(id): \(after)")
            }
        }
    }

    @Test("held sideways, the longest reason leaves two lines of the largest captions on the smallest iPhone")
    func longReasonSideways() async throws {
        let screen = CGSize(width: 667, height: 375)
        let line = UIFont.systemFont(ofSize: DisplayPreferences.maximumFontSize, weight: .semibold).lineHeight + DisplayPreferences.maximumFontSize * 0.15
        let fault = state(.failed(PipelineFailure(kind: .noAudioInputs, detail: "")))
        for type in [DynamicTypeSize.large, .xLarge, .xxxLarge, .accessibility5] {
            for name in ["Mic", Self.longName] {
                let bar = try await show(screen, fault, detail: Self.longReason, microphone: name, type: type)
                #expect(screen.height - bar.height >= 2 * line, "\(type), \(name): the bar is \(bar.height) high")
            }
        }
    }

    @Test("at 320 points wide every button is at least 60 points wide and high, in one row or in two", arguments: [DynamicTypeSize.large, .xxxLarge, .accessibility5])
    func narrowScreen(type: DynamicTypeSize) async throws {
        for language in [UILanguage.english, .hebrew, .german] {
            try await Localization.$override.withValue(language) {
                let listening = state(.listening)
                let bar = try await show(CGSize(width: 320, height: 568), listening, detail: listening.lineDetail, type: type)
                for id in Self.buttons {
                    let frame = try #require(bar.frames[id], "\(id) is missing: \(bar.frames.keys)")
                    #expect(frame.width >= 59.5 && frame.height >= 59.5, "\(language) \(type) \(id): \(frame)")
                    #expect(frame.minX >= -0.5 && frame.maxX <= 320.5, "\(language) \(type) \(id): \(frame)")
                }
            }
        }
    }

    @Test("with Reduce Motion the sound level is read once a second only while it is on the screen, and by one timer")
    func oneTimerAndNoneInTheBackground() async {
        #expect(SecondlySoundLevel.runs(reduceMotion: true, isShown: true, scenePhase: .active))
        #expect(!SecondlySoundLevel.runs(reduceMotion: true, isShown: true, scenePhase: .background))
        #expect(!SecondlySoundLevel.runs(reduceMotion: true, isShown: false, scenePhase: .active))
        #expect(!SecondlySoundLevel.runs(reduceMotion: false, isShown: true, scenePhase: .active))

        let level = SecondlySoundLevel()
        level.hear(0.7)
        level.hear(0.2)
        let first = Task { await level.run(every: .seconds(1)) }
        #expect(await eventually { level.shown == 0.7 })
        let second = Task { await level.run(every: .milliseconds(5)) }
        await first.value
        #expect(await eventually { level.shown == 0.2 })
        second.cancel()
        await second.value
    }
}
