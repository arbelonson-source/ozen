import Testing
@testable import OzenKit
import Foundation

@Suite("AppSettings persistence")
struct AppSettingsTests {

    @Test("the display she starts with: large dark text, not bold, names shown, the screen kept on, every helper on")
    func displayDefaults() {
        let display = AppSettings.default.display
        #expect(display == DisplayPreferences.default)
        #expect(display.fontSize == 30)
        #expect(display.theme == .dark)
        #expect(!display.boldText)
        #expect(display.showSpeakerNames)
        #expect(display.keepScreenAwake)
        #expect(display.markUncertainLines)
        #expect(display.announceNewLines)
        #expect(display.emphasizeNumbers)
        #expect(display.lockScreenCaptions)
        #expect(display.autoHideControls)
    }

    @Test("default settings use Whisper, Hebrew, and the requested credit line")
    func defaults() {
        let settings = AppSettings.default
        #expect(settings.engine == .whisperKit)
        #expect(settings.languageCode == "he")
        #expect(settings.creditLine == "Arbel")
        #expect(settings.speakerProfiles.isEmpty)
    }

    // Settings shows it beside its own "Made by" label: the row read
    // "Made by  Made by Arbel", and in Hebrew kept the English words.
    @Test("the credit line is the name alone, without the words its Settings label already says")
    func creditLineIsTheName() {
        for language in UILanguage.allCases {
            let label = tr("נוצר על ידי", "Made by", in: language)
            #expect(!AppSettings.default.creditLine.localizedCaseInsensitiveContains(label), "\(language)")
        }
        #expect(!AppSettings.default.creditLine.localizedCaseInsensitiveContains("made by"))
    }

    @Test("settings round-trip through JSON without losing data")
    func codableRoundTrip() throws {
        let original = AppSettings(
            engine: .appleSpeech,
            languageCode: "he",
            preferredInputUID: "airpods-123",
            speakerProfiles: [SpeakerProfile(name: "סבתא", embedding: [0.1, 0.2, 0.3])],
            creditLine: "Arbel"
        )
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
        #expect(decoded == original)
    }

    @Test("a voice saved with the old loudness number keeps matching: that number is dropped on load")
    func oldVoicePrintMigrates() throws {
        let oldPrint: [Float] = [-180, 12, -3, 4, -5, 6, -7, 8, -9, 10, -11, 1.5, -0.5]
        let other: [Float] = [1, 2, 3]
        let saved = AppSettings(
            engine: .whisperKit,
            languageCode: "he",
            preferredInputUID: nil,
            speakerProfiles: [
                SpeakerProfile(name: "old", embedding: oldPrint),
                SpeakerProfile(name: "current", embedding: Array(oldPrint.dropFirst())),
                SpeakerProfile(name: "other", embedding: other),
            ],
            creditLine: "Arbel"
        )
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(saved))
        #expect(decoded.speakerProfiles.map(\.embedding) == [Array(oldPrint.dropFirst()), Array(oldPrint.dropFirst()), other])
        #expect(decoded.speakerProfiles.map(\.embedding.count).prefix(2).allSatisfy { $0 == SpeakerProfile.voicePrintLength })
    }

    @Test("loading with no file on disk yet returns defaults instead of throwing")
    func loadWithMissingFileReturnsDefault() {
        let missingURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ozen-settings-missing-\(UUID()).json")
        let store = SettingsStore(fileURL: missingURL)
        #expect(store.load() == AppSettings.default)
    }

    @Test("save then load returns exactly what was saved")
    func saveThenLoadRoundTrips() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ozen-settings-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }

        let store = SettingsStore(fileURL: url)
        var settings = AppSettings.default
        settings.preferredInputUID = "usb-lav-1"
        settings.speakerProfiles = [SpeakerProfile(name: "Chen", embedding: [1, 2, 3])]

        try store.save(settings)
        let loaded = store.load()
        #expect(loaded == settings)
    }

    @Test("a corrupted settings file falls back to defaults instead of crashing the app")
    func corruptedFileFallsBackToDefault() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ozen-settings-corrupt-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }

        try Data("not valid json".utf8).write(to: url)
        let store = SettingsStore(fileURL: url)
        defer { try? FileManager.default.removeItem(at: store.damagedCopyURL) }
        #expect(store.load() == AppSettings.default)
    }

    @Test("a damaged settings file is kept aside, so saving the defaults doesn't destroy it")
    func damagedFileKeptAside() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-settings-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("ozen-settings.json")
        try Data("{\"speakerProfiles\": [trunc".utf8).write(to: url)
        let store = SettingsStore(fileURL: url)

        let loaded = store.load()
        try store.save(loaded)
        let keptAfterSave = try String(contentsOf: store.damagedCopyURL, encoding: .utf8)
        try Data("second damage".utf8).write(to: url)
        _ = store.load()

        #expect(loaded == AppSettings.default)
        #expect(store.damagedCopyURL.lastPathComponent == "ozen-settings.damaged.json")
        #expect(keptAfterSave == "{\"speakerProfiles\": [trunc")
        let kept = try String(contentsOf: store.damagedCopyURL, encoding: .utf8)
        #expect(kept == "second damage")
    }

    @Test("a readable file, or no file at all, leaves nothing aside")
    func nothingAsideWhenFine() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-settings-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = SettingsStore(fileURL: folder.appendingPathComponent("ozen-settings.json"))
        _ = store.load()
        try store.save(.default)
        _ = store.load()
        #expect(!FileManager.default.fileExists(atPath: store.damagedCopyURL.path))
    }

    @Test("a settings file from an older build (missing every newer key) still loads, keeping its speaker profiles")
    func olderFileDecodesWithDefaults() throws {
        let legacy = """
        {"engine":"appleSpeech","languageCode":"he","preferredInputUID":"airpods-1",
         "speakerProfiles":[{"id":"1E2B4D2A-6C5F-4F1B-9C3E-000000000001","name":"סבתא","embedding":[0.5,0.25]}],
         "creditLine":"whatever an old build wrote"}
        """
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(legacy.utf8))

        #expect(decoded.engine == .appleSpeech)
        #expect(decoded.preferredInputUID == "airpods-1")
        #expect(decoded.speakerProfiles.map(\.name) == ["סבתא"])
        #expect(decoded.whisperModelVariant == AppSettings.default.whisperModelVariant)
        #expect(decoded.allowServerFallbackForAppleSpeech == false)
        #expect(decoded.display == .default)
        #expect(decoded.hapticOnSpeechResume == true)
        #expect(decoded.speakerSimilarityThreshold == 0.45)
        #expect(decoded.keywordAlerts.isEmpty)
        #expect(decoded.soundAlerts == .default)
        #expect(decoded.saveHistory == true)
        #expect(decoded.quickPhrases == AppSettings.defaultQuickPhrases)
        #expect(decoded.speechRate == 0.45)
        #expect(decoded.vocabulary.isEmpty)
        #expect(decoded.hasCompletedOnboarding == false)
        #expect(decoded.notifyWhenInBackground == true)
        // The credit line is owned by the build, not the file.
        #expect(decoded.creditLine == "Arbel")
    }

    @Test("an empty JSON object decodes to the defaults, but for the cloud service, which a file from before the choice meant as OpenRouter")
    func emptyObjectIsDefaults() throws {
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        var expected = AppSettings.default
        expected.cloudProvider = .openRouter
        #expect(decoded == expected)
    }

    @Test("the model shown for a conversation is the one its engine used")
    func modelDescription() {
        var settings = AppSettings.default
        settings.whisperModelVariant = "small"
        settings.cloudProvider = .openRouter
        settings.cloudModel = CloudSpeech.accurateModel
        settings.engine = .whisperKit
        let whisper = settings.modelDescription
        settings.engine = .cloud
        let cloud = settings.modelDescription
        settings.engine = .appleSpeech
        let apple = settings.modelDescription
        #expect(whisper == "small")
        #expect(cloud == CloudSpeech.accurateModel)
        #expect(apple == nil)
    }

    @Test("an empty cloud model name falls back to the default model")
    func emptyCloudModel() throws {
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"cloudModel":""}"#.utf8))
        #expect(decoded.cloudModel == CloudSpeech.accurateModel)
        #expect(decoded.display.autoHideControls)
        #expect(decoded.appLanguage == .system)
    }

    @Test("settings from before the cloud service choice keep OpenRouter, a service this build doesn't know falls back to it, a chosen one is kept")
    func cloudProvider() throws {
        let old = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"cloudModel":"google/gemini-3.1-flash-lite"}"#.utf8))
        #expect(old.cloudProvider == .openRouter)
        #expect(old.chosenCloudModel == "google/gemini-3.1-flash-lite")
        let unknown = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"cloudProvider":"someday"}"#.utf8))
        #expect(unknown.cloudProvider == .openRouter)
        var settings = AppSettings.default
        settings.cloudProvider = .deepgram
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(decoded.cloudProvider == .deepgram)
    }

    @Test("a new install starts on the recommended cloud service, Soniox; saved settings without one keep OpenRouter, whose key they were set up with")
    func cloudProviderForNewInstalls() throws {
        #expect(AppSettings.default.cloudProvider == .soniox)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(AppSettings.default))
        #expect(decoded.cloudProvider == .soniox)
        let saved = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"engine":"cloud"}"#.utf8))
        #expect(saved.cloudProvider == .openRouter)
    }

    @Test("a cloud model left from another service is never sent to the chosen one")
    func cloudModelBelongsToTheService() {
        var settings = AppSettings.default
        settings.cloudProvider = .openRouter
        settings.cloudModel = CloudSpeech.fastModel
        #expect(settings.chosenCloudModel == CloudSpeech.fastModel)
        settings.cloudProvider = .deepgram
        #expect(settings.chosenCloudModel == CloudProvider.deepgram.defaultModel)
        #expect(CloudProvider.deepgram.models.contains(settings.chosenCloudModel))
        settings.engine = .cloud
        #expect(settings.modelDescription == settings.chosenCloudModel)
    }

    @Test("a language name from a newer build falls back to following the phone")
    func unknownLanguage() throws {
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"appLanguage":"klingon"}"#.utf8))
        #expect(decoded.appLanguage == .system)
    }

    @Test("newer settings round-trip through JSON intact")
    func newFieldsRoundTrip() throws {
        var settings = AppSettings.default
        settings.whisperModelVariant = "large-v3_turbo"
        settings.allowServerFallbackForAppleSpeech = true
        settings.cloudModel = CloudSpeech.accurateModel
        settings.appLanguage = .english
        settings.display = DisplayPreferences(fontSize: 44, theme: .highContrast, boldText: true, showSpeakerNames: false, keepScreenAwake: false, autoHideControls: false)
        settings.hapticOnSpeechResume = false
        settings.speakerSimilarityThreshold = 0.6
        settings.homeServerBeam = 2
        settings.keywordAlerts = [KeywordAlert(phrase: "סבתא"), KeywordAlert(phrase: "תרופה", isEnabled: false)]
        settings.soundAlerts = SoundAlertPreferences(isEnabled: true, minimumImportance: .high, mutedIdentifiers: ["music"])
        settings.saveHistory = false
        settings.quickPhrases = ["כן", "לא"]
        settings.speechRate = 0.6
        settings.vocabulary = ["אבי", "רותי"]
        settings.hasCompletedOnboarding = true
        settings.notifyWhenInBackground = false

        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
        #expect(decoded == settings)
    }

    @Test("an out-of-range speech rate is clamped so the voice stays intelligible")
    func speechRateClamped() throws {
        let fast = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"speechRate":5}"#.utf8))
        #expect(fast.speechRate == 0.7)
        let slow = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"speechRate":0}"#.utf8))
        #expect(slow.speechRate == 0.2)
    }

    @Test("an out-of-range saved font size is clamped on load rather than rendering unreadable text")
    func fontSizeClamped() throws {
        let tiny = try JSONDecoder().decode(DisplayPreferences.self, from: Data(#"{"fontSize":4}"#.utf8))
        #expect(tiny.fontSize == DisplayPreferences.minimumFontSize)
        let huge = try JSONDecoder().decode(DisplayPreferences.self, from: Data(#"{"fontSize":400}"#.utf8))
        #expect(huge.fontSize == DisplayPreferences.maximumFontSize)
    }

    @Test("the README's and the features page's text size range is the one the slider and the pinch allow")
    func readmeFontRange() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let readme = try String(contentsOf: root.appendingPathComponent("README.md"), encoding: .utf8)
        let features = try String(contentsOf: root.appendingPathComponent("docs/features.md"), encoding: .utf8)
        let low = Int(DisplayPreferences.minimumFontSize), high = Int(DisplayPreferences.maximumFontSize)
        #expect(readme.contains("Text from \(low) to \(high) points"))
        #expect(features.contains("text from \(low) to \(high) points"))
        #expect(features.contains("Text size \(low) to \(high) points"))
    }

    @Test("a pinch lands on a whole-point size inside the readable range")
    func pinchFontSize() {
        #expect(DisplayPreferences.fontSize(30, scaledBy: 1.2) == 36)
        #expect(DisplayPreferences.fontSize(30, scaledBy: 1.017) == 31)
        #expect(DisplayPreferences.fontSize(30, scaledBy: 10) == DisplayPreferences.maximumFontSize)
        #expect(DisplayPreferences.fontSize(30, scaledBy: 0.1) == DisplayPreferences.minimumFontSize)
        #expect(DisplayPreferences.fontSize(30, scaledBy: 0) == 30)
        #expect(DisplayPreferences.fontSize(30, scaledBy: .nan) == 30)
    }

    @Test("a saved line is never smaller than the phone's own body text, nor than seven tenths of the captions")
    func savedLineSize() {
        #expect(DisplayPreferences.savedLineSize(captionSize: 30, bodySize: 17) == 21)
        #expect(DisplayPreferences.savedLineSize(captionSize: 20, bodySize: 17) == 17)
        #expect(DisplayPreferences.savedLineSize(captionSize: 30, bodySize: 53) == 53)
        #expect(DisplayPreferences.savedLineSize(captionSize: 64, bodySize: 23) == 64 * 0.7)
    }
}

@Suite("AppSettings on a fresh install")
struct AppSettingsFreshInstallTests {
    @Test("saving works even when the folder doesn't exist yet, and the walkthrough stays done")
    func savesIntoMissingFolder() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-fresh-\(UUID())")
        defer { try? FileManager.default.removeItem(at: base) }
        let url = base.appendingPathComponent("Application Support").appendingPathComponent("ozen-settings.json")
        let store = SettingsStore(fileURL: url)

        var settings = store.load()
        settings.hasCompletedOnboarding = true
        try store.save(settings)

        #expect(SettingsStore(fileURL: url).load().hasCompletedOnboarding)
    }
}

@Suite("AppSettings offer of the recommended model")
struct BetterModelOfferTests {
    @Test("offered to a phone still on Small from before it stopped being the default, until taken")
    func offer() throws {
        let onSmall = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"hasCompletedOnboarding":true,"whisperModelVariant":"small"}"#.utf8))
        #expect(onSmall.offersBetterModel())
        #expect(onSmall.runsWeakerModel)

        var switched = onSmall
        switched.whisperModelVariant = WhisperModelCatalog.recommendedVariant
        #expect(switched.offersBetterModel() == false)
        #expect(switched.runsWeakerModel == false)
    }

    @Test("\"Not now\" puts the offer away for three days, then two weeks, then two months, never for good")
    func snooze() throws {
        let day = 86_400.0
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var settings = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"hasCompletedOnboarding":true,"whisperModelVariant":"small"}"#.utf8))

        settings.snoozeBetterModelOffer(from: start)
        let saved = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(saved.offersBetterModel(at: start.addingTimeInterval(2.9 * day)) == false)
        #expect(saved.offersBetterModel(at: start.addingTimeInterval(3.1 * day)))

        settings.snoozeBetterModelOffer(from: start)
        #expect(settings.offersBetterModel(at: start.addingTimeInterval(13 * day)) == false)
        #expect(settings.offersBetterModel(at: start.addingTimeInterval(15 * day)))

        settings.snoozeBetterModelOffer(from: start)
        settings.snoozeBetterModelOffer(from: start)
        #expect(settings.offersBetterModel(at: start.addingTimeInterval(59 * day)) == false)
        #expect(settings.offersBetterModel(at: start.addingTimeInterval(61 * day)))
    }

    @Test("the count of \"Not now\" survives a relaunch, so the next one still waits two weeks")
    func declinesSurviveRelaunch() throws {
        let day = 86_400.0
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var settings = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"hasCompletedOnboarding":true,"whisperModelVariant":"small"}"#.utf8))
        settings.snoozeBetterModelOffer(from: start)

        var relaunched = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(relaunched.betterModelOfferDeclines == 1)
        relaunched.snoozeBetterModelOffer(from: start)
        #expect(relaunched.offersBetterModel(at: start.addingTimeInterval(13 * day)) == false)

        let damaged = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"hasCompletedOnboarding":true,"whisperModelVariant":"small","betterModelOfferDeclines":-4}"#.utf8))
        #expect(damaged.betterModelOfferDeclines == 0)
    }

    @Test("a phone that turned the offer down for good in an older build is asked once more")
    func oldDismissal() throws {
        let old = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"hasCompletedOnboarding":true,"whisperModelVariant":"small","betterModelOfferDismissed":true}"#.utf8))
        #expect(old.offersBetterModel())
    }

    @Test("not offered to a fresh install, to a phone still in the walkthrough, or to one on another engine")
    func notOffered() throws {
        #expect(AppSettings.default.offersBetterModel() == false)

        let inWalkthrough = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"whisperModelVariant":"small"}"#.utf8))
        #expect(inWalkthrough.offersBetterModel() == false)

        var onApple = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"hasCompletedOnboarding":true,"whisperModelVariant":"small"}"#.utf8))
        onApple.engine = .appleSpeech
        #expect(onApple.offersBetterModel() == false)

        var onCloud = onApple
        onCloud.engine = .cloud
        #expect(onCloud.offersBetterModel() == false)
    }
}

@Suite("AppSettings offer to set up the name alert")
struct NameAlertOfferTests {
    @Test("offered to a phone set up before the walkthrough asked, until a word is added or it's turned down")
    func offer() throws {
        let fromOlderBuild = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"hasCompletedOnboarding":true}"#.utf8))
        #expect(fromOlderBuild.nameAlertOfferDismissed == false)
        #expect(fromOlderBuild.offersNameAlert)

        var withName = fromOlderBuild
        withName.keywordAlerts = [KeywordAlert(phrase: "רותי")]
        #expect(withName.offersNameAlert == false)

        var turnedDown = fromOlderBuild
        turnedDown.nameAlertOfferDismissed = true
        let roundTripped = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(turnedDown))
        #expect(roundTripped.offersNameAlert == false)

        // During the walkthrough its own page asks instead.
        #expect(AppSettings.default.offersNameAlert == false)
    }
}

@Suite("Saved speakers list")
struct SavedSpeakerTests {
    @Test("a name saved for several voices is one person, listed where it was first saved")
    func groupsByName() {
        let first = SpeakerProfile(name: "Dana", embedding: [1])
        let other = SpeakerProfile(name: "Avi", embedding: [2])
        let second = SpeakerProfile(name: "Dana", embedding: [3])
        let speakers = SavedSpeaker.grouping([first, other, second])
        #expect(speakers.map(\.name) == ["Dana", "Avi"])
        #expect(speakers.first?.profileIDs == [first.id, second.id])
        #expect(speakers.last?.profileIDs == [other.id])
        #expect(SavedSpeaker.grouping([]).isEmpty)
    }

    @Test("every interface language has its own ready-made phrases, same count as Hebrew, and an untouched list switches to them")
    func quickPhrasesInEveryLanguage() {
        let hebrew = AppSettings.defaultQuickPhrases
        var seen: Set<[String]> = []
        for language in UILanguage.allCases {
            let phrases = AppSettings.defaultQuickPhrases(for: language)
            #expect(phrases.count == hebrew.count, "\(language)")
            #expect(!phrases.contains { $0.isEmpty }, "\(language)")
            seen.insert(phrases)
        }
        #expect(seen.count == UILanguage.allCases.count)
        let arabic = AppSettings.defaultQuickPhrases(for: .arabic)
        #expect(AppSettings.displayedQuickPhrases(stored: hebrew, language: .arabic) == arabic)
        #expect(AppSettings.displayedQuickPhrases(stored: arabic, language: .russian) == AppSettings.defaultQuickPhrases(for: .russian))
        #expect(AppSettings.displayedQuickPhrases(stored: arabic, language: .hebrew) == hebrew)
    }

    @Test("the untouched ready-made phrases follow the app's language, an edited list does not")
    func quickPhrasesFollowLanguage() {
        let hebrew = AppSettings.defaultQuickPhrases
        let english = AppSettings.defaultQuickPhrasesEnglish
        #expect(hebrew.count == english.count)
        // Stored as Hebrew until anyone chooses: English shows the English list.
        #expect(AppSettings.displayedQuickPhrases(stored: hebrew, language: .english) == english)
        #expect(AppSettings.displayedQuickPhrases(stored: hebrew, language: .hebrew) == hebrew)
        // And back again.
        #expect(AppSettings.displayedQuickPhrases(stored: english, language: .hebrew) == hebrew)
        // A list she has changed is hers, in either language.
        let edited = hebrew + ["תודה רבה"]
        #expect(AppSettings.displayedQuickPhrases(stored: edited, language: .english) == edited)
        #expect(AppSettings.displayedQuickPhrases(stored: [], language: .english).isEmpty)
    }

    @Test("the first phrase says the speaker did not understand, apart from the ask to repeat")
    func firstPhraseIsNotTheRepeatRequest() {
        for language in UILanguage.allCases {
            let phrases = AppSettings.defaultQuickPhrases(for: language)
            #expect(phrases[0] != phrases[1], "\(language)")
        }
        let russian = AppSettings.defaultQuickPhrases(for: .russian)
        #expect(!russian[0].contains("повторите"))
    }

    @Test("no ready-made phrase speaks in the feminine in any language")
    func quickPhrasesAreGenderNeutral() {
        let markers = ["קוראת", "поняла", "зрозуміла", "समझी", "रही हूँ", "रहे हैं", "Obrigada"]
        for language in UILanguage.allCases {
            for phrase in AppSettings.defaultQuickPhrases(for: language) {
                for marker in markers {
                    #expect(!phrase.contains(marker), "\(language): \(phrase)")
                }
            }
        }
    }

    @Test("a list saved with the older feminine wording counts as unedited and follows the language")
    func oldFeminineListsMigrate() {
        let hebrew = ["רגע, לא הבנתי", "אפשר לחזור על זה?", "לאט יותר בבקשה", "דברו קרוב יותר לטלפון, בבקשה", "אני קוראת את הכתוביות, תנו לי רגע", "כן", "לא", "תודה", "בואו נדבר אחד אחד"]
        let russian = ["Подождите, я не поняла", "Можете повторить?", "Помедленнее, пожалуйста", "Говорите ближе к телефону, пожалуйста", "Я читаю субтитры, дайте мне минутку", "Да", "Нет", "Спасибо", "Давайте говорить по одному"]
        let ukrainian = ["Зачекайте, я не зрозуміла", "Можете повторити?", "Повільніше, будь ласка", "Говоріть ближче до телефону, будь ласка", "Я читаю субтитри, дайте мені хвилинку", "Так", "Ні", "Дякую", "Давайте говорити по одному"]
        let hindi = ["रुकिए, मैं समझी नहीं", "क्या आप दोबारा कह सकते हैं?", "कृपया धीरे बोलिए", "कृपया फ़ोन के पास आकर बोलिए", "मैं कैप्शन पढ़ रही हूँ, मुझे एक पल दीजिए", "हाँ", "नहीं", "धन्यवाद", "चलिए, एक-एक करके बोलें"]
        let portuguese = ["Espere, não percebi", "Pode repetir?", "Mais devagar, por favor", "Fale mais perto do telemóvel, por favor", "Estou a ler as legendas, dê-me um momento", "Sim", "Não", "Obrigada", "Vamos falar um de cada vez"]
        let english = AppSettings.defaultQuickPhrasesEnglish
        for old in [hebrew, russian, ukrainian, hindi, portuguese] {
            #expect(AppSettings.displayedQuickPhrases(stored: old, language: .english) == english)
        }
        #expect(AppSettings.displayedQuickPhrases(stored: hebrew, language: .hebrew) == AppSettings.defaultQuickPhrases)
        var edited = hebrew
        edited[0] = "רגע"
        #expect(AppSettings.displayedQuickPhrases(stored: edited, language: .english) == edited)
        var editedRussian = russian
        editedRussian.append("Ещё")
        #expect(AppSettings.displayedQuickPhrases(stored: editedRussian, language: .english) == editedRussian)
        let current = AppSettings.defaultQuickPhrases(for: .russian)
        #expect(AppSettings.displayedQuickPhrases(stored: current, language: .english) == english)
    }

    @Test("the home computer's beam defaults to 5, and a file outside 1...7 gets the nearest edge")
    func homeServerBeamClamped() throws {
        func decoded(_ json: String) throws -> AppSettings {
            try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        }
        #expect(AppSettings.default.homeServerBeam == 5)
        #expect(try decoded("{}").homeServerBeam == 5)
        #expect(try decoded(#"{"homeServerBeam":3}"#).homeServerBeam == 3)
        #expect(try decoded(#"{"homeServerBeam":7}"#).homeServerBeam == 7)
        #expect(try decoded(#"{"homeServerBeam":9}"#).homeServerBeam == 7)
        #expect(try decoded(#"{"homeServerBeam":-2}"#).homeServerBeam == 1)
        #expect(try decoded(#"{"homeServerBeam":"fast"}"#).homeServerBeam == 5)
    }

    @Test("the match-the-phone look is saved and read back, and a look this build doesn't know falls back to the default")
    func matchPhoneTheme() throws {
        var display = DisplayPreferences.default
        display.theme = .matchPhone
        let data = try JSONEncoder().encode(display)
        #expect(try JSONDecoder().decode(DisplayPreferences.self, from: data).theme == .matchPhone)
        let unknown = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "matchPhone", with: "sepia")
        #expect(try JSONDecoder().decode(DisplayPreferences.self, from: Data(unknown.utf8)).theme == DisplayPreferences.default.theme)
    }

    @Test("a pick made by hand is saved, is absent from older settings, and keeps its model through a language change it can serve")
    func handPickSaved() throws {
        let older = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"whisperModelVariant":"base"}"#.utf8))
        #expect(older.handPickedWhisperVariant == nil)
        #expect(!older.keepsHandPick(in: .arabic))

        var picked = older
        picked.handPickedWhisperVariant = "base"
        let read = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(picked))
        #expect(read.keepsHandPick(in: .arabic))

        var other = read
        other.whisperModelVariant = "small"
        #expect(!other.keepsHandPick(in: .arabic))

        var hebrewOnly = AppSettings.default
        hebrewOnly.handPickedWhisperVariant = hebrewOnly.whisperModelVariant
        #expect(hebrewOnly.keepsHandPick(in: .hebrew))
        #expect(!hebrewOnly.keepsHandPick(in: .english))
    }

    @Test("a slow phone with Base and Small is recommended Base for English and Small for Arabic, the case the app's restart test relies on")
    func slowPhoneRecommendations() {
        let slow = LivePassMeasurement(variant: "base", averageSeconds: InferenceCadence.baseSeconds * 1.5, passes: DeviceModelAdvisor.minimumMeasuredPasses)
        let check = DeviceModelCheck(deviceName: "iPhone", supported: ["openai_whisper-base", "openai_whisper-small"], measurement: slow, checkedAt: 5)
        #expect(DeviceModelAdvisor.recommendedVariant(for: .english, on: check) == "base")
        #expect(DeviceModelAdvisor.recommendedVariant(for: .arabic, on: check) == "small")
    }

    @Test("a Hebrew-only model is replaced when the language leaves Hebrew, recommended or not, hand-picked or not")
    func hebrewOnlyNeverStaysOutsideHebrew() {
        var settings = AppSettings.default
        settings.whisperModelVariant = "ivrit-large-v3-turbo-8bit"
        #expect(settings.followsRecommendation(into: .english, kept: nil))
        settings.handPickedWhisperVariant = settings.whisperModelVariant
        #expect(settings.followsRecommendation(into: .english, kept: nil))
        #expect(!settings.followsRecommendation(into: .hebrew, kept: nil))
    }
}
