import Foundation

/// One person's saved voice profile: a reference embedding recorded during
/// enrollment, used to seed `EmbeddingClusterer` so their turns are labeled
/// by name from the very first utterance instead of only after the app
/// happens to cluster them correctly on its own.
public struct SpeakerProfile: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var name: String
    public var embedding: [Float]
    /// The person asked not to be captioned (they read the captions aloud).
    /// Kept on each print, and written only when on: a file with nobody
    /// hidden is the same as before the choice existed.
    public var hidden: Bool

    public init(id: UUID = UUID(), name: String, embedding: [Float], hidden: Bool = false) {
        self.id = id
        self.name = name
        self.embedding = embedding
        self.hidden = hidden
    }

    /// One more print of the person called `name`, hidden when they are.
    public static func another(of name: String, embedding: [Float], among profiles: [SpeakerProfile]) -> SpeakerProfile {
        let isHidden = SavedSpeaker.grouping(profiles).contains { $0.name == name && $0.isHidden }
        return SpeakerProfile(name: name, embedding: embedding, hidden: isHidden)
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, embedding, hidden
    }

    /// By hand: a required `hidden` made every voice saved before it fail to
    /// read, and the list then dropped them all without a word. Missing or
    /// unreadable, it is off and the voice stays.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        embedding = try container.decode([Float].self, forKey: .embedding)
        hidden = container.lenient(Bool.self, forKey: .hidden) ?? false
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(embedding, forKey: .embedding)
        if hidden { try container.encode(true, forKey: .hidden) }
    }
}

/// One person in the saved speakers list, however many voice prints they
/// have. Naming a second voice with a name already saved (the same person
/// heard from across the room, or on a cold day) adds a print rather than
/// a person, so the list shows the name once, and renaming or deleting it
/// covers every print: renaming just one left the other to bring the old
/// name back on the next launch.
public struct SavedSpeaker: Sendable, Equatable, Identifiable {
    public let name: String
    public let profileIDs: [UUID]
    /// Every print is hidden. One that isn't (a hidden and a shown person
    /// joined into one) shows them: hiding somebody else's words is worse.
    public let isHidden: Bool
    public var id: String { name }

    /// The profiles grouped by name, in the order each name was first saved.
    public static func grouping(_ profiles: [SpeakerProfile]) -> [SavedSpeaker] {
        var order: [String] = []
        var ids: [String: [UUID]] = [:]
        var shown: Set<String> = []
        for profile in profiles {
            if ids[profile.name] == nil { order.append(profile.name) }
            ids[profile.name, default: []].append(profile.id)
            if !profile.hidden { shown.insert(profile.name) }
        }
        return order.map { SavedSpeaker(name: $0, profileIDs: ids[$0] ?? [], isHidden: !shown.contains($0)) }
    }
}

/// How the caption screen looks. Every one of these exists because the
/// primary reader is an older person following a conversation in real
/// time: text size and contrast are accessibility controls here, not
/// cosmetics.
public struct DisplayPreferences: Codable, Sendable, Equatable {
    public enum Theme: String, Codable, Sendable, CaseIterable {
        /// White text on black — the default, easiest on the eyes for a
        /// whole conversation.
        case dark
        /// Yellow text on black — the classic high-contrast caption look,
        /// noticeably easier for many readers with reduced vision.
        case highContrast
        /// Black text on white, for bright rooms.
        case light
        /// White on black or black on white, following the phone's own
        /// light/dark setting, so it changes with the room when the phone is
        /// set to switch automatically at sunset.
        case matchPhone
        /// Cool white on navy, with turquoise numbers.
        case ocean
        /// Dark ink on warm ivory, with rust numbers.
        case paper
    }

    public var fontSize: Double
    /// Whether `fontSize` is a size the person picked, with the slider or a
    /// pinch. Until then the captions follow the phone's own text size (see
    /// `fontSize(followingBodySize:)`) and `fontSize` keeps the usual 30:
    /// at iOS's largest text sizes a fixed 30 points came out smaller than
    /// the body text on every other screen.
    public var fontSizeChosen: Bool
    public var theme: Theme
    public var highContrastButtons = false
    public var colorEachSpeaker = false

    public func usesHighContrastButtons(system: Bool) -> Bool {
        highContrastButtons || system
    }

    public var boldText: Bool
    public var showSpeakerNames: Bool
    public var keepScreenAwake: Bool
    /// A small question mark on finished lines the engine was unsure of.
    public var markUncertainLines: Bool
    /// With VoiceOver on, finished lines are read out (or sent to a braille
    /// display) as they arrive. See `CaptionAnnouncer`.
    public var announceNewLines: Bool
    /// Numbers (times, amounts, phone numbers) drawn heavier and in their
    /// own colour. See `NumberEmphasis`.
    public var emphasizeNumbers: Bool
    /// The newest lines on the lock screen, as a Live Activity, while
    /// captions run. See `LockScreenCaptions`.
    public var lockScreenCaptions: Bool
    /// The buttons at the bottom slide away while captions run on their
    /// own, so they don't cover the newest line. See `ControlBarAutoHide`.
    public var autoHideControls: Bool

    public static let minimumFontSize: Double = 20
    public static let maximumFontSize: Double = 64
    /// The size captions start at, and keep while the phone's text is at
    /// its usual size or a little larger.
    public static let usualFontSize: Double = 30

    /// A size other than the usual one counts as chosen.
    public init(
        fontSize: Double = DisplayPreferences.usualFontSize,
        theme: Theme = .dark,
        boldText: Bool = false,
        showSpeakerNames: Bool = true,
        keepScreenAwake: Bool = true,
        markUncertainLines: Bool = true,
        announceNewLines: Bool = true,
        emphasizeNumbers: Bool = true,
        lockScreenCaptions: Bool = true,
        autoHideControls: Bool = true
    ) {
        self.fontSize = fontSize
        self.fontSizeChosen = fontSize != Self.usualFontSize
        self.theme = theme
        self.boldText = boldText
        self.showSpeakerNames = showSpeakerNames
        self.keepScreenAwake = keepScreenAwake
        self.markUncertainLines = markUncertainLines
        self.announceNewLines = announceNewLines
        self.emphasizeNumbers = emphasizeNumbers
        self.lockScreenCaptions = lockScreenCaptions
        self.autoHideControls = autoHideControls
    }

    public static let `default` = DisplayPreferences()

    /// The text size a pinch of `scale` lands on: clamped to the readable
    /// range and rounded to whole points, so a pinch never leaves the
    /// setting at 31.847 or pushes it off either end.
    public static func fontSize(_ base: Double, scaledBy scale: Double) -> Double {
        guard scale.isFinite, scale > 0 else { return min(max(base, minimumFontSize), maximumFontSize) }
        return min(max((base * scale).rounded(), minimumFontSize), maximumFontSize)
    }

    /// A line in History or Starred lines: seven tenths of the captions,
    /// but never below the phone's body text (17 points until she raises
    /// it in iOS). Held at 17 instead, at the largest iOS text sizes the
    /// time and name above each line came out bigger than the line itself.
    public static func savedLineSize(captionSize: Double, bodySize: Double) -> Double {
        max(bodySize, captionSize * 0.7)
    }

    /// The caption size, while none is chosen, on a phone whose body text
    /// is `bodySize` points: 1.35 times the body text in whole points, never
    /// below the usual 30 nor past the slider's end.
    ///
    /// The usual 30 lasts up to iOS's xxLarge text (body 21); xxxLarge (23)
    /// gives 31, and the five accessibility sizes (28, 33, 40, 47 and 53)
    /// give 38, 45, 54, 63 and 64, so the captions stay larger than the
    /// rest of Ozen's words. The 1.35 is what Android shows: Compose scales
    /// large text less than small text, so its 30 sp captions stay at 30 dp
    /// up to a font scale of 150% and reach 38 dp at the largest, 200%,
    /// where the 16 sp body text is 28 dp. At the same body size the two
    /// phones' captions are within a point of each other. Scaling 30 by the
    /// body text instead (UIFontMetrics) gave 41 at xxxLarge and 49 at the
    /// first accessibility size, against Android's 30 and 38.
    public static func fontSize(followingBodySize bodySize: Double) -> Double {
        guard bodySize.isFinite else { return usualFontSize }
        return min(max((bodySize * 1.35).rounded(), usualFontSize), maximumFontSize)
    }

    /// These settings as the screens draw them on a phone whose body text
    /// is `bodySize` points: `fontSize` is the size chosen, or else the one
    /// following the phone. Captions, the lock screen, History, Starred
    /// lines, recordings and the Settings slider all use this one number.
    public func drawn(bodySize: Double) -> DisplayPreferences {
        var drawn = self
        if !fontSizeChosen { drawn.fontSize = Self.fontSize(followingBodySize: bodySize) }
        return drawn
    }

    /// `edited`, a copy of `drawn(bodySize:)` with a change made to it, as
    /// these settings should be saved. A size other than the one drawn was
    /// moved to by hand (the slider, a pinch) and is kept exactly from then
    /// on, whatever the phone's text size; any other change (the theme,
    /// bold text) leaves a size that follows the phone following it; and
    /// `fontSizeChosen` turned off ("Back to the usual size") lets it
    /// follow again.
    public func saving(_ edited: DisplayPreferences, drawnAt bodySize: Double) -> DisplayPreferences {
        var saved = edited
        if edited.fontSize != drawn(bodySize: bodySize).fontSize { saved.fontSizeChosen = true }
        if !saved.fontSizeChosen { saved.fontSize = Self.usualFontSize }
        return saved
    }

    private enum CodingKeys: String, CodingKey {
        case fontSize, fontSizeChosen, theme, boldText, showSpeakerNames, keepScreenAwake, markUncertainLines, announceNewLines, emphasizeNumbers
        case lockScreenCaptions, autoHideControls, highContrastButtons, colorEachSpeaker
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = DisplayPreferences.default
        fontSize = container.lenient(Double.self, forKey: .fontSize) ?? defaults.fontSize
        theme = container.lenient(Theme.self, forKey: .theme) ?? defaults.theme
        highContrastButtons = container.lenient(Bool.self, forKey: .highContrastButtons) ?? defaults.highContrastButtons
        colorEachSpeaker = container.lenient(Bool.self, forKey: .colorEachSpeaker) ?? defaults.colorEachSpeaker
        boldText = container.lenient(Bool.self, forKey: .boldText) ?? defaults.boldText
        showSpeakerNames = container.lenient(Bool.self, forKey: .showSpeakerNames) ?? defaults.showSpeakerNames
        keepScreenAwake = container.lenient(Bool.self, forKey: .keepScreenAwake) ?? defaults.keepScreenAwake
        markUncertainLines = container.lenient(Bool.self, forKey: .markUncertainLines) ?? defaults.markUncertainLines
        announceNewLines = container.lenient(Bool.self, forKey: .announceNewLines) ?? defaults.announceNewLines
        emphasizeNumbers = container.lenient(Bool.self, forKey: .emphasizeNumbers) ?? defaults.emphasizeNumbers
        lockScreenCaptions = container.lenient(Bool.self, forKey: .lockScreenCaptions) ?? defaults.lockScreenCaptions
        autoHideControls = container.lenient(Bool.self, forKey: .autoHideControls) ?? defaults.autoHideControls
        fontSize = min(max(fontSize, Self.minimumFontSize), Self.maximumFontSize)
        // Files from before the size could follow the phone saved 30 even
        // when nobody touched the slider, and "Back to the usual size" saved
        // 30 too; any other number was a choice.
        fontSizeChosen = container.lenient(Bool.self, forKey: .fontSizeChosen) ?? (fontSize != Self.usualFontSize)
    }

    /// `fontSizeChosen` is written only when the number alone doesn't say it
    /// (a chosen 30), so every other file is exactly what an older build
    /// wrote and reads the same there.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(fontSize, forKey: .fontSize)
        if fontSizeChosen != (fontSize != Self.usualFontSize) {
            try container.encode(fontSizeChosen, forKey: .fontSizeChosen)
        }
        try container.encode(theme, forKey: .theme)
        if highContrastButtons { try container.encode(true, forKey: .highContrastButtons) }
        if colorEachSpeaker { try container.encode(true, forKey: .colorEachSpeaker) }
        try container.encode(boldText, forKey: .boldText)
        try container.encode(showSpeakerNames, forKey: .showSpeakerNames)
        try container.encode(keepScreenAwake, forKey: .keepScreenAwake)
        try container.encode(markUncertainLines, forKey: .markUncertainLines)
        try container.encode(announceNewLines, forKey: .announceNewLines)
        try container.encode(emphasizeNumbers, forKey: .emphasizeNumbers)
        try container.encode(lockScreenCaptions, forKey: .lockScreenCaptions)
        try container.encode(autoHideControls, forKey: .autoHideControls)
    }
}

/// Everything Ozen remembers between launches. Small enough that plain
/// `Codable` + a JSON file (see `SettingsStore`) is the right amount of
/// persistence machinery — no database needed for a single-user app.
///
/// Decoding is tolerant of missing keys on purpose: every new setting added
/// in a later build must not throw away the enrolled speaker profiles a
/// previous build saved, so anything absent from the file on disk takes
/// its default instead of failing the whole decode.
public struct AppSettings: Codable, Sendable, Equatable, CustomStringConvertible {
    public var description: String { "AppSettings" }

    public var engine: TranscriptionEngineKind {
        get { storedEngine.value }
        set { storedEngine.set(newValue) }
    }
    private var storedEngine: KeptText<TranscriptionEngineKind>
    public var languageCode: String
    public var preferredInputUID: String?
    public var speakerProfiles: [SpeakerProfile]
    public var creditLine: String
    /// WhisperKit model variant, e.g. "small" or "large-v3_turbo". See
    /// `WhisperModelCatalog` for the options actually offered.
    public var whisperModelVariant: String
    /// The model last picked by hand, cleared by an automatic pick; nil in
    /// settings saved before it existed.
    public var handPickedWhisperVariant: String?
    /// Off by default and only relevant to the Apple engine: iOS may not
    /// ship an on-device Hebrew model on every version, and the only way
    /// to use Apple's recognizer then is to let it send audio to Apple's
    /// servers. That's a privacy decision the user makes explicitly, never
    /// a silent fallback.
    public var allowServerFallbackForAppleSpeech: Bool
    /// The model cloud captions use; one of `cloudProvider`'s models, or
    /// see `chosenCloudModel`. The key itself is kept in the Keychain,
    /// never in this file.
    public var cloudModel: String
    /// Which service cloud captions go to: Soniox, the recommended one,
    /// on a new install. Settings from before there was a choice meant
    /// OpenRouter, whose key they were set up with.
    public var cloudProvider: CloudProvider {
        get { storedCloudProvider.value }
        set { storedCloudProvider.set(newValue) }
    }
    private var storedCloudProvider: KeptText<CloudProvider>
    /// Where the home server is ("192.168.1.20", "pc.example:8765",
    /// "wss://…"); the pairing code is kept in the Keychain, not here.
    public var homeServerAddress: String
    /// The fingerprint of the home computer's own certificate, from a
    /// pairing made on the home Wi-Fi (see `CertificatePin`). Public by
    /// nature, not a secret. Nil when the address has a real certificate
    /// or was paired before the link could be encrypted.
    public var homeServerCertificatePin: String?
    /// How many candidate wordings the home computer weighs for each
    /// finished line. More is slower; past 5 it measured no more accurate
    /// (accuracy/bench_beam2.py), so 5 is the default and 6-7 are there
    /// for the owner to try, not a recommendation.
    public var homeServerBeam: Int
    public static let homeServerBeamRange = 1...7
    public var display: DisplayPreferences
    /// A short buzz when speech resumes after a quiet stretch — the reader
    /// may have looked away from the screen.
    public var hapticOnSpeechResume: Bool
    public var flashCameraLight: Bool
    /// Cosine-similarity threshold for the speaker clusterer; lower merges
    /// more aggressively (fewer phantom "Speaker 3"s), higher splits more.
    /// 0.45 is tuned for the CAM++ neural embedder, whose similarity scores
    /// run much lower between the same speaker than the old MFCC embedder's
    /// did: on LibriSpeech, CAM++ clusters correctly 96.8% of the time at
    /// 0.45, against MFCC's 45.8% at the old default of 0.75.
    public var speakerSimilarityThreshold: Float
    /// Which scale `speakerSimilarityThreshold` was saved on: 1 for files
    /// written before the CAM++ embedder, whose untouched 0.75 was the old
    /// default rather than a choice.
    private var speakerThresholdScale = 2
    /// Words and names that buzz and highlight when spoken.
    public var keywordAlerts: [KeywordAlert]
    /// Doorbell, siren, kettle... shown as banners; see `SoundEventCatalog`.
    public var soundAlerts: SoundAlertPreferences
    /// Keep past conversations on the phone for later reading and search.
    public var saveHistory: Bool
    /// Type-to-speak: ready-made replies the reader can tap instead of
    /// typing, and how fast the phone reads them out.
    public var quickPhrases: [String]
    /// 0...1 as AVSpeechUtterance understands it; 0.45 is a calm pace.
    public var speechRate: Float
    /// Family names, places, medicines — words every engine is told to
    /// expect so they come out spelled right. See `VocabularyHints`.
    public var vocabulary: [String]
    public var wordFixes: [WordFix]
    /// The first-launch walkthrough (what the app does, engine choice,
    /// microphone permission) has been seen once.
    public var hasCompletedOnboarding: Bool
    /// The language of the app's own words (see `Localization`). Captions
    /// stay in the language people speak.
    public var appLanguage: AppLanguage
    /// Doorbell, siren or her name while the app isn't on screen (pocket,
    /// locked phone) also becomes a phone notification.
    public enum ClosedAwayNote: String, Codable, Sendable { case blocked, limited }
    public var closedAwayNote: ClosedAwayNote?
    public var awayNoteDismissed: Bool { closedAwayNote != nil }
    public var notifyWhenInBackground: Bool
    /// Speech models may download over cellular data or in Low Data Mode.
    /// Off by default: a model is hundreds of megabytes.
    public var allowCellularModelDownload: Bool
    /// Saved conversations delete themselves after this long; see
    /// `HistoryRetention`.
    public var historyRetention: HistoryRetention {
        get { storedHistoryRetention.value }
        set { storedHistoryRetention.set(newValue) }
    }
    private var storedHistoryRetention: KeptText<HistoryRetention>
    /// A daily window in which only a `.critical` sound still notifies in
    /// the background; see `QuietHours`.
    public var quietHours: QuietHours
    /// "Not now" was tapped on the caption screen's offer to set up the
    /// alert for her name; see `offersNameAlert`.
    public var nameAlertOfferDismissed: Bool

    /// Whether the caption screen should offer to set up the alert for her
    /// name. The walkthrough asks for it, but only on a fresh install;
    /// phones set up before it did never had the name asked for, and
    /// without it the buzz for her name never comes.
    public var offersNameAlert: Bool {
        hasCompletedOnboarding && keywordAlerts.isEmpty && !nameAlertOfferDismissed
    }

    /// How many times "Not now" was tapped on the caption screen's offer of
    /// the recommended Whisper model, and when the offer may come back.
    /// A single slip of the finger used to hide the offer for good, leaving
    /// the phone on a model that gets most Hebrew words wrong with nothing
    /// on screen saying a better one exists; each "Not now" now only puts
    /// the offer away for longer (see `betterModelOfferSnoozeDays`).
    public var betterModelOfferDeclines: Int
    public var betterModelOfferSnoozedUntil: Double?

    /// What "Test this phone" found out; see `DeviceModelAdvisor`.
    public var deviceModelCheck: DeviceModelCheck?

    /// Models whose "Captions ran late" offer was put away on a phone; see
    /// `ModelFitWatch`.
    public var modelFitOfferDismissed: [ModelFitDismissal]

    /// The phone of whoever set this phone up, as they typed it, for the
    /// button that writes to them (see `HelperContact`). Empty for none.
    public var helperPhone = ""

    public static let betterModelOfferSnoozeDays = [3, 14, 60]

    /// The language people around her speak, which the captions are written
    /// in: `languageCode` as one of the interface's languages, and Hebrew
    /// for a code none of them has, as before there was a choice.
    public var spokenLanguage: UILanguage {
        get { UILanguage.match(languageTag: languageCode) ?? .hebrew }
        set { languageCode = newValue.languageCode.identifier }
    }

    /// Whether the model in use was picked by hand and can still be used
    /// for `language`; one trained for Hebrew alone cannot.
    public func keepsHandPick(in language: UILanguage) -> Bool {
        handPickedWhisperVariant == whisperModelVariant
            && (language == .hebrew || WhisperModelCatalog.option(for: whisperModelVariant)?.isHebrewOnly != true)
    }

    /// Whether a change to `language` takes that language's recommended
    /// model: the model in use is the old one's recommendation, or the one
    /// kept while that downloads, and was not picked by hand; or it was
    /// trained for Hebrew alone and Hebrew is no longer spoken.
    public func followsRecommendation(into language: UILanguage, kept: String?) -> Bool {
        if language != .hebrew, WhisperModelCatalog.option(for: whisperModelVariant)?.isHebrewOnly == true { return true }
        return !keepsHandPick(in: language)
            && (whisperModelVariant == recommendedWhisperVariant || whisperModelVariant == kept)
    }

    public func deviceModelCheck(on deviceName: String) -> DeviceModelCheck? {
        DeviceModelAdvisor.check(deviceModelCheck, onDevice: deviceName)
    }

    /// These settings with a "Test this phone" result from another phone
    /// left out, so the model advice, the first-run test and the walkthrough
    /// all see a phone nobody has tested yet.
    public func forgettingCheckFromAnotherPhone(on deviceName: String) -> AppSettings {
        var here = self
        here.deviceModelCheck = deviceModelCheck(on: deviceName)
        return here
    }

    /// A completed walkthrough won't run its first check again after a
    /// restore. Fit the untouched default before captions can start.
    public func preparedForLaunch(on deviceName: String, check: () -> DeviceModelCheck) -> AppSettings {
        var here = forgettingCheckFromAnotherPhone(on: deviceName)
        guard hasCompletedOnboarding, here.deviceModelCheck == nil else { return here }
        let result = check()
        here.deviceModelCheck = result
        if let fitted = DeviceModelAdvisor.variantAfterFirstCheck(
            current: whisperModelVariant, language: spokenLanguage, check: result, picked: keepsHandPick(in: spokenLanguage)
        ) {
            here.whisperModelVariant = fitted
            here.handPickedWhisperVariant = nil
        }
        return here
    }

    public var walkthroughModelPicked: Bool {
        if deviceModelCheck != nil || keepsHandPick(in: spokenLanguage) { return true }
        // Older settings have no hand-pick marker. Only fit the language's untouched default.
        return handPickedWhisperVariant == nil && whisperModelVariant != WhisperModelCatalog.recommendedVariant(for: spokenLanguage)
    }

    /// The Whisper model recommended for the spoken language.
    public var recommendedWhisperVariant: String {
        DeviceModelAdvisor.recommendedVariant(for: spokenLanguage, on: deviceModelCheck)
    }

    /// Whether the phone runs a Whisper model clearly worse for the spoken
    /// language than the recommended one. Settings says so for as long as
    /// it is true.
    public var runsWeakerModel: Bool {
        engine == .whisperKit && PhoneModelLanguage.anyModelWrites(spokenLanguage) && WhisperModelCatalog.improves(on: whisperModelVariant, with: recommendedWhisperVariant, for: spokenLanguage)
    }

    /// Whether the caption screen should offer the recommended Whisper
    /// model. Phones set up when Small was the default still run it, and
    /// Small gets most Hebrew words wrong; the walkthrough now preselects
    /// the recommended model, so a fresh install is never asked.
    public func offersBetterModel(at now: Date = Date()) -> Bool {
        guard hasCompletedOnboarding, engine == .whisperKit, !keepsHandPick(in: spokenLanguage),
              PhoneModelLanguage.anyModelWrites(spokenLanguage) else { return false }
        // The old speed check could put a phone on Small even when Turbo
        // finished in time. Reuse the download card once, in any language.
        if let timing = deviceModelCheck?.measurement, !timing.lowPower,
           timing.passes >= DeviceModelAdvisor.minimumMeasuredPasses,
           let current = WhisperModelCatalog.option(for: whisperModelVariant),
           let better = WhisperModelCatalog.option(for: recommendedWhisperVariant),
           current.speed > better.speed, PhoneModelLanguage.writes(better.variant, language: spokenLanguage) {
            return betterModelOfferDeclines == 0
        }
        guard runsWeakerModel else { return false }
        guard let until = betterModelOfferSnoozedUntil else { return true }
        return now.timeIntervalSince1970 >= until
    }

    public mutating func snoozeBetterModelOffer(from now: Date = Date()) {
        let days = Self.betterModelOfferSnoozeDays[min(betterModelOfferDeclines, Self.betterModelOfferSnoozeDays.count - 1)]
        betterModelOfferDeclines += 1
        betterModelOfferSnoozedUntil = now.timeIntervalSince1970 + Double(days) * 86_400
    }

    public init(
        engine: TranscriptionEngineKind,
        languageCode: String,
        preferredInputUID: String?,
        speakerProfiles: [SpeakerProfile],
        creditLine: String,
        whisperModelVariant: String = WhisperModelCatalog.defaultVariant,
        allowServerFallbackForAppleSpeech: Bool = false,
        cloudModel: String = CloudSpeech.accurateModel,
        cloudProvider: CloudProvider = .soniox,
        homeServerAddress: String = "",
        homeServerCertificatePin: String? = nil,
        homeServerBeam: Int = 5,
        display: DisplayPreferences = .default,
        hapticOnSpeechResume: Bool = true,
        flashCameraLight: Bool = false,
        speakerSimilarityThreshold: Float = 0.45,
        keywordAlerts: [KeywordAlert] = [],
        soundAlerts: SoundAlertPreferences = .default,
        saveHistory: Bool = true,
        quickPhrases: [String] = AppSettings.defaultQuickPhrases,
        speechRate: Float = 0.45,
        vocabulary: [String] = [],
        wordFixes: [WordFix] = [],
        hasCompletedOnboarding: Bool = false,
        appLanguage: AppLanguage = .system,
        notifyWhenInBackground: Bool = true,
        allowCellularModelDownload: Bool = false,
        historyRetention: HistoryRetention = .forever,
        quietHours: QuietHours = .default,
        nameAlertOfferDismissed: Bool = false,
        betterModelOfferDeclines: Int = 0,
        betterModelOfferSnoozedUntil: Double? = nil,
        deviceModelCheck: DeviceModelCheck? = nil,
        modelFitOfferDismissed: [ModelFitDismissal] = []
    ) {
        self.deviceModelCheck = deviceModelCheck
        self.modelFitOfferDismissed = modelFitOfferDismissed
        self.storedEngine = KeptText(engine)
        self.languageCode = languageCode
        self.preferredInputUID = preferredInputUID
        self.speakerProfiles = speakerProfiles
        self.creditLine = creditLine
        self.whisperModelVariant = whisperModelVariant
        self.allowServerFallbackForAppleSpeech = allowServerFallbackForAppleSpeech
        self.cloudModel = cloudModel
        self.storedCloudProvider = KeptText(cloudProvider)
        self.homeServerAddress = homeServerAddress
        self.homeServerCertificatePin = homeServerCertificatePin
        self.homeServerBeam = min(max(homeServerBeam, Self.homeServerBeamRange.lowerBound), Self.homeServerBeamRange.upperBound)
        self.display = display
        self.hapticOnSpeechResume = hapticOnSpeechResume
        self.flashCameraLight = flashCameraLight
        self.speakerSimilarityThreshold = speakerSimilarityThreshold
        self.keywordAlerts = keywordAlerts
        self.soundAlerts = soundAlerts
        self.saveHistory = saveHistory
        self.quickPhrases = quickPhrases
        self.speechRate = speechRate
        self.vocabulary = VocabularyHints.normalized(vocabulary)
        self.wordFixes = WordFixes.normalized(wordFixes)
        self.hasCompletedOnboarding = hasCompletedOnboarding
        self.appLanguage = appLanguage
        self.notifyWhenInBackground = notifyWhenInBackground
        self.allowCellularModelDownload = allowCellularModelDownload
        self.storedHistoryRetention = KeptText(historyRetention)
        self.quietHours = quietHours
        self.nameAlertOfferDismissed = nameAlertOfferDismissed
        self.betterModelOfferDeclines = betterModelOfferDeclines
        self.betterModelOfferSnoozedUntil = betterModelOfferSnoozedUntil
    }

    /// The phrases a hard-of-hearing person needs most often in
    /// conversation, ready before anyone has typed anything.
    public static let defaultQuickPhrases: [String] = [
        "רגע, לא הבנתי",
        "אפשר לחזור על זה?",
        "לאט יותר בבקשה",
        "דברו קרוב יותר לטלפון, בבקשה",
        "הכתוביות מולי, תנו לי רגע",
        "כן",
        "לא",
        "תודה",
        "בואו נדבר אחד אחד",
    ]

    /// The same ready-made phrases in English, for someone who has the app
    /// in English. Same order and meaning as `defaultQuickPhrases`.
    public static let defaultQuickPhrasesEnglish: [String] = [
        "Wait, I didn't catch that",
        "Could you say that again?",
        "Slower, please",
        "Please speak closer to the phone",
        "I'm reading the captions, give me a moment",
        "Yes",
        "No",
        "Thank you",
        "Let's talk one at a time",
    ]

    /// The ready-made phrases in the other interface languages: same order
    /// and meaning, and the Say screen speaks them aloud, so they are
    /// written as a person would say them, not as button labels. Where a
    /// language marks the speaker's gender they are worded to avoid it, so
    /// they suit any speaker.
    static let otherQuickPhrases: [UILanguage: [String]] = [
        .arabic: ["لحظة، لم أفهم", "ممكن تعيد ذلك؟", "أبطأ من فضلك", "تكلّم أقرب إلى الهاتف من فضلك", "أنا أقرأ الترجمة النصية، أعطني لحظة", "نعم", "لا", "شكرًا", "لنتكلم واحدًا تلو الآخر"],
        .russian: ["Подождите, мне непонятно", "Можете повторить?", "Помедленнее, пожалуйста", "Говорите ближе к телефону, пожалуйста", "Я читаю субтитры, дайте мне минутку", "Да", "Нет", "Спасибо", "Давайте говорить по одному"],
        .amharic: ["ይቅርታ፣ አልገባኝም", "እባክዎ እንደገና ይድገሙት", "እባክዎ ቀስ ብለው ይናገሩ", "እባክዎ ወደ ስልኩ ቀርበው ይናገሩ", "ካፕሽኑን እያነበብኩ ነው፣ ትንሽ ይጠብቁኝ", "አዎ", "አይ", "አመሰግናለሁ", "አንድ በአንድ እንነጋገር"],
        .french: ["Attendez, je n’ai pas compris", "Vous pouvez répéter ?", "Plus lentement, s’il vous plaît", "Parlez plus près du téléphone, s’il vous plaît", "Je lis les sous-titres, laissez-moi un instant", "Oui", "Non", "Merci", "Parlons chacun à notre tour"],
        .spanish: ["Espera, no entendí", "¿Puedes repetirlo?", "Más despacio, por favor", "Habla más cerca del teléfono, por favor", "Estoy leyendo los subtítulos, dame un momento", "Sí", "No", "Gracias", "Hablemos de uno en uno"],
        .ukrainian: ["Зачекайте, мені незрозуміло", "Можете повторити?", "Повільніше, будь ласка", "Говоріть ближче до телефону, будь ласка", "Я читаю субтитри, дайте мені хвилинку", "Так", "Ні", "Дякую", "Давайте говорити по одному"],
        .german: ["Moment, das habe ich nicht verstanden", "Können Sie das wiederholen?", "Langsamer, bitte", "Bitte sprechen Sie näher am Telefon", "Ich lese die Untertitel, einen Moment bitte", "Ja", "Nein", "Danke", "Bitte nacheinander sprechen"],
        .portuguese: ["Espere, não percebi", "Pode repetir?", "Mais devagar, por favor", "Fale mais perto do telemóvel, por favor", "Estou a ler as legendas, dê-me um momento", "Sim", "Não", "Agradeço", "Vamos falar um de cada vez"],
        .chineseSimplified: ["等一下，我没听懂", "可以再说一遍吗？", "请说慢一点", "请靠近手机说话", "我在看字幕，请稍等", "是的", "不是", "谢谢", "我们一个一个说吧"],
        .hindi: ["रुकिए, समझ नहीं आया", "क्या आप दोबारा कह सकते हैं?", "कृपया धीरे बोलिए", "कृपया फ़ोन के पास आकर बोलिए", "कैप्शन पढ़ने के लिए एक पल दीजिए", "हाँ", "नहीं", "धन्यवाद", "चलिए, एक-एक करके बोलें"],
    ]

    private static let legacyQuickPhrases: [[String]] = [
        ["רגע, לא הבנתי", "אפשר לחזור על זה?", "לאט יותר בבקשה", "דברו קרוב יותר לטלפון, בבקשה", "אני קוראת את הכתוביות, תנו לי רגע", "כן", "לא", "תודה", "בואו נדבר אחד אחד"],
        ["Подождите, я не поняла", "Можете повторить?", "Помедленнее, пожалуйста", "Говорите ближе к телефону, пожалуйста", "Я читаю субтитры, дайте мне минутку", "Да", "Нет", "Спасибо", "Давайте говорить по одному"],
        ["Зачекайте, я не зрозуміла", "Можете повторити?", "Повільніше, будь ласка", "Говоріть ближче до телефону, будь ласка", "Я читаю субтитри, дайте мені хвилинку", "Так", "Ні", "Дякую", "Давайте говорити по одному"],
        ["रुकिए, मैं समझी नहीं", "क्या आप दोबारा कह सकते हैं?", "कृपया धीरे बोलिए", "कृपया फ़ोन के पास आकर बोलिए", "मैं कैप्शन पढ़ रही हूँ, मुझे एक पल दीजिए", "हाँ", "नहीं", "धन्यवाद", "चलिए, एक-एक करके बोलें"],
        ["Espere, não percebi", "Pode repetir?", "Mais devagar, por favor", "Fale mais perto do telemóvel, por favor", "Estou a ler as legendas, dê-me um momento", "Sim", "Não", "Obrigada", "Vamos falar um de cada vez"],
    ]

    public static func defaultQuickPhrases(for language: UILanguage) -> [String] {
        switch language {
        case .hebrew: return defaultQuickPhrases
        case .english: return defaultQuickPhrasesEnglish
        default: return otherQuickPhrases[language] ?? defaultQuickPhrasesEnglish
        }
    }

    /// What the Say screen lists. A list nobody has edited is one of the
    /// built-in lists, and follows the app's language: it is stored as
    /// Hebrew before anyone chooses otherwise, so without this, switching
    /// the app to another language left every ready-made phrase in Hebrew.
    /// A list she has changed in any way is hers and is shown as it is.
    public static func displayedQuickPhrases(stored: [String], language: UILanguage) -> [String] {
        UILanguage.allCases.contains { defaultQuickPhrases(for: $0) == stored } || legacyQuickPhrases.contains(stored)
            ? defaultQuickPhrases(for: language)
            : stored
    }

    /// A confirmed pairing replaces the address and the pin together.
    public mutating func usePairing(_ pairing: HomeServerPairing) {
        homeServerAddress = pairing.address
        homeServerCertificatePin = pairing.pin
    }

    /// An address typed in Settings is no longer the one the pin belongs to.
    public mutating func typeHomeServerAddress(_ address: String) {
        guard address != homeServerAddress else { return }
        homeServerAddress = address
        homeServerCertificatePin = nil
    }

    public static let `default` = AppSettings(
        engine: .whisperKit,
        languageCode: "he",
        preferredInputUID: nil,
        speakerProfiles: [],
        creditLine: "Arbel"
    )

    private enum CodingKeys: String, CodingKey {
        case storedEngine = "engine", languageCode, preferredInputUID, speakerProfiles, creditLine
        case whisperModelVariant, handPickedWhisperVariant, allowServerFallbackForAppleSpeech, cloudModel, storedCloudProvider = "cloudProvider", homeServerAddress, homeServerCertificatePin, homeServerBeam, display
        case flashCameraLight
        case hapticOnSpeechResume, speakerSimilarityThreshold, speakerThresholdScale
        case keywordAlerts, soundAlerts, saveHistory
        case quickPhrases, speechRate, vocabulary, wordFixes, hasCompletedOnboarding, appLanguage
        case closedAwayNote, notifyWhenInBackground, allowCellularModelDownload, storedHistoryRetention = "historyRetention"
        case quietHours
        case nameAlertOfferDismissed, betterModelOfferDeclines, betterModelOfferSnoozedUntil, deviceModelCheck, modelFitOfferDismissed, helperPhone
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AppSettings.default
        storedEngine = container.kept(forKey: .storedEngine, standIn: defaults.engine)
        languageCode = container.lenient(String.self, forKey: .languageCode) ?? defaults.languageCode
        preferredInputUID = container.lenient(String.self, forKey: .preferredInputUID)
        speakerProfiles = container.lenientArray(of: SpeakerProfile.self, forKey: .speakerProfiles)?
            .filter(\.isUsable)
            .map(\.withCurrentVoicePrint) ?? []
        // The credit line is not user-editable; whatever an old file says,
        // the current build's text wins.
        creditLine = defaults.creditLine
        whisperModelVariant = container.lenient(String.self, forKey: .whisperModelVariant) ?? defaults.whisperModelVariant
        handPickedWhisperVariant = container.lenient(String.self, forKey: .handPickedWhisperVariant)
        allowServerFallbackForAppleSpeech = container.lenient(Bool.self, forKey: .allowServerFallbackForAppleSpeech) ?? defaults.allowServerFallbackForAppleSpeech
        cloudModel = container.lenient(String.self, forKey: .cloudModel).flatMap { $0.isEmpty ? nil : $0 } ?? defaults.cloudModel
        storedCloudProvider = container.kept(forKey: .storedCloudProvider, standIn: .openRouter)
        homeServerAddress = container.lenient(String.self, forKey: .homeServerAddress) ?? defaults.homeServerAddress
        homeServerCertificatePin = container.lenient(String.self, forKey: .homeServerCertificatePin).flatMap { CertificatePin.isWellFormed($0) ? $0 : nil }
        homeServerBeam = container.lenient(Int.self, forKey: .homeServerBeam)
            .map { min(max($0, Self.homeServerBeamRange.lowerBound), Self.homeServerBeamRange.upperBound) } ?? defaults.homeServerBeam
        display = container.lenient(DisplayPreferences.self, forKey: .display) ?? defaults.display
        hapticOnSpeechResume = container.lenient(Bool.self, forKey: .hapticOnSpeechResume) ?? defaults.hapticOnSpeechResume
        flashCameraLight = container.lenient(Bool.self, forKey: .flashCameraLight) ?? defaults.flashCameraLight
        speakerSimilarityThreshold = container.lenient(Float.self, forKey: .speakerSimilarityThreshold) ?? defaults.speakerSimilarityThreshold
        // The Settings slider's range; a file saying otherwise gets the nearest edge.
        speakerSimilarityThreshold = speakerSimilarityThreshold.isFinite
            ? min(max(speakerSimilarityThreshold, 0.2), 0.95)
            : defaults.speakerSimilarityThreshold
        // Files from before 2026-09-14 saved the old default, 0.75, even when
        // nobody touched the slider; read as a choice, it kept CAM++ from
        // telling voices apart (it wants about 0.45).
        if (container.lenient(Int.self, forKey: .speakerThresholdScale) ?? 1) < 2, speakerSimilarityThreshold == 0.75 {
            speakerSimilarityThreshold = defaults.speakerSimilarityThreshold
        }
        keywordAlerts = container.lenientArray(of: KeywordAlert.self, forKey: .keywordAlerts) ?? defaults.keywordAlerts
        soundAlerts = container.lenient(SoundAlertPreferences.self, forKey: .soundAlerts) ?? defaults.soundAlerts
        saveHistory = container.lenient(Bool.self, forKey: .saveHistory) ?? defaults.saveHistory
        quickPhrases = container.lenient([String].self, forKey: .quickPhrases) ?? defaults.quickPhrases
        speechRate = container.lenient(Float.self, forKey: .speechRate) ?? defaults.speechRate
        speechRate = min(max(speechRate, 0.2), 0.7)
        vocabulary = VocabularyHints.normalized(container.lenient([String].self, forKey: .vocabulary) ?? [])
        wordFixes = WordFixes.normalized(container.lenientArray(of: WordFix.self, forKey: .wordFixes) ?? [])
        hasCompletedOnboarding = container.lenient(Bool.self, forKey: .hasCompletedOnboarding) ?? false
        appLanguage = container.lenient(AppLanguage.self, forKey: .appLanguage) ?? defaults.appLanguage
        closedAwayNote = container.lenient(ClosedAwayNote.self, forKey: .closedAwayNote)
        notifyWhenInBackground = container.lenient(Bool.self, forKey: .notifyWhenInBackground) ?? defaults.notifyWhenInBackground
        allowCellularModelDownload = container.lenient(Bool.self, forKey: .allowCellularModelDownload) ?? defaults.allowCellularModelDownload
        storedHistoryRetention = container.kept(forKey: .storedHistoryRetention, standIn: defaults.historyRetention)
        quietHours = container.lenient(QuietHours.self, forKey: .quietHours) ?? defaults.quietHours
        nameAlertOfferDismissed = container.lenient(Bool.self, forKey: .nameAlertOfferDismissed) ?? defaults.nameAlertOfferDismissed
        betterModelOfferDeclines = max(0, container.lenient(Int.self, forKey: .betterModelOfferDeclines) ?? 0)
        betterModelOfferSnoozedUntil = container.lenient(Double.self, forKey: .betterModelOfferSnoozedUntil)
        deviceModelCheck = container.lenient(DeviceModelCheck.self, forKey: .deviceModelCheck)
        modelFitOfferDismissed = container.lenient([ModelFitDismissal].self, forKey: .modelFitOfferDismissed) ?? []
        helperPhone = container.lenient(String.self, forKey: .helperPhone) ?? ""
    }

    /// The model behind the engine in use, for saved conversations and
    /// diagnostics: the Whisper size or the cloud model. Apple's has none.
    public var modelDescription: String? {
        modelDescription(for: engine)
    }

    /// `cloudModel` when the chosen service has it, else that service's
    /// own default: a model name left from another service means nothing
    /// to this one.
    public var chosenCloudModel: String {
        cloudProvider.models.contains(cloudModel) ? cloudModel : cloudProvider.defaultModel
    }

    /// The model `engine` runs with these settings, which need not be the
    /// chosen engine: the phone's own Whisper covers for the cloud.
    public func modelDescription(for engine: TranscriptionEngineKind) -> String? {
        switch engine {
        case .whisperKit: return whisperModelVariant
        case .cloud: return chosenCloudModel
        case .homeServer: return "home server"
        case .appleSpeech: return nil
        }
    }
}

/// Loads/saves `AppSettings` as JSON at a caller-supplied file URL. Kept
/// separate from `AppSettings` itself, and taking the URL as a parameter
/// rather than reaching for `FileManager` defaults internally, purely so
/// tests can point it at a temp file instead of touching real app storage.
public struct SettingsStore: Sendable {
    private let fileURL: URL
    private let standInBox = StandInBox()

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    /// The saved settings, or the defaults when there are none or the file
    /// can't be read as settings at all. A damaged file is moved aside
    /// first (see `damagedCopyURL`): the next save would otherwise write
    /// the defaults over the only copy of recorded voices, names and alert
    /// words, which take real effort to make again.
    ///
    /// A file that is there but can't be read right now (a read error, or
    /// iOS keeping it locked until the first unlock after a restart) isn't
    /// damaged and stays where it is: `unreadableStandIn` only stands in
    /// for it, and `save` never writes that over it. A damaged file that
    /// can't be moved aside is treated the same way until it can be.
    public func load() -> AppSettings {
        standInBox.withLock { (state: inout StandInBox.State) -> AppSettings in
            var settings = loadSettings(&state)
            state.localPhone = readPhone()
            settings.helperPhone = state.localPhone ?? ""
            return settings
        }
    }

    private func loadSettings(_ state: inout StandInBox.State) -> AppSettings {
        state = StandInBox.State(wasReset: state.wasReset)
        switch read() {
        case .missing:
            return .default
        case .unreadable:
            state = StandInBox.State(settings: Self.unreadableStandIn, unreadable: true, wasReset: state.wasReset)
            return Self.unreadableStandIn
        case .read(let data):
            if let settings = decoded(data) { return settings }
            do {
                try setAside()
                state.wasReset = true
                return .default
            } catch {
                state = StandInBox.State(settings: Self.unreadableStandIn, unreadable: true, wasReset: state.wasReset)
                return Self.unreadableStandIn
            }
        }
    }

    /// Whether the file is there but couldn't be read at the last `load`,
    /// or at the last `save` that had to read it first: the settings in use
    /// then stand in for it, and the caption screen says so before anything
    /// is saved. A missing file (a first run) or a damaged one that was
    /// moved aside is not that.
    /// It stays so until a later `save` or `load` finds the file readable.
    public var isUnreadable: Bool {
        standInBox.withLock { $0.unreadable }
    }

    /// Whether this store has moved a damaged file aside, at a `load` or a
    /// later `save`. It stays so for as long as the store lives.
    public var wasReset: Bool {
        standInBox.withLock { $0.wasReset }
    }

    /// What stands in for a file that is there but can't be read: the
    /// defaults, as for someone who has used the app (the file being there
    /// says so). The first-run guide doesn't take the place of the
    /// captions after a restart that left the file locked, and the caption
    /// screen makes no offer that rests on the defaults, such as the alert
    /// for a name the saved settings may well have. Saves compare against
    /// this stand-in, so neither answer reaches the file unless the person
    /// changes it.
    private static var unreadableStandIn: AppSettings {
        var settings = AppSettings.default
        for answer in standInAnswers { settings[keyPath: answer] = true }
        return settings
    }

    /// The answers `unreadableStandIn` gives in the file's place.
    private static var standInAnswers: [WritableKeyPath<AppSettings, Bool>] {
        [\.hasCompletedOnboarding, \.nameAlertOfferDismissed]
    }

    /// Where a settings file that couldn't be read is kept, next to it:
    /// "ozen-settings.json" becomes "ozen-settings.damaged.json". Only the
    /// latest one is kept.
    public var damagedCopyURL: URL {
        let name = fileURL.deletingPathExtension().lastPathComponent
        return fileURL.deletingLastPathComponent().appendingPathComponent("\(name).damaged.json")
    }

    /// Only regular files count as a damaged copy. Leave links alone.
    public var hasDamagedCopy: Bool {
        standInBox.withLock { (_: inout StandInBox.State) -> Bool in
            var info = stat()
            return lstat(damagedCopyURL.path, &info) == 0 && info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG)
        }
    }

    /// Removes the damaged copy, for use only once the person has confirmed.
    /// True when it is gone or there was none. A folder or a link there is
    /// left alone.
    @discardableResult
    public func deleteDamagedCopy() -> Bool {
        standInBox.withLock { (_: inout StandInBox.State) -> Bool in
            let path = damagedCopyURL.path
            var info = stat()
            guard lstat(path, &info) == 0 else { return errno == ENOENT }
            guard info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else { return false }
            return unlink(path) == 0 || errno == ENOENT
        }
    }

    /// Creates the folder first: on a fresh install iOS hasn't made
    /// Application Support yet, and without this the very first saves
    /// (finishing the walkthrough, say) fail and are forgotten on relaunch.
    ///
    /// After a `load` that couldn't read the file, `settings` began as the
    /// stand-in, not as what the file holds, so the file is read again
    /// first. Still unreadable: nothing is written and this throws
    /// `SettingsFileUnreadable`; the caller keeps its settings in memory
    /// and the next save tries again. Readable again: what changed in
    /// `settings` since the stand-in (or since the last such save) is
    /// added to the file's own settings, so neither the saved voices,
    /// names and alerts nor this session's changes are lost (see
    /// `SettingsJSON.merged`). A caller that goes on holding only its own
    /// settings has later saves added to the file the same way; the app
    /// takes up the whole file instead, with `saveTakingUp`.
    public func save(_ settings: AppSettings) throws {
        _ = try write(settings, takingUp: false)
    }

    /// `save`, for a caller that goes on with what this hands back. Once a
    /// save after a `load` that couldn't read the file reaches it, that is
    /// the file's own settings with this session's changes added, as if
    /// loaded now: the person's language, engine, voices and alert words
    /// come back without waiting for the next launch, and later saves are
    /// written as they are. The stand-in's answers the file says no to (the
    /// first-run guide finished, the name offer turned down) stay as
    /// `settings` has them, so the guide doesn't open over the captions,
    /// and the file keeps its no until the caller's answer changes. Any
    /// other time this hands back `settings`.
    public func saveTakingUp(_ settings: AppSettings) throws -> AppSettings {
        try write(settings, takingUp: true)
    }

    private func write(_ settings: AppSettings, takingUp: Bool) throws -> AppSettings {
        try standInBox.withLock { (state: inout StandInBox.State) throws -> AppSettings in
            var portable = settings
            portable.helperPhone = ""
            let phone = settings.helperPhone
            if phone != (state.localPhone ?? "") {
                try writePhone(phone)
                state.localPhone = phone
            }
            var held = try writeSettings(portable, takingUp: takingUp, state: &state)
            if state.localPhone == nil && takingUp { state.localPhone = readPhone() }
            held.helperPhone = state.localPhone ?? phone
            return held
        }
    }

    private var phoneFolder: URL {
        fileURL.deletingPathExtension().appendingPathExtension("helper")
    }

    private func readPhone() -> String? {
        do {
            return try String(contentsOf: phoneFolder.appendingPathComponent("number"), encoding: .utf8)
        } catch CocoaError.fileReadNoSuchFile {
            return ""
        } catch {
            return nil
        }
    }

    private func writePhone(_ phone: String) throws {
        var folder = phoneFolder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #if canImport(Darwin)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        #endif
        try Data(phone.utf8).write(to: folder.appendingPathComponent("number"), options: .privateFile)
    }

    private func writeSettings(_ settings: AppSettings, takingUp: Bool, state: inout StandInBox.State) throws -> AppSettings {
        var written = settings
        if let base = state.settings {
            switch read() {
            case .unreadable(let error):
                state.unreadable = true
                throw SettingsFileUnreadable(underlying: error)
            case .missing:
                state.unreadable = false
            case .read(let data):
                state.unreadable = false
                if let saved = decoded(data) {
                    written = try SettingsJSON.merged(base: base, mine: settings, theirs: saved)
                } else {
                    do {
                        try setAside()
                        state.wasReset = true
                    } catch {
                        state.unreadable = true
                        throw SettingsFileUnreadable(underlying: error)
                    }
                }
            }
        } else {
            state.keptNo.removeAll { !settings[keyPath: $0] }
            for answer in state.keptNo { written[keyPath: answer] = false }
        }
        let data = try JSONEncoder().encode(written)
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: fileURL, options: .privateFile)
        guard state.settings != nil else { return settings }
        guard written != settings else {
            state.settings = nil
            return settings
        }
        guard takingUp else {
            state.settings = settings
            return settings
        }
        state.settings = nil
        state.keptNo = Self.standInAnswers.filter { settings[keyPath: $0] && !written[keyPath: $0] }
        var held = written
        for answer in state.keptNo { held[keyPath: answer] = true }
        return held
    }

    private enum FileRead {
        case missing
        case unreadable(any Error)
        case read(Data)
    }

    /// Only "no such file" counts as no settings yet; any other failure
    /// means a file may well be there. A plain file standing where one of
    /// its folders should be counts as none too: no file can be there then.
    /// iOS doesn't call that read "no such file", and the caption screen
    /// said at launch that saved settings couldn't be read.
    private func read() -> FileRead {
        do {
            return .read(try Data(contentsOf: fileURL))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return .missing
        } catch {
            return liesUnderAPlainFile ? .missing : .unreadable(error)
        }
    }

    private var liesUnderAPlainFile: Bool {
        var folder = fileURL.deletingLastPathComponent().standardizedFileURL
        var isFolder: ObjCBool = false
        while !FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder) {
            let parent = folder.deletingLastPathComponent().standardizedFileURL
            guard parent != folder else { return false }
            folder = parent
        }
        return !isFolder.boolValue
    }

    private func decoded(_ data: Data) -> AppSettings? {
        var settings = try? JSONDecoder().decode(AppSettings.self, from: data)
        settings?.helperPhone = ""
        return settings
    }

    /// POSIX `rename` replaces an older copy in one step and refuses to
    /// put a file where a folder is, so nothing is deleted beforehand.
    private func setAside() throws {
        guard rename(fileURL.path, damagedCopyURL.path) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
    }
}

/// Why a settings save wrote nothing: the saved file is there but can't be
/// read, and writing would replace it with settings that never saw it.
public struct SettingsFileUnreadable: Error, CustomStringConvertible {
    public let underlying: any Error

    public var description: String {
        "The saved settings can't be read right now, so they were not written over: \(underlying)"
    }
}

/// What a `SettingsStore` keeps about a file it couldn't read.
private final class StandInBox: @unchecked Sendable {
    struct State {
        /// The settings the store handed out or was last given in place of
        /// the file; nil when the caller holds what the file holds.
        var settings: AppSettings?
        /// The file couldn't be read the last time it was tried.
        var unreadable = false
        /// The stand-in's answers a caller took up in place of the file's
        /// no (see `saveTakingUp`): written as no while the caller's stay.
        var keptNo: [WritableKeyPath<AppSettings, Bool>] = []
        /// A damaged file was moved aside (see `wasReset`).
        var wasReset = false
        var localPhone: String?
    }

    private let lock = NSLock()
    private var state = State()

    func withLock<T>(_ body: (inout State) throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body(&state)
    }
}

/// Settings as plain JSON, to add one copy's changes to another.
private enum SettingsJSON: Codable, Equatable {
    case object([String: SettingsJSON])
    case array([SettingsJSON])
    case string(String)
    case bool(Bool)
    case integer(Int64)
    case number(Double)
    case null

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int64.self) {
            self = .integer(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([SettingsJSON].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: SettingsJSON].self))
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .object(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .integer(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }

    /// `theirs` (the file) with the changes from `base` to `mine` (the
    /// caller's settings) added. A value `mine` didn't change keeps the
    /// file's; one it changed is `mine`'s. Lists (voices, names, word
    /// fixes, alerts, muted sounds) are merged by entry: entries `mine`
    /// added join the file's, entries it removed leave them, and the
    /// file's other entries stay. Settings Android writes use the same
    /// rules (`SettingsStore` in AppSettings.kt). The names list (`vocabulary`)
    /// is newest first and cloud recognition reads its first 100, so names
    /// `mine` added go in front of the file's, and one added again moves
    /// to the front instead of staying where the file had it.
    static func merged(base: AppSettings, mine: AppSettings, theirs: AppSettings) throws -> AppSettings {
        func json(_ settings: AppSettings) throws -> SettingsJSON {
            try JSONDecoder().decode(SettingsJSON.self, from: JSONEncoder().encode(settings))
        }
        let result = mergedValue(base: try json(base), mine: try json(mine), theirs: try json(theirs)) ?? .object([:])
        return try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(result))
    }

    private static func listKey(_ item: SettingsJSON) -> String? {
        if case .string(let text) = item { return VocabularyHints.dedupKey(text) }
        return nil
    }

    private static func mergedValue(base: SettingsJSON?, mine: SettingsJSON?, theirs: SettingsJSON?, addedFirst: Bool = false) -> SettingsJSON? {
        if mine == base { return theirs }
        switch (base, mine, theirs) {
        case let (.object(baseFields)?, .object(myFields)?, .object(savedFields)?):
            var result: [String: SettingsJSON] = [:]
            for key in Set(baseFields.keys).union(myFields.keys).union(savedFields.keys) {
                result[key] = mergedValue(base: baseFields[key], mine: myFields[key], theirs: savedFields[key], addedFirst: key == "vocabulary")
            }
            return .object(result)
        case let (.array(baseItems)?, .array(myItems)?, .array(savedItems)?):
            let kept = savedItems.filter { myItems.contains($0) || !baseItems.contains($0) }
            if addedFirst {
                let added = myItems.filter { !baseItems.contains($0) }
                let addedKeys = Set(added.compactMap(listKey))
                return .array(added + kept.filter { !addedKeys.contains(listKey($0) ?? "") || listKey($0) == nil })
            }
            return .array(kept + myItems.filter { !baseItems.contains($0) && !savedItems.contains($0) })
        default:
            return mine
        }
    }
}

extension SpeakerProfile {
    /// A voice print that can be compared and written back to disk: JSON
    /// has no NaN, so one non-finite number would make every later settings
    /// save fail.
    var isUsable: Bool {
        !embedding.isEmpty && embedding.allSatisfy(\.isFinite)
    }

    /// How many numbers a voice print from the MFCC embedder has.
    public static let voicePrintLength = 12

    /// This profile as the current embedder would have made it. Prints
    /// saved by earlier builds had one more number in front, the loudness
    /// of the recording, which made every voice look alike (see
    /// `MFCCSpeakerEmbedder`). The rest of the print is exactly what the
    /// embedder makes now, so dropping it keeps a saved voice working
    /// instead of silently never matching anyone again.
    var withCurrentVoicePrint: SpeakerProfile {
        guard embedding.count == Self.voicePrintLength + 1 else { return self }
        var profile = self
        profile.embedding.removeFirst()
        return profile
    }
}

extension KeyedDecodingContainer {
    /// The value under `key`, or nil when it's missing or can't be read.
    ///
    /// Settings are read leniently one value at a time: a single value a
    /// build doesn't understand (an engine name from a newer version, a
    /// damaged field) falls back to its default instead of failing the
    /// whole file. Failing the whole file meant starting from defaults, and
    /// the next save then overwrote the enrolled voices, vocabulary and
    /// alerts that were still perfectly readable.
    func lenient<T: Decodable>(_ type: T.Type, forKey key: Key) -> T? {
        try? decodeIfPresent(type, forKey: key)
    }

    /// The setting under `key`, or `standIn` when it's missing or can't be
    /// read. Text this build doesn't know (a retention, engine or service
    /// from a newer version) is kept to write back: see `KeptText`.
    func kept<T: RawRepresentable & Equatable & Sendable>(forKey key: Key, standIn: T) -> KeptText<T> where T.RawValue == String {
        guard let raw = lenient(String.self, forKey: key) else { return KeptText(standIn) }
        guard let value = T(rawValue: raw) else { return KeptText(standIn, unread: raw) }
        return KeptText(value)
    }

    /// Like `lenient`, but for a list: an entry that can't be read is
    /// dropped and the rest are kept.
    func lenientArray<T: Decodable>(of type: T.Type, forKey key: Key) -> [T]? {
        guard let entries = try? decodeIfPresent([LenientEntry<T>].self, forKey: key) else { return nil }
        return entries.compactMap(\.value)
    }
}

/// A setting's value, and the text a newer version saved for it that this
/// one couldn't read. The app behaves as `value` (the stand-in) meanwhile,
/// but the file keeps the newer version's text until the person changes
/// the setting: going back to an older version, or from a test version to
/// the store's, mustn't quietly turn "delete after a week" into "keep
/// forever" at the next save of something else.
struct KeptText<Value: RawRepresentable & Equatable & Sendable>: Encodable, Equatable, Sendable where Value.RawValue == String {
    private(set) var value: Value
    private var unread: String?

    init(_ value: Value, unread: String? = nil) {
        self.value = value
        self.unread = unread
    }

    /// Setting what it already holds is no change and keeps the text.
    mutating func set(_ newValue: Value) {
        guard newValue != value else { return }
        value = newValue
        unread = nil
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(unread ?? value.rawValue)
    }
}

private struct LenientEntry<T: Decodable>: Decodable {
    let value: T?

    init(from decoder: any Decoder) throws {
        value = try? T(from: decoder)
    }
}
