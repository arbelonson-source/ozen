#if DEBUG
import Foundation
import Observation
import OzenKit
import OzenPlatform

/// Builds a view model seeded with a canned conversation, for the UI test
/// target to screenshot. Reuses the real production `CaptionPipeline` (real
/// audio input manager, real WhisperKit/embedder factories) but never calls
/// `start()`, so nothing real ever records; `CaptionPipeline.seedForScreenshots()`
/// fills in the transcript directly. Debug builds only, and only reached at
/// all behind the `-uiTestScreenshots` launch argument (see `OzenApp`).
enum ScreenshotFixtures {
    /// `variant` selects what to seed beyond the base conversation, so one
    /// launch argument can drive several screenshot configurations without
    /// separate app builds. See `OzenApp` for the argument that sets this.
    enum Variant: String {
        case hebrewDefault
        case hebrewLargeText
        case hebrewLightTheme
        case english
        /// Onboarding itself, never completed: the one screen every
        /// install passes through before any of the others exist.
        case onboarding
        /// The same walkthrough with Ozen set to English.
        case onboardingEnglish
        /// The walkthrough with the app following the phone's languages.
        case onboardingFromPhone
        /// And in German, whose words run longest: "Überspringen" beside
        /// "Weiter", "Hinzufügen" beside the name field.
        case onboardingGerman
        /// Quiet hours already on, so the toggle's revealed steppers can
        /// be screenshotted without a UI test having to flip it live.
        case quietHoursEnabled
        /// Captions set to come from a home computer, so Settings shows
        /// the home computer section and its setup guide row.
        case homeServer
        /// Captions set to come from a cloud service, Google Gemini, whose
        /// Settings footer is the longest, so the service list, the key
        /// field and the footer can be screenshotted.
        case cloud
        case cloudEnglish
        case cloudLanguageFallbackEnglish
        /// The README's gallery: English buttons over English captions.
        /// `english` keeps the Hebrew conversation, as an English-speaking
        /// family member would see the app on her phone.
        case galleryDark
        case galleryLight
        case galleryOcean
        case hebrewGalleryPaper
        /// The Hebrew App Store picture in the light theme, at the gallery's
        /// size: `hebrewLightTheme`'s 50 ran the conversation past the screen.
        case hebrewGalleryLight
        /// Past the screen's line limit, with a new line every half second,
        /// for the test that reads back while lines keep coming.
        case readingBack
        /// Large English captions with the saving-failed banner up, to see
        /// the banner push the captions down rather than cover them.
        case banner
        /// English captions with a doorbell heard while the app was away,
        /// shown as she comes back.
        case awaySound
        /// Hebrew captions with one saved word fix, for Settings' list.
        case wordFixes
        /// Captions stopped on a phone where the running model fell behind
        /// and a lighter one fits, so the caption screen offers it.
        case modelFit
        case modelFitEnglish
        /// Ozen in Arabic, the other right-to-left language, whose words
        /// and digits differ from Hebrew's.
        case arabic
        /// Hebrew with sixty finished lines: more than a short transcript.
        case hebrewLongTranscript
        /// Amharic and Hindi, the two languages that need a font of their
        /// own, with a long line at the largest caption size and a warning
        /// banner above it.
        case amharicBigCaptions
        case hindiBigCaptions
        /// A home computer that says it runs an older Ozen, so the caption
        /// screen shows the update banner and Settings its note.
        case homeServerOutOfDate
        case homeServerOutOfDateGerman
    }

    @MainActor
    static func viewModel(variant: Variant) -> LiveCaptionViewModel {
        // As an app that iOS ended while listening would have left it: the
        // view model below finds and clears it as it is made.
        if ProcessInfo.processInfo.arguments.contains("-uiTestListeningCut") {
            let aliveAt = Date().timeIntervalSince1970 - 5 * 3_600
            let record = ListeningCut.Record(startedAt: aliveAt - 3_600, aliveAt: aliveAt, version: ListeningRecords.appVersion)
            UserDefaultsListeningStore().write(ListeningCut.encode(record))
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ozen-screenshot-\(UUID().uuidString).json")
        if VoiceOverWalkFixtures.steps.contains("unreadableHistory") {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-unreadable-\(UUID())", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? Data("{}".utf8).write(to: folder.appendingPathComponent("\(UUID()).json"))
            let model = LiveCaptionViewModel(
                settingsStore: SettingsStore(fileURL: url),
                pipeline: CaptionPipeline(
                    audio: AVAudioInputManager(),
                    engineFactory: { _ in AppleSpeechEngine() },
                    embedder: MFCCSpeakerEmbedder()
                ),
                historyStore: TranscriptHistoryStore(directoryURL: folder)
            )
            model.setAppLanguage(.english)
            model.completeOnboarding()
            return model
        }
        let homeServerVariants: [Variant] = [.homeServer, .homeServerOutOfDate, .homeServerOutOfDateGerman]
        if homeServerVariants.contains(variant) || variant == .cloud || variant == .cloudEnglish || variant == .cloudLanguageFallbackEnglish {
            var seeded = AppSettings.default
            seeded.engine = homeServerVariants.contains(variant) ? .homeServer : .cloud
            if !homeServerVariants.contains(variant) { seeded.cloudProvider = .gemini }
            try? SettingsStore(fileURL: url).save(seeded)
        }
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: url),
            openingChoiceFile: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-opening-\(UUID().uuidString).json"),
            synthesizer: ProcessInfo.processInfo.arguments.contains("-uiTestHoldReply") ? HeldReplyVoice() : nil
        )

        if ProcessInfo.processInfo.arguments.contains("-uiTestPlainStrong") {
            viewModel.display.highContrastButtons = true
        }
        switch variant {
        case .onboardingFromPhone:
            return viewModel
        case .onboarding:
            viewModel.setAppLanguage(.hebrew)
            return viewModel
        case .onboardingEnglish:
            viewModel.setAppLanguage(.english)
            return viewModel
        case .onboardingGerman:
            viewModel.setAppLanguage(.german)
            return viewModel
        default:
            break
        }

        viewModel.completeOnboarding()
        // The conversation is written with `tr`, so the language has to be
        // set before it is seeded for its lines to come out in English.
        if [.galleryDark, .galleryLight, .galleryOcean, .modelFitEnglish, .awaySound].contains(variant) {
            viewModel.setAppLanguage(.english)
        } else if variant == .hebrewGalleryPaper {
            viewModel.setAppLanguage(.hebrew)
        } else if variant == .arabic {
            viewModel.setAppLanguage(.arabic)
        } else if variant == .amharicBigCaptions {
            viewModel.setAppLanguage(.amharic)
        } else if variant == .hindiBigCaptions {
            viewModel.setAppLanguage(.hindi)
        } else if variant == .homeServerOutOfDate {
            viewModel.setAppLanguage(.english)
        } else if variant == .homeServerOutOfDateGerman {
            viewModel.setAppLanguage(.german)
        }
        // History is kept on disk between launches, and each launch saves
        // this conversation again: the gallery's history showed the same
        // morning four times over, and the Hebrew screenshots taken after
        // it listed one conversation three times, with the speaker under
        // both her Hebrew name and the gallery's English one.
        try? viewModel.historyStore.deleteAll()
        let arguments = ProcessInfo.processInfo.arguments
        let store = arguments.contains("-uiTestStore")
        let doorbell = arguments.contains("-uiTestDoorbell")
        let english = viewModel.uiLanguage == .english
        var turns = english
            ? ["Thanks! When should we leave?", "At ten. Coffee on the way?", "Yes, by the park"]
            : ["תודה! מתי נצא?", "בעשר. נשתה קפה בדרך?", "כן, ליד הפארק"]
        if doorbell { turns.removeLast() }
        let segments = viewModel.pipeline.seedForScreenshots(storeTurns: store ? turns : [])
        // The star saves the conversation, as it does a live one; a copy
        // saved here as well listed the same morning twice in History and
        // its starred line twice in Starred lines.
        if let starred = segments.first {
            viewModel.toggleStar(starred)
        }
        viewModel.addKeywordAlert(phrase: tr("שני כדורים", "two pills"))
        viewModel.addVocabularyTerm(tr("דנה אברהמי", "Dana Abrahami"))
        // Seeded directly rather than through the Settings toggle, which
        // also kicks off a real notification-permission request -- not
        // something a screenshot test should be poking.
        // A previous fixture can leave a listening record, and a fresh
        // simulator has no notification permission. Test warnings separately.
        let captionGallery = ProcessInfo.processInfo.arguments.contains("-uiTestCaptionGallery")
        viewModel.notifyWhenInBackground = !captionGallery
        if captionGallery { viewModel.dismissListeningCut() }

        switch variant {
        case .hebrewDefault:
            viewModel.setAppLanguage(.hebrew)
        case .wordFixes:
            viewModel.setAppLanguage(.hebrew)
            viewModel.addWordFix(WordFix(heard: "\u{05D3}\u{05E0}\u{05D4} \u{05D0}\u{05D1}\u{05E8}\u{05DE}\u{05D9}", written: "\u{05D3}\u{05E0}\u{05D4} \u{05D0}\u{05D1}\u{05E8}\u{05D4}\u{05DE}\u{05D9}"))
        case .modelFit, .modelFitEnglish:
            viewModel.setAppLanguage(variant == .modelFit ? .hebrew : .english)
            viewModel.pipeline.pauseForScreenshots()
            _ = viewModel.takeFirstAppearance()
            viewModel.seedDeviceModelCheckForScreenshots(
                averageSeconds: 2.4,
                supported: ["openai_whisper-small", "openai_whisper-large-v3-v20240930_626MB"]
            )
        case .hebrewLongTranscript:
            viewModel.setAppLanguage(.hebrew)
            for number in 1...60 {
                viewModel.pipeline.addLineForScreenshots("Line number \(number) of a long talk")
            }
        case .hebrewLargeText:
            viewModel.setAppLanguage(.hebrew)
            viewModel.display.fontSize = 50
        case .hebrewLightTheme:
            viewModel.setAppLanguage(.hebrew)
            viewModel.display.fontSize = 50
            viewModel.display.theme = .light
        case .english:
            viewModel.setAppLanguage(.english)
            if ProcessInfo.processInfo.arguments.contains("-uiTestPendingVoiceImport") {
                viewModel.recordingImport = RecordingImport.Result(added: ["Dana": 1])
            }
        case .arabic:
            viewModel.setAppLanguage(.arabic)
        case .amharicBigCaptions, .hindiBigCaptions:
            viewModel.setAppLanguage(variant == .amharicBigCaptions ? .amharic : .hindi)
            viewModel.display.fontSize = 64
            viewModel.savesFailForScreenshots = true
            viewModel.pipeline.addLineForScreenshots(variant == .amharicBigCaptions ? ScriptCaptionSamples.amharic : ScriptCaptionSamples.hindi)
        case .onboarding, .onboardingFromPhone, .onboardingEnglish, .onboardingGerman:
            break
        case .quietHoursEnabled:
            viewModel.setAppLanguage(.hebrew)
            viewModel.quietHours = QuietHours(isEnabled: true, startHour: 22, endHour: 7)
        case .homeServer, .cloud:
            viewModel.setAppLanguage(.hebrew)
        case .homeServerOutOfDate, .homeServerOutOfDateGerman:
            viewModel.notifyWhenInBackground = false
            viewModel.homeServerAnswered(address: viewModel.settings.homeServerAddress, release: nil)
        case .cloudEnglish:
            viewModel.setAppLanguage(.english)
        case .cloudLanguageFallbackEnglish:
            viewModel.setAppLanguage(.english)
            _ = viewModel.takeFirstAppearance()
            viewModel.pipeline.seedCloudLanguageFallbackForScreenshots()
            viewModel.pipeline.addLineForScreenshots("This is the newest caption.")
        case .galleryDark:
            break
        case .galleryOcean, .hebrewGalleryPaper:
            viewModel.display.fontSize = 32
            viewModel.display.theme = variant == .galleryOcean ? .ocean : .paper
        case .galleryLight:
            // At 40, and still at 36, the conversation ran past the screen
            // and its top sat under the clock.
            viewModel.display.fontSize = 32
            viewModel.display.theme = .light
        case .hebrewGalleryLight:
            viewModel.setAppLanguage(.hebrew)
            viewModel.display.fontSize = 32
            viewModel.display.theme = .light
        case .banner:
            viewModel.setAppLanguage(.english)
            viewModel.display.fontSize = 50
            viewModel.savesFailForScreenshots = true
        case .awaySound:
            viewModel.setAppLanguage(.english)
            if let doorbell = SoundEventCatalog.event(for: "door_bell") {
                let heardAt = Date().timeIntervalSince1970 - 600
                viewModel.seedAwaySoundForScreenshots(SoundAlert(event: doorbell, confidence: 0.9, timestamp: heardAt), heardAt: heardAt)
            }
        case .readingBack:
            viewModel.setAppLanguage(.english)
            let pipeline = viewModel.pipeline
            for number in 1...(CaptionLayout.onScreenLineLimit + 10) {
                pipeline.addLineForScreenshots("Line number \(number) of a long evening")
            }
            Task { @MainActor in
                var number = CaptionLayout.onScreenLineLimit + 10
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(500))
                    number += 1
                    pipeline.addLineForScreenshots("Line number \(number) of a long evening")
                }
            }
        }

        if store {
            let pad = arguments.contains("-uiTestStorePad")
            viewModel.display.fontSize = pad ? (english ? 48 : 56) : (english ? 26 : 28)
            if arguments.contains("-uiTestStoreReply") {
                viewModel.display.fontSize = DisplayPreferences.maximumFontSize
            }
            let phonePhrase = english ? "Please speak closer to the phone" : "דברו קרוב יותר לטלפון, בבקשה"
            if let index = viewModel.quickPhrases.firstIndex(of: phonePhrase) {
                viewModel.removeQuickPhrases(at: IndexSet(integer: index))
                viewModel.forgetRemovedQuickPhrases()
            }
            if doorbell {
                // The live view observes incoming sounds after it appears.
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1))
                    viewModel.pipeline.hearSoundForScreenshots("door_bell")
                }
            }
        }
        VoiceOverWalkFixtures.apply(to: viewModel)
        return viewModel
    }
}

// A real utterance can finish while UI automation is still closing the composer.
@MainActor
@Observable
private final class HeldReplyVoice: SpeechSynthesizing {
    private var generation: Int?
    var isSpeaking: Bool { generation != nil }
    var isBusy: Bool { isSpeaking }
    let hasHebrewVoice = true
    @ObservationIgnored var onSpeakingChanged: (@MainActor (Bool, Int) -> Void)?

    func refreshVoice() {}

    func speak(_ text: String, rate: Float, generation: Int) {
        self.generation = generation
        onSpeakingChanged?(true, generation)
    }

    func stop() {
        guard let generation else { return }
        self.generation = nil
        onSpeakingChanged?(false, generation)
    }
}
#endif
