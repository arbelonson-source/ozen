#if DEBUG
import Foundation
import OzenKit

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
        /// And in German, whose words run longest: "Überspringen" beside
        /// "Weiter", "Hinzufügen" beside the name field.
        case onboardingGerman
        /// Quiet hours already on, so the toggle's revealed steppers can
        /// be screenshotted without a UI test having to flip it live.
        case quietHoursEnabled
        case quietHoursEnabledEnglish
        case quietHoursAllDayHebrew
        /// Captions set to come from a home computer, so Settings shows
        /// the home computer section and its setup guide row.
        case homeServer
        case homeServerBackup
        case homeServerBackupReady
        case homeServerBackupReadyHebrew
        case homeServerBackupHebrew
        /// Captions set to come from a cloud service, Google Gemini, whose
        /// Settings footer is the longest, so the service list, the key
        /// field and the footer can be screenshotted.
        case cloud
        case cloudEnglish
        /// The README's gallery: English buttons over English captions.
        /// `english` keeps the Hebrew conversation, as an English-speaking
        /// family member would see the app on her phone.
        case galleryDark
        case galleryLight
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
        let arguments = ProcessInfo.processInfo.arguments
        let settingsID = arguments.firstIndex(of: "-uiTestSettingsID").flatMap { index in
            arguments.dropFirst(index + 1).first.flatMap { UUID(uuidString: $0) }
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ozen-screenshot-\((settingsID ?? UUID()).uuidString).json")
        let backupReady = variant == .homeServerBackupReady || variant == .homeServerBackupReadyHebrew
        let backupInHebrew = variant == .homeServerBackupHebrew || variant == .homeServerBackupReadyHebrew
        let showsOfflineBackup = variant == .homeServerBackup || backupReady || backupInHebrew
        let usesHomeServer = variant == .homeServer || showsOfflineBackup
        let firstLaunch = !FileManager.default.fileExists(atPath: url.path)
        if firstLaunch,
           usesHomeServer || variant == .cloud || variant == .cloudEnglish {
            var seeded = AppSettings.default
            seeded.engine = usesHomeServer ? .homeServer : .cloud
            if showsOfflineBackup {
                seeded.homeServerAddress = "wss://home-computer.invalid"
                seeded.spokenLanguage = .english
                seeded.whisperModelVariant = "openai_whisper-small"
            }
            if !usesHomeServer { seeded.cloudProvider = .gemini }
            try? SettingsStore(fileURL: url).save(seeded)
        }
        let viewModel = LiveCaptionViewModel(settingsStore: SettingsStore(fileURL: url))

        switch variant {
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
        if variant == .galleryDark || variant == .galleryLight || variant == .modelFitEnglish || variant == .awaySound {
            viewModel.setAppLanguage(.english)
        } else if variant == .arabic {
            viewModel.setAppLanguage(.arabic)
        } else if variant == .amharicBigCaptions {
            viewModel.setAppLanguage(.amharic)
        } else if variant == .hindiBigCaptions {
            viewModel.setAppLanguage(.hindi)
        }
        // History is kept on disk between launches, and each launch saves
        // this conversation again: the gallery's history showed the same
        // morning four times over, and the Hebrew screenshots taken after
        // it listed one conversation three times, with the speaker under
        // both her Hebrew name and the gallery's English one.
        try? viewModel.historyStore.deleteAll()
        let segments = viewModel.pipeline.seedForScreenshots()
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
        if firstLaunch {
            viewModel.notifyWhenInBackground = !arguments.contains("-uiTestBackgroundAlertsOff")
        }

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
        case .arabic:
            viewModel.setAppLanguage(.arabic)
        case .amharicBigCaptions, .hindiBigCaptions:
            viewModel.setAppLanguage(variant == .amharicBigCaptions ? .amharic : .hindi)
            viewModel.display.fontSize = 64
            viewModel.savesFailForScreenshots = true
            viewModel.pipeline.addLineForScreenshots(variant == .amharicBigCaptions ? ScriptCaptionSamples.amharic : ScriptCaptionSamples.hindi)
        case .onboarding, .onboardingEnglish, .onboardingGerman:
            break
        case .quietHoursEnabled, .quietHoursEnabledEnglish, .quietHoursAllDayHebrew:
            if firstLaunch {
                viewModel.setAppLanguage(variant == .quietHoursEnabledEnglish ? .english : .hebrew)
                viewModel.quietHours = QuietHours(isEnabled: true, startHour: 22, endHour: variant == .quietHoursAllDayHebrew ? 22 : 7)
            }
        case .homeServerBackup, .homeServerBackupReady, .homeServerBackupHebrew, .homeServerBackupReadyHebrew:
            if firstLaunch { viewModel.setAppLanguage(backupInHebrew ? .hebrew : .english) }
            _ = viewModel.takeFirstAppearance()
            viewModel.backupModelStatusForScreenshots = backupReady ? .ready : .missing(megabytes: 626)
            viewModel.pipeline.seedHomeServerFailureForScreenshots()
            if !backupReady {
                let line = backupInHebrew ? "הכתובית נשארת על המסך." : "The caption stays on the screen."
                viewModel.pipeline.addLineForScreenshots(line)
            }
        case .homeServer, .cloud:
            viewModel.setAppLanguage(.hebrew)
        case .cloudEnglish:
            viewModel.setAppLanguage(.english)
        case .galleryDark:
            break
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

        return viewModel
    }
}
#endif
