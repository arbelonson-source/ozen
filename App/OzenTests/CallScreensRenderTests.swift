@testable import OzenKit
import SwiftUI
import Testing
import UIKit
@testable import Ozen

/// Draws every state of a call as the app shows it, in a real window on the
/// simulator. With OZEN_CALL_PICTURES set to a folder (as
/// TEST_RUNNER_OZEN_CALL_PICTURES for xcodebuild) each is saved there, in
/// every language, look, size and shape, for a person to look at.
@Suite("Every state of a call, drawn", .serialized, .timeLimit(.minutes(10)))
@MainActor
struct CallScreensRenderTests {
    struct Look: CustomStringConvertible, Sendable {
        let language: AppLanguage
        let dark: Bool
        let large: Bool
        var description: String { "\(language == .hebrew ? "he" : language == .english ? "en" : language.rawValue)-\(dark ? "dark" : "light")-\(large ? "large" : "normal")" }
        var textSize: UIContentSizeCategory { large ? .accessibilityExtraExtraExtraLarge : .large }
        static let all = [AppLanguage.hebrew, .english].flatMap { language in
            [true, false].flatMap { dark in [false, true].map { Look(language: language, dark: dark, large: $0) } }
        }
    }

    private static var phoneKey: UInt8 = 0

    enum State: String, CaseIterable, Sendable {
        case ringing, connecting, connected, quiet, muted, missed, callerLeft, declined, newLink
        case simpleConnecting, simpleReady, simpleReadySilent, simpleNoWords, simpleWords, simpleSilent, simpleRoomUnheard, simpleReadyRoomUnheard, simpleEnded, simpleLost, simpleLong, simpleLongSpeech, loudspeaker, roomUnheard
        case ringingOverSheet, saying, typing, sayingWithoutCall, settingsOff, settingsOn, settingsNoMicrophone, typingEnded, ownNumber, ownNumberNotReady, callLink, callLinkProblem
    }

    struct Device: Sendable {
        let name: String
        let size: CGSize
        let safe: UIEdgeInsets
        static let phone = Device(name: "phone", size: CGSize(width: 402, height: 874), safe: UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0))
        static let small = Device(name: "small", size: CGSize(width: 375, height: 667), safe: UIEdgeInsets(top: 20, left: 0, bottom: 0, right: 0))
        static let sideways = Device(name: "sideways", size: CGSize(width: 874, height: 402), safe: UIEdgeInsets(top: 0, left: 62, bottom: 21, right: 62))
        /// The smallest iPhone with its display enlarged, and the same as a
        /// long sheet, where everything that scrolls shows at once.
        static let enlarged = Device(name: "enlarged", size: CGSize(width: 320, height: 568), safe: UIEdgeInsets(top: 20, left: 0, bottom: 0, right: 0))
        static let enlargedLong = Device(name: "enlargedLong", size: CGSize(width: 320, height: 1_400), safe: .zero)
        static let enlargedSideways = Device(name: "enlargedSideways", size: CGSize(width: 568, height: 320), safe: .zero)
        static let tablet = Device(name: "tablet", size: CGSize(width: 1_032, height: 1_376), safe: UIEdgeInsets(top: 24, left: 0, bottom: 20, right: 0))
    }

    private var folder: URL? {
        ProcessInfo.processInfo.environment["OZEN_CALL_PICTURES"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    @Test("on an ordinary iPhone, in both languages, light and dark, at a normal and the largest text size", arguments: State.allCases)
    func ordinaryPhone(_ state: State) async throws {
        for look in folder == nil ? [Look(language: .hebrew, dark: true, large: true)] : Look.all { try await draw(state, look, on: .phone) }
    }

    @Test("on a small iPhone, sideways and on an iPad", arguments: State.allCases)
    func otherShapes(_ state: State) async throws {
        guard folder != nil else { return }
        for device in [Device.small, .sideways, .tablet] {
            for large in [false, true] { try await draw(state, Look(language: .hebrew, dark: true, large: large), on: device) }
        }
    }

    @Test("in every other language, on the smallest iPhone at the largest text size", arguments: State.allCases)
    func otherLanguages(_ state: State) async throws {
        guard folder != nil, ProcessInfo.processInfo.environment["OZEN_CALL_LANGUAGES"] != nil else { return }
        let long: [State] = [.settingsOn, .settingsNoMicrophone, .ownNumber, .ownNumberNotReady, .callLink, .callLinkProblem]
        for language in AppLanguage.allCases where ![.system, .hebrew, .english].contains(language) {
            let look = Look(language: language, dark: true, large: true)
            try await draw(state, look, on: long.contains(state) ? .enlargedLong : .enlarged)
            if state.rawValue.hasPrefix("simple") || state == .typing { try await draw(state, look, on: .enlargedSideways) }
        }
    }

    // MARK: - Making a state

    private func makeModel(_ look: Look, line: FakeCallLine, microphone: MicrophoneAccess = .allowed) -> LiveCaptionViewModel {
        let settings = SettingsStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-call-\(UUID()).json"))
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { FakeEngine(kind: $0.engine) }, embedder: FakeEmbedder())
        let model = LiveCaptionViewModel(settingsStore: settings, pipeline: pipeline, makeCallLine: { _ in line }, readMicrophoneAccess: { microphone })
        model.setAppLanguage(look.language)
        model.completeOnboarding()
        model.notifyWhenInBackground = false
        _ = model.takeFirstAppearance()
        model.display.theme = look.dark ? .dark : .light
        if look.large { model.display.fontSize = 50 }
        pipeline.seedForScreenshots()
        return model
    }

    private func screen(_ state: State, _ look: Look) -> AnyView {
        let line = FakeCallLine()
        let model = makeModel(look, line: line, microphone: state == .settingsNoMicrophone ? .refused : .allowed)
        let hebrew = look.language == .hebrew
        let name = hebrew ? "דנה" : "Dana"
        func talk(_ seconds: TimeInterval = 134, source: CallSource = .link) {
            line.connectsAtOnce = false
            line.ring(name: source == .link ? name : "", from: source == .line ? "+972501234567" : nil, source: source)
            model.calls.answer()
            line.connect(at: Date().timeIntervalSince1970 - seconds)
        }
        func plays(aloud: Bool) {
            let voice = CallVoice(), phone = EarOrLoud()
            objc_setAssociatedObject(voice, &Self.phoneKey, phone, .OBJC_ASSOCIATION_RETAIN)
            voice.hardware = phone
            model.calls.voice = voice
            voice.begin(CallSound())
            voice.setAloud(aloud)
        }
        func simple(words: Bool) {
            model.callSettings.usesSimpleScreen = true
            model.startCallForScreenshots(IncomingCall(id: "a", source: .line, from: "+972501234567"))
            guard words else { return }
            for text in hebrew ? ["שלום, זאת רותי מהמרפאה", "התור שלך עבר ליום שלישי בשעה 10:30", "זה מתאים לך?"]
                : ["Hello, this is Ruth from the clinic", "Your appointment moved to Tuesday at 10:30", "Does that work for you?"] {
                model.pipeline.addLineForScreenshots(text)
            }
        }
        switch state {
        case .ringing, .ringingOverSheet: line.ring(name: name)
        case .connecting:
            line.connectsAtOnce = false
            line.ring(name: name)
            model.calls.answer()
        case .connected, .saying, .typing: talk()
        case .typingEnded:
            talk()
            line.end(.callerLeft)
            model.typeToSpeakDraft = "אני מגיעה מחר"
        case .loudspeaker:
            plays(aloud: true)
            talk()
        case .quiet:
            talk()
            line.goQuiet()
        case .muted:
            talk(3_753, source: .line)
            model.calls.toggleMicrophone()
        case .missed:
            line.ring(name: name)
            line.end(.callerLeft)
        case .callerLeft:
            talk()
            line.end(.callerLeft)
        case .declined, .newLink:
            line.ring(name: "")
            model.calls.decline()
            if state == .newLink { model.calls.makeNewLink() }
        case .simpleConnecting:
            simple(words: false)
            line.connectsAtOnce = false
            line.ring(from: "+972501234567", source: .line)
            model.calls.answer()
        case .simpleReady, .simpleReadySilent, .simpleWords, .simpleSilent, .simpleEnded, .simpleLost:
            simple(words: ![.simpleReady, .simpleReadySilent].contains(state))
            talk([.simpleReady, .simpleWords].contains(state) ? 2 : 134, source: .line)
            if [.simpleReadySilent, .simpleSilent].contains(state) { line.goQuiet() }
            if state == .simpleLost { line.end(.lineLost) }
            if state == .simpleEnded { line.end(.callerLeft) }
        case .settingsOff, .sayingWithoutCall, .simpleLong, .simpleLongSpeech, .simpleNoWords, .simpleReadyRoomUnheard, .roomUnheard: break
        case .simpleRoomUnheard: simple(words: true)
        case .settingsOn, .settingsNoMicrophone, .ownNumber, .ownNumberNotReady, .callLink: model.callSettings.takesCalls = true
        case .callLinkProblem:
            model.callSettings.takesCalls = true
            line.change(to: .ready, needsAwayAddress: true)
        }
        switch state {
        case .roomUnheard:
            return AnyView(VStack {
                CallBar(call: IncomingCall(id: "a", name: name), since: Date().timeIntervalSince1970 - 134, microphoneIsOn: false, isMuted: false,
                        isQuiet: false, nobodySpeaks: true, roomUnheard: true, callerUnheard: true, endsSoon: false, theme: CaptionTheme(model.display.theme), onMicrophone: {}, onHangUp: {})
                Spacer()
            }.background(CaptionTheme(model.display.theme).background).readingDirection(of: model.uiLanguage))
        case .simpleRoomUnheard, .simpleReadyRoomUnheard:
            let words = state == .simpleRoomUnheard
            return AnyView(SimpleCallScreen(
                title: CallPresentation.title(IncomingCall(id: "a", source: .line, from: "+972501234567")), moment: words ? .reading : .waitingForWords,
                nobodySpeaks: true, callerUnheard: true, lines: words ? Array(model.pipeline.segments.suffix(3)) : [],
                display: model.display, theme: CaptionTheme(model.display.theme), languageCode: "he", onHangUp: {}
            ).readingDirection(of: model.uiLanguage))
        case .simpleLong, .simpleLongSpeech:
            let hebrew = model.uiLanguage == .hebrew
            let sentence = hebrew
                ? "שלום זאת רותי מהמרפאה ורציתי להגיד שהתור שלך עבר ליום שלישי בשעה עשר וחצי"
                : "Hello this is Ruth from the clinic and your appointment moved to Tuesday at half past ten"
            let text = state == .simpleLong ? sentence : Array(repeating: sentence, count: 6).joined(separator: ", ")
            return AnyView(SimpleCallScreen(
                title: CallPresentation.title(IncomingCall(id: "a", source: .line, from: "+972501234567")), moment: .reading,
                lines: [TranscriptSegment(id: UUID(), text: text, isCommitted: true, speakerClusterID: nil, startTimestamp: 0, lastUpdateTimestamp: 1, confidence: 1)],
                display: model.display, theme: CaptionTheme(model.display.theme), languageCode: hebrew ? "he" : "en", onHangUp: {}
            ).readingDirection(of: model.uiLanguage))
        case .simpleNoWords:
            return AnyView(SimpleCallScreen(
                title: CallPresentation.title(IncomingCall(id: "a", source: .line, from: "+972501234567")), moment: .noWords(why: CallText.noWordsComputer),
                lines: [], display: model.display, theme: CaptionTheme(model.display.theme), languageCode: "he", onHangUp: {}
            ).readingDirection(of: model.uiLanguage))
        case .simpleConnecting, .simpleReady, .simpleReadySilent, .simpleWords, .simpleSilent, .simpleLost, .simpleEnded:
            return AnyView(SimpleCallHost(viewModel: model))
        case .settingsOff, .settingsOn, .settingsNoMicrophone:
            return AnyView(NavigationStack { Form { CallsSection(viewModel: model) { Text(CallText.section).textCase(nil) } }.headerProminence(.increased) }.readingDirection(of: model.uiLanguage))
        case .ownNumber:
            model.calls.wakes = { true }
            line.reach = CallReach(line: true, push: true)
            return AnyView(NavigationStack { OwnNumberView(viewModel: model) }.readingDirection(of: model.uiLanguage))
        case .ownNumberNotReady: return AnyView(NavigationStack { OwnNumberView(viewModel: model) }.readingDirection(of: model.uiLanguage))
        case .callLink, .callLinkProblem: return AnyView(NavigationStack { CallLinkView(viewModel: model) }.readingDirection(of: model.uiLanguage))
        case .saying, .typing, .sayingWithoutCall, .typingEnded: return AnyView(TypeToSpeakView(viewModel: model).alertOverlay(for: model))
        case .ringingOverSheet: return AnyView(SettingsView(viewModel: model).alertOverlay(for: model))
        default: return AnyView(LiveCaptionView(viewModel: model).readingDirection(of: model.uiLanguage))
        }
    }

    // MARK: - Drawing it

    /// OZEN_CALL_STATES names the ones to draw, for a quick second look.
    private var chosen: [String]? {
        ProcessInfo.processInfo.environment["OZEN_CALL_STATES"]?.split(separator: ",").map(String.init)
    }

    private func draw(_ state: State, _ look: Look, on device: Device) async throws {
        guard chosen?.contains(state.rawValue) ?? true else { return }
        defer {
            Localization.language = .hebrew
            SimpleCallWindow.shared.closeForTests()
        }
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: device.size)
        window.windowLevel = .normal + 1
        window.overrideUserInterfaceStyle = look.dark ? .dark : .light
        let host = UIHostingController(rootView: screen(state, look))
        host.traitOverrides.preferredContentSizeCategory = look.textSize
        host.traitOverrides.horizontalSizeClass = device.name == "tablet" ? .regular : .compact
        host.traitOverrides.verticalSizeClass = device.size.height < 500 ? .compact : .regular
        window.rootViewController = host
        window.makeKeyAndVisible()
        let given = window.safeAreaInsets
        host.additionalSafeAreaInsets = UIEdgeInsets(
            top: device.safe.top - given.top, left: device.safe.left - given.left,
            bottom: device.safe.bottom - given.bottom, right: device.safe.right - given.right
        )
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        try await Task.sleep(for: .milliseconds(700))
        let name = "\(state.rawValue)-\(device.name)-\(look)"
        if let folder {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            func scrolling(in view: UIView) -> UIScrollView? {
                if let list = view as? UIScrollView, list.contentSize.height > list.bounds.height { return list }
                return view.subviews.lazy.compactMap(scrolling).first
            }
            // Taller than the simulator can draw at once: page by page.
            let list = device.name.hasSuffix("Long") ? scrolling(in: window) : nil
            var page = 0, more = true
            while more, page < 12 {
                let picture = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                    _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                }
                try #require(picture.pngData()).write(to: folder.appendingPathComponent("\(name)\(list == nil ? "" : "-\(page)").png"))
                page += 1
                more = false
                if let list, list.contentOffset.y + list.bounds.height < list.contentSize.height - 1 {
                    list.contentOffset.y = min(list.contentOffset.y + list.bounds.height * 0.9, list.contentSize.height - list.bounds.height)
                    try await Task.sleep(for: .milliseconds(250))
                    more = true
                }
            }
        }
        #expect(host.view.bounds.size == device.size, "\(name)")
    }

    // MARK: - Room

    /// The height `view` takes on `device` at `size`.
    private func height(_ view: some View, _ size: DynamicTypeSize, on device: Device) -> CGFloat {
        let host = UIHostingController(rootView: view
            .environment(\.dynamicTypeSize, size)
            .environment(\.verticalSizeClass, device.name == "sideways" ? .compact : .regular))
        return host.sizeThatFits(in: CGSize(width: device.size.width - device.safe.left - device.safe.right, height: 10_000)).height
    }

    @Test("Answer and Decline always fit on the screen with words above them, whatever name was typed", arguments: [DynamicTypeSize.large, .xxxLarge, .accessibility5])
    func ringingFits(_ size: DynamicTypeSize) {
        for name in ["", "Dana", String(repeating: "Wolfeschlegelstein ", count: 3)] {
            let card = CallRingingCard(call: IncomingCall(id: "a", name: name), onAnswer: {}, onDecline: {})
            for device in [Device.phone, .small, .tablet] {
                #expect(height(card, size, on: device) < device.size.height * 0.75, "\(name) \(size) \(device.name)")
            }
            guard !size.isAccessibilitySize else { continue }
            #expect(height(card, size, on: .sideways) < Device.sideways.size.height * 0.6, "\(name) \(size) sideways")
        }
    }

    @Test("the bar during a call stays slim, so the captions keep the screen")
    func barIsSlim() {
        func bar(quiet: Bool, roomUnheard: Bool = false) -> CallBar {
            CallBar(call: IncomingCall(id: "a", name: "Dana"), since: Date().timeIntervalSince1970 - 3_753, microphoneIsOn: !roomUnheard, isMuted: false, isQuiet: quiet, roomUnheard: roomUnheard, callerUnheard: roomUnheard, endsSoon: false,
                    theme: CaptionTheme(.dark), onMicrophone: {}, onHangUp: {})
        }
        for device in [Device.phone, .small, .sideways, .tablet] {
            #expect(height(bar(quiet: false), .large, on: device) <= 80, "\(device.name)")
            #expect(height(bar(quiet: true), .large, on: device) <= 100, "\(device.name)")
        }
        #expect(height(bar(quiet: true), .accessibility5, on: .small) < Device.small.size.height * 0.45)
        #expect(height(bar(quiet: false, roomUnheard: true), .large, on: .small) <= 135)
        #expect(height(bar(quiet: false, roomUnheard: true), .accessibility5, on: .small) < Device.small.size.height * 0.5)
    }
}
