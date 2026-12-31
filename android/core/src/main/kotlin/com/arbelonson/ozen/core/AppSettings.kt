package com.arbelonson.ozen.core

import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.LinkOption
import java.nio.file.NoSuchFileException
import java.nio.file.StandardCopyOption
import java.nio.file.attribute.BasicFileAttributes
import java.util.Locale
import java.util.UUID
import kotlin.math.floor
import kotlin.reflect.KMutableProperty1
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/**
 * One person's saved voice profile: a reference embedding recorded during
 * enrollment, used to seed `EmbeddingClusterer` so their turns are labeled
 * by name from the very first utterance instead of only after the app
 * happens to cluster them correctly on its own.
 */
class SpeakerProfile(
    val id: UUID = UUID.randomUUID(),
    var name: String,
    var embedding: FloatArray,
    /**
     * The person asked not to be captioned (they read the captions aloud).
     * Kept on each print, and written only when on: a file with nobody
     * hidden is the same as before the choice existed.
     */
    var hidden: Boolean = false,
) {
    /**
     * A voice print that can be compared and written back to disk: JSON
     * has no NaN, so one non-finite number would make every later settings
     * save fail.
     */
    internal val isUsable: Boolean
        get() = embedding.isNotEmpty() && embedding.all { it.isFinite() }

    /**
     * This profile as the current embedder would have made it. Prints
     * saved by earlier builds had one more number in front, the loudness
     * of the recording, which made every voice look alike (see
     * `MFCCSpeakerEmbedder`). The rest of the print is exactly what the
     * embedder makes now, so dropping it keeps a saved voice working
     * instead of silently never matching anyone again.
     */
    internal val withCurrentVoicePrint: SpeakerProfile
        get() = if (embedding.size == voicePrintLength + 1) {
            SpeakerProfile(id, name, embedding.copyOfRange(1, embedding.size), hidden)
        } else {
            this
        }

    fun copy(id: UUID = this.id, name: String = this.name, embedding: FloatArray = this.embedding, hidden: Boolean = this.hidden) =
        SpeakerProfile(id, name, embedding.copyOf(), hidden)

    override fun equals(other: Any?): Boolean =
        other is SpeakerProfile && id == other.id && name == other.name && embedding.contentEquals(other.embedding) && hidden == other.hidden

    override fun hashCode(): Int = ((id.hashCode() * 31 + name.hashCode()) * 31 + embedding.contentHashCode()) * 31 + hidden.hashCode()

    override fun toString(): String = "SpeakerProfile($id, $name, ${embedding.toList()}, hidden=$hidden)"

    internal fun toJsonObject(): JsonObject = buildJsonObject {
        put("id", settingsUuidText(id))
        put("name", name)
        put("embedding", JsonArray(embedding.map { settingsFloat(it) }))
        if (hidden) put("hidden", true)
    }

    companion object {
        /** How many numbers a voice print from the MFCC embedder has. */
        const val voicePrintLength = 12

        /** One more print of the person called [name], hidden when they are. */
        fun another(name: String, embedding: FloatArray, among: List<SpeakerProfile>): SpeakerProfile =
            SpeakerProfile(name = name, embedding = embedding, hidden = SavedSpeaker.grouping(among).any { it.name == name && it.isHidden })

        internal fun fromElement(element: JsonElement): SpeakerProfile? {
            val container = element as? JsonObject ?: return null
            val id = container["id"].settingsString()?.takeIf { settingsUuidPattern.matches(it) }?.let { UUID.fromString(it) }
                ?: return null
            val name = container["name"].settingsString() ?: return null
            val numbers = container["embedding"] as? JsonArray ?: return null
            val embedding = FloatArray(numbers.size)
            for ((index, number) in numbers.withIndex()) {
                embedding[index] = number.settingsFloat() ?: return null
            }
            return SpeakerProfile(id, name, embedding, container.lenientBoolean("hidden") ?: false)
        }
    }
}

/**
 * One person in the saved speakers list, however many voice prints they
 * have. Naming a second voice with a name already saved (the same person
 * heard from across the room, or on a cold day) adds a print rather than
 * a person, so the list shows the name once, and renaming or deleting it
 * covers every print: renaming just one left the other to bring the old
 * name back on the next launch.
 */
data class SavedSpeaker(
    val name: String,
    val profileIDs: List<UUID>,
    /**
     * Every print is hidden. One that isn't (a hidden and a shown person
     * joined into one) shows them: hiding somebody else's words is worse.
     */
    val isHidden: Boolean = false,
) {
    val id: String get() = name

    companion object {
        /** The profiles grouped by name, in the order each name was first saved. */
        fun grouping(profiles: List<SpeakerProfile>): List<SavedSpeaker> {
            val order = mutableListOf<String>()
            val ids = HashMap<String, MutableList<UUID>>()
            for (profile in profiles) {
                if (ids[profile.name] == null) order.add(profile.name)
                ids.getOrPut(profile.name) { mutableListOf() }.add(profile.id)
            }
            val shown = profiles.filter { !it.hidden }.mapTo(HashSet()) { it.name }
            return order.map { SavedSpeaker(it, ids[it] ?: emptyList(), isHidden = it !in shown) }
        }
    }
}

/**
 * How the caption screen looks. Every one of these exists because the
 * primary reader is an older person following a conversation in real
 * time: text size and contrast are accessibility controls here, not
 * cosmetics.
 */
data class DisplayPreferences(
    val fontSize: Double = 30.0,
    val theme: Theme = Theme.Dark,
    val boldText: Boolean = false,
    val showSpeakerNames: Boolean = true,
    val keepScreenAwake: Boolean = true,
    /** A small question mark on finished lines the engine was unsure of. */
    val markUncertainLines: Boolean = true,
    /**
     * With a screen reader on, finished lines are read out (or sent to a braille
     * display) as they arrive. See `CaptionAnnouncer`.
     */
    val announceNewLines: Boolean = true,
    /**
     * Numbers (times, amounts, phone numbers) drawn heavier and in their
     * own colour. See `NumberEmphasis`.
     */
    val emphasizeNumbers: Boolean = true,
    /**
     * The newest lines on the lock screen while captions run. See
     * `LockScreenCaptions`.
     */
    val lockScreenCaptions: Boolean = true,
    /**
     * The buttons at the bottom slide away while captions run on their
     * own, so they don't cover the newest line. See `ControlBarAutoHide`.
     */
    val autoHideControls: Boolean = true,
) {
    enum class Theme(val rawValue: String) {
        /**
         * White text on black, the default, easiest on the eyes for a
         * whole conversation.
         */
        Dark("dark"),

        /**
         * Yellow text on black, the classic high-contrast caption look,
         * noticeably easier for many readers with reduced vision.
         */
        HighContrast("highContrast"),

        /** Black text on white, for bright rooms. */
        Light("light"),

        /**
         * White on black or black on white, following the phone's own
         * light/dark setting, so it changes with the room when the phone is
         * set to switch automatically at sunset.
         */
        MatchPhone("matchPhone"),

        Ocean("ocean"),
        Paper("paper");

        companion object {
            fun fromRawValue(rawValue: String): Theme? = entries.firstOrNull { it.rawValue == rawValue }
        }
    }

    fun toJson(): String = toJsonObject().toString()

    internal fun toJsonObject(): JsonObject = buildJsonObject {
        put("fontSize", settingsDouble(fontSize))
        put("theme", theme.rawValue)
        put("boldText", boldText)
        put("showSpeakerNames", showSpeakerNames)
        put("keepScreenAwake", keepScreenAwake)
        put("markUncertainLines", markUncertainLines)
        put("announceNewLines", announceNewLines)
        put("emphasizeNumbers", emphasizeNumbers)
        put("lockScreenCaptions", lockScreenCaptions)
        put("autoHideControls", autoHideControls)
    }

    companion object {
        const val minimumFontSize: Double = 20.0
        const val maximumFontSize: Double = 64.0

        val default = DisplayPreferences()

        /**
         * The text size a pinch of [scaledBy] lands on: clamped to the readable
         * range and rounded to whole points, so a pinch never leaves the
         * setting at 31.847 or pushes it off either end.
         */
        fun fontSize(base: Double, scaledBy: Double): Double {
            if (!scaledBy.isFinite() || !(scaledBy > 0)) return minOf(maxOf(base, minimumFontSize), maximumFontSize)
            return minOf(maxOf(roundedAwayFromZero(base * scaledBy), minimumFontSize), maximumFontSize)
        }

        /**
         * A line in History or Starred lines: seven tenths of the captions,
         * but never below the phone's body text (17 points until she raises
         * it in the system settings). Held at 17 instead, at the largest text
         * sizes the time and name above each line came out bigger than the
         * line itself.
         */
        fun savedLineSize(captionSize: Double, bodySize: Double): Double = maxOf(bodySize, captionSize * 0.7)

        /**
         * The room between two caption lines, as on the iPhone: six tenths of
         * the caption size, never under 12. A fixed 12 ran the lines together
         * at the largest sizes, where one line's end met the next one's start.
         */
        fun captionLineSpacing(captionSize: Double): Double = maxOf(12.0, captionSize * 0.6)

        fun fromJson(json: String): DisplayPreferences = fromElement(Json.parseToJsonElement(json))

        internal fun fromElement(element: JsonElement): DisplayPreferences {
            val container = element as? JsonObject ?: throw IllegalArgumentException("display preferences are not an object")
            val defaults = default
            val size = container.lenientDouble("fontSize") ?: defaults.fontSize
            return DisplayPreferences(
                fontSize = minOf(maxOf(size, minimumFontSize), maximumFontSize),
                theme = container.lenientString("theme")?.let { Theme.fromRawValue(it) } ?: defaults.theme,
                boldText = container.lenientBoolean("boldText") ?: defaults.boldText,
                showSpeakerNames = container.lenientBoolean("showSpeakerNames") ?: defaults.showSpeakerNames,
                keepScreenAwake = container.lenientBoolean("keepScreenAwake") ?: defaults.keepScreenAwake,
                markUncertainLines = container.lenientBoolean("markUncertainLines") ?: defaults.markUncertainLines,
                announceNewLines = container.lenientBoolean("announceNewLines") ?: defaults.announceNewLines,
                emphasizeNumbers = container.lenientBoolean("emphasizeNumbers") ?: defaults.emphasizeNumbers,
                lockScreenCaptions = container.lenientBoolean("lockScreenCaptions") ?: defaults.lockScreenCaptions,
                autoHideControls = container.lenientBoolean("autoHideControls") ?: defaults.autoHideControls,
            )
        }
    }
}

/**
 * Everything Ozen remembers between launches. Small enough that a JSON
 * file (see `SettingsStore`) is the right amount of persistence machinery:
 * no database needed for a single-user app.
 *
 * Decoding is tolerant of missing keys on purpose: every new setting added
 * in a later build must not throw away the enrolled speaker profiles a
 * previous build saved, so anything absent from the file on disk takes
 * its default instead of failing the whole decode.
 *
 * A value: its properties are assignable and [copy] gives an independent
 * settings object, the way Swift's struct copies on assignment.
 */
class AppSettings(
    engine: TranscriptionEngineKind,
    var languageCode: String,
    var preferredInputUID: String?,
    var speakerProfiles: List<SpeakerProfile>,
    var creditLine: String,
    /**
     * WhisperKit model variant, e.g. "small" or "large-v3_turbo". See
     * `WhisperModelCatalog` for the options actually offered.
     */
    var whisperModelVariant: String = WhisperModelCatalog.DEFAULT_VARIANT,
    /**
     * Off by default and only relevant to the Apple engine: iOS may not
     * ship an on-device Hebrew model on every version, and the only way
     * to use Apple's recognizer then is to let it send audio to Apple's
     * servers. That's a privacy decision the user makes explicitly, never
     * a silent fallback.
     */
    var allowServerFallbackForAppleSpeech: Boolean = false,
    /**
     * The model cloud captions use; one of `cloudProvider`'s models, or
     * see `chosenCloudModel`. The key itself is kept in the platform's
     * secret store, never in this file.
     */
    var cloudModel: String = CloudSpeech.ACCURATE_MODEL,
    cloudProvider: CloudProvider = CloudProvider.Soniox,
    /**
     * The services the person agreed to send microphone sound and the word
     * lists to. A key is saved for a service only after this; keys saved
     * before the question existed keep working, as on the iPhone.
     */
    var cloudSoundAcknowledged: Set<CloudProvider> = emptySet(),
    /**
     * Where the home server is ("192.168.1.20", "pc.example:8765",
     * "wss://..."); the pairing code is kept in the secret store, not here.
     */
    var homeServerAddress: String = "",
    homeServerBeam: Int = 5,
    var display: DisplayPreferences = DisplayPreferences.default,
    /**
     * A short buzz when speech resumes after a quiet stretch; the reader
     * may have looked away from the screen.
     */
    var hapticOnSpeechResume: Boolean = true,
    /**
     * Cosine-similarity threshold for the speaker clusterer; lower merges
     * more aggressively (fewer phantom "Speaker 3"s), higher splits more.
     * 0.45 is tuned for the CAM++ neural embedder, whose similarity scores
     * run much lower between the same speaker than the old MFCC embedder's
     * did: on LibriSpeech, CAM++ clusters correctly 96.8% of the time at
     * 0.45, against MFCC's 45.8% at the old default of 0.75.
     */
    var speakerSimilarityThreshold: Float = 0.45f,
    /** Words and names that buzz and highlight when spoken. */
    var keywordAlerts: List<KeywordAlert> = emptyList(),
    /** Doorbell, siren, kettle... shown as banners; see `SoundEventCatalog`. */
    var soundAlerts: SoundAlertPreferences = SoundAlertPreferences.default,
    /** Keep past conversations on the phone for later reading and search. */
    var saveHistory: Boolean = true,
    /**
     * Type-to-speak: ready-made replies the reader can tap instead of
     * typing, and how fast the phone reads them out.
     */
    var quickPhrases: List<String> = defaultQuickPhrases,
    /** 0...1 as the speech synthesizer understands it; 0.45 is a calm pace. */
    var speechRate: Float = 0.45f,
    vocabulary: List<String> = emptyList(),
    wordFixes: List<WordFix> = emptyList(),
    /**
     * The first-launch walkthrough (what the app does, engine choice,
     * microphone permission) has been seen once.
     */
    var hasCompletedOnboarding: Boolean = false,
    /**
     * The language of the app's own words (see `Localization`). Captions
     * stay in the language people speak.
     */
    var appLanguage: AppLanguage = AppLanguage.System,
    /**
     * Doorbell, siren or her name while the app isn't on screen (pocket,
     * locked phone) also becomes a phone notification.
     */
    var notifyWhenInBackground: Boolean = true,
    /**
     * Speech models may download over cellular data or in Low Data Mode.
     * Off by default: a model is hundreds of megabytes.
     */
    var allowCellularModelDownload: Boolean = false,
    historyRetention: HistoryRetention = HistoryRetention.Forever,
    /**
     * A daily window in which only a critical sound still notifies in
     * the background; see `QuietHours`.
     */
    var quietHours: QuietHours = QuietHours.default,
    /**
     * "Not now" was tapped on the caption screen's offer to set up the
     * alert for her name; see `offersNameAlert`.
     */
    var nameAlertOfferDismissed: Boolean = false,
    /**
     * How many times "Not now" was tapped on the caption screen's offer of
     * the recommended Whisper model, and when the offer may come back.
     * A single slip of the finger used to hide the offer for good, leaving
     * the phone on a model that gets most Hebrew words wrong with nothing
     * on screen saying a better one exists; each "Not now" now only puts
     * the offer away for longer (see `betterModelOfferSnoozeDays`).
     */
    var betterModelOfferDeclines: Int = 0,
    var betterModelOfferSnoozedUntil: Double? = null,
    /** The file of the phone model she chose, or null for the recommended one; see `PhoneModelCatalog`. */
    var phoneModelFile: String? = null,
    /** The model last picked by hand, once in use; cleared by an automatic pick. Null in settings saved before it existed. */
    var handPickedModelFile: String? = null,
    /** What the phone test last measured, or null before it was run. */
    var phoneSpeed: PhoneSpeed? = null,
    /** How the running model's live passes went in use; see `ModelFitWatch`. */
    var phoneLiveMeasurement: LiveMeasurement? = null,
    /**
     * Model-and-phone keys (see `ModelFitWatch.dismissalKey`) of two kinds: a lighter model she said "Not now" to,
     * and a model she chose by hand against the warning, which is then never offered a swap.
     */
    var modelFitDismissed: List<String> = emptyList(),
    /**
     * The fingerprint of the home computer's own certificate, from the
     * pairing link; with it the home Wi-Fi link is encrypted. Not a secret.
     * An address typed by hand clears it.
     */
    var homeServerCertificatePin: String? = null,
    /**
     * Android: the camera light blinks for an emergency or the door while
     * Ozen is listening away from the screen; see `TorchFlash`. Off by default.
     */
    var flashCameraLight: Boolean = false,
    /** Selects the encrypted code file committed with this address. Older installations use the original file. */
    var homeServerCodeId: UUID? = null,
    /**
     * The phone of whoever set this phone up, as they typed it, for the
     * button that writes to them (see `HelperContact`). Empty for none.
     */
    var helperPhone: String = "",
) {
    /**
     * Text a newer version saved for [engine], [cloudProvider] or
     * [historyRetention] that this one couldn't read, by key. The app
     * behaves as the stand-in value meanwhile, but [toJson] writes the
     * newer version's text back until the person changes that setting:
     * going back to an older version, or from a test version to the
     * store's, mustn't quietly turn "delete after a week" into "keep
     * forever" at the next save of something else. Setting what a
     * setting already holds is no change and keeps the text.
     */
    private val unread = mutableMapOf<String, String>()

    var engine: TranscriptionEngineKind = engine
        set(value) {
            if (value != field) unread.remove("engine")
            field = value
        }

    /**
     * Which service cloud captions go to: Soniox, the recommended one,
     * on a new install. Settings from before there was a choice meant
     * OpenRouter, whose key they were set up with.
     */
    var cloudProvider: CloudProvider = cloudProvider
        set(value) {
            if (value != field) unread.remove("cloudProvider")
            field = value
        }

    /**
     * Saved conversations delete themselves after this long; see
     * `HistoryRetention`.
     */
    var historyRetention: HistoryRetention = historyRetention
        set(value) {
            if (value != field) unread.remove("historyRetention")
            field = value
        }

    var homeServerBeam: Int = minOf(maxOf(homeServerBeam, homeServerBeamRange.first), homeServerBeamRange.last)

    var vocabulary: List<String> = VocabularyHints.normalized(vocabulary)

    var wordFixes: List<WordFix> = WordFixes.normalized(wordFixes)

    /**
     * Whether the caption screen should offer to set up the alert for her
     * name. The walkthrough asks for it, but only on a fresh install;
     * phones set up before it did never had the name asked for, and
     * without it the buzz for her name never comes.
     */
    val offersNameAlert: Boolean
        get() = hasCompletedOnboarding && keywordAlerts.isEmpty() && !nameAlertOfferDismissed

    /** The phone's speed as Settings judges models by it: the later of the phone test and the live measurement. */
    val effectiveGflops: Double?
        get() {
            val test = phoneSpeed
            val live = phoneLiveMeasurement
            return when {
                test == null -> live?.gflops
                live == null -> test.gflops
                live.measuredAt >= test.measuredAt -> live.gflops
                else -> test.gflops
            }
        }

    /**
     * The phone test taken on [device], or before the phone was recorded;
     * null for one taken on another phone, whose settings came over with a
     * move to this one. Counted as checked, that phone's speed kept this
     * one from ever being tested.
     */
    fun phoneSpeedOn(device: String): PhoneSpeed? = phoneSpeed?.takeIf { it.device == null || it.device == device }

    /** The speed of the phone test or live timing taken on [device] (or before the phone was recorded), the later of the two. */
    fun gflopsOn(device: String): Double? {
        val test = phoneSpeedOn(device)
        val live = phoneLiveMeasurement?.takeIf { it.device == null || it.device == device }
        return when {
            test == null -> live?.gflops
            live == null -> test.gflops
            live.measuredAt >= test.measuredAt -> live.gflops
            else -> test.gflops
        }
    }

    /**
     * The lighter model to offer on the caption screen because the running one fell behind in use, or null.
     * [available]: the model is on the phone or there is room to download it.
     */
    fun modelFitOffer(totalMemoryBytes: Long?, device: String, available: (PhoneModel) -> Boolean): PhoneModel? {
        if (!hasCompletedOnboarding || (engine != TranscriptionEngineKind.WhisperKit && engine != TranscriptionEngineKind.AppleSpeech)) return null
        val measurement = phoneLiveMeasurement ?: return null
        if (measurement.device != device) return null
        return ModelFitWatch.offer(measurement, phoneModel, spokenLanguage, totalMemoryBytes, modelFitDismissed, device)?.takeIf(available)
    }

    fun dismissModelFit(variant: String, device: String) {
        val key = ModelFitWatch.dismissalKey(variant, device)
        if (key !in modelFitDismissed) modelFitDismissed = modelFitDismissed + key
    }

    /** "Not now" on the offer: remembered only when the timing it rests on was taken on this phone. */
    fun dismissModelFitOffer(variant: String, device: String) {
        if (phoneLiveMeasurement?.device == device) dismissModelFit(variant, device)
    }

    /**
     * Whether the phone runs a Whisper model clearly worse in Hebrew than
     * the recommended one. Settings says so for as long as it is true.
     */
    /**
     * The language people around her speak, which the captions are written
     * in: [languageCode] as one of the interface's languages, and Hebrew for
     * a code none of them has, as before there was a choice.
     */
    var spokenLanguage: UILanguage
        get() = UILanguage.match(languageCode) ?: UILanguage.Hebrew
        set(language) {
            languageCode = language.languageCode
        }

    /**
     * What Skip in the walkthrough sets the spoken language to on a phone
     * that names only languages Ozen doesn't have, so that captions follow
     * the app into English; null leaves it. A language tapped or already
     * passed, and a walkthrough shown again, are the person's own choice.
     */
    fun spokenLanguageOnSkip(phoneLanguages: List<String>, pickedByHand: Boolean, pastTheQuestion: Boolean, ranBefore: Boolean): UILanguage? {
        if (pickedByHand || pastTheQuestion || ranBefore) return null
        if (appLanguage != AppLanguage.System || spokenLanguage != UILanguage.Hebrew) return null
        if (phoneLanguages.isEmpty() || phoneLanguages.any { UILanguage.match(it) != null }) return null
        return UILanguage.English
    }

    /** The model the phone's own engine runs: the saved choice if the spoken language offers it, else the recommended one. */
    val phoneModel: PhoneModel
        get() = PhoneModelCatalog.effective(spokenLanguage, phoneModelFile)

    /** The Whisper model recommended for the spoken language. */
    val recommendedWhisperVariant: String
        get() = WhisperModelCatalog.recommendedVariant(spokenLanguage)

    val runsWeakerModel: Boolean
        get() = engine == TranscriptionEngineKind.WhisperKit && PhoneModelLanguage.anyModelWrites(spokenLanguage) && WhisperModelCatalog.recommendedImproves(whisperModelVariant, spokenLanguage)

    /**
     * Whether the caption screen should offer the recommended Whisper
     * model. Phones set up when Small was the default still run it, and
     * Small gets most Hebrew words wrong; the walkthrough now preselects
     * the recommended model, so a fresh install is never asked. [now] is
     * seconds since 1970.
     */
    fun offersBetterModel(now: Double = System.currentTimeMillis() / 1000.0): Boolean {
        if (!hasCompletedOnboarding || !runsWeakerModel) return false
        val until = betterModelOfferSnoozedUntil ?: return true
        return now >= until
    }

    fun snoozeBetterModelOffer(now: Double = System.currentTimeMillis() / 1000.0) {
        val days = betterModelOfferSnoozeDays[minOf(betterModelOfferDeclines, betterModelOfferSnoozeDays.size - 1)]
        betterModelOfferDeclines += 1
        betterModelOfferSnoozedUntil = now + days.toDouble() * 86_400
    }

    /**
     * The model behind the engine in use, for saved conversations and
     * diagnostics: the Whisper size or the cloud model. Apple's has none.
     */
    val modelDescription: String? get() = modelDescription(engine)

    /**
     * [cloudModel] when the chosen service has it, else that service's
     * own default: a model name left from another service means nothing
     * to this one.
     */
    val chosenCloudModel: String
        get() = if (cloudProvider.models.contains(cloudModel)) cloudModel else cloudProvider.defaultModel

    /**
     * The model [engine] runs with these settings, which need not be the
     * chosen engine: the phone's own Whisper covers for the cloud.
     */
    fun modelDescription(engine: TranscriptionEngineKind): String? = when (engine) {
        TranscriptionEngineKind.WhisperKit -> whisperModelVariant
        TranscriptionEngineKind.Cloud -> chosenCloudModel
        TranscriptionEngineKind.HomeServer -> "home server"
        TranscriptionEngineKind.AppleSpeech -> null
    }

    fun copy(): AppSettings {
        val other = AppSettings(
            engine = engine,
            languageCode = languageCode,
            preferredInputUID = preferredInputUID,
            speakerProfiles = speakerProfiles.map { it.copy() },
            creditLine = creditLine,
            whisperModelVariant = whisperModelVariant,
            allowServerFallbackForAppleSpeech = allowServerFallbackForAppleSpeech,
            cloudModel = cloudModel,
            cloudProvider = cloudProvider,
            cloudSoundAcknowledged = cloudSoundAcknowledged,
            homeServerAddress = homeServerAddress,
            display = display,
            hapticOnSpeechResume = hapticOnSpeechResume,
            speakerSimilarityThreshold = speakerSimilarityThreshold,
            keywordAlerts = keywordAlerts.map { it.copy() },
            soundAlerts = soundAlerts,
            saveHistory = saveHistory,
            quickPhrases = quickPhrases,
            speechRate = speechRate,
            hasCompletedOnboarding = hasCompletedOnboarding,
            appLanguage = appLanguage,
            notifyWhenInBackground = notifyWhenInBackground,
            allowCellularModelDownload = allowCellularModelDownload,
            historyRetention = historyRetention,
            quietHours = quietHours,
            nameAlertOfferDismissed = nameAlertOfferDismissed,
            betterModelOfferDeclines = betterModelOfferDeclines,
            betterModelOfferSnoozedUntil = betterModelOfferSnoozedUntil,
            phoneModelFile = phoneModelFile,
            handPickedModelFile = handPickedModelFile,
            phoneSpeed = phoneSpeed,
            phoneLiveMeasurement = phoneLiveMeasurement,
            modelFitDismissed = modelFitDismissed,
            homeServerCertificatePin = homeServerCertificatePin,
            homeServerCodeId = homeServerCodeId,
            flashCameraLight = flashCameraLight,
            helperPhone = helperPhone,
        )
        other.homeServerBeam = homeServerBeam
        other.vocabulary = vocabulary
        other.wordFixes = wordFixes
        other.unread += unread
        return other
    }

    private fun fields(): List<Any?> = listOf(
        engine, languageCode, preferredInputUID, speakerProfiles, creditLine, whisperModelVariant,
        allowServerFallbackForAppleSpeech, cloudModel, cloudProvider, cloudSoundAcknowledged, homeServerAddress, homeServerBeam, display,
        hapticOnSpeechResume, speakerSimilarityThreshold, keywordAlerts, soundAlerts, saveHistory, quickPhrases,
        speechRate, vocabulary, wordFixes, hasCompletedOnboarding, appLanguage, notifyWhenInBackground,
        allowCellularModelDownload, historyRetention, quietHours, nameAlertOfferDismissed, betterModelOfferDeclines,
        betterModelOfferSnoozedUntil, phoneModelFile, phoneSpeed, phoneLiveMeasurement, modelFitDismissed,
        homeServerCertificatePin, homeServerCodeId, flashCameraLight, handPickedModelFile, helperPhone, unread,
    )

    override fun equals(other: Any?): Boolean = other is AppSettings && fields() == other.fields()

    override fun hashCode(): Int = fields().hashCode()

    override fun toString(): String = "AppSettings"

    /**
     * The JSON written to disk. Throws when a number in it is not finite
     * (JSON has no NaN), as an encoder does: such a save must fail loudly
     * instead of writing a file nothing can read.
     */
    fun toJson(): String = buildJsonObject {
        put("engine", unread["engine"] ?: engine.rawValue)
        put("languageCode", languageCode)
        preferredInputUID?.let { put("preferredInputUID", it) }
        put("speakerProfiles", JsonArray(speakerProfiles.map { it.toJsonObject() }))
        put("creditLine", creditLine)
        put("whisperModelVariant", whisperModelVariant)
        put("allowServerFallbackForAppleSpeech", allowServerFallbackForAppleSpeech)
        put("cloudModel", cloudModel)
        put("cloudProvider", unread["cloudProvider"] ?: cloudProvider.rawValue)
        put("cloudSoundAcknowledged", JsonArray(CloudProvider.entries.filter { it in cloudSoundAcknowledged }.map { JsonPrimitive(it.rawValue) }))
        put("homeServerAddress", homeServerAddress)
        put("homeServerBeam", homeServerBeam)
        put("display", display.toJsonObject())
        put("hapticOnSpeechResume", hapticOnSpeechResume)
        put("speakerSimilarityThreshold", settingsFloat(speakerSimilarityThreshold))
        put("speakerThresholdScale", SPEAKER_THRESHOLD_SCALE)
        put("keywordAlerts", JsonArray(keywordAlerts.map { Json.parseToJsonElement(it.toJson()) }))
        put("soundAlerts", Json.parseToJsonElement(soundAlerts.toJson()))
        put("saveHistory", saveHistory)
        put("quickPhrases", JsonArray(quickPhrases.map { JsonPrimitive(it) }))
        put("speechRate", settingsFloat(speechRate))
        put("vocabulary", JsonArray(vocabulary.map { JsonPrimitive(it) }))
        put(
            "wordFixes",
            JsonArray(wordFixes.map { JsonObject(mapOf("heard" to JsonPrimitive(it.heard), "written" to JsonPrimitive(it.written))) }),
        )
        put("hasCompletedOnboarding", hasCompletedOnboarding)
        put("appLanguage", appLanguage.rawValue)
        put("notifyWhenInBackground", notifyWhenInBackground)
        put("allowCellularModelDownload", allowCellularModelDownload)
        put("historyRetention", unread["historyRetention"] ?: historyRetention.rawValue)
        put("quietHours", Json.parseToJsonElement(quietHours.toJson()))
        put("nameAlertOfferDismissed", nameAlertOfferDismissed)
        put("betterModelOfferDeclines", betterModelOfferDeclines)
        betterModelOfferSnoozedUntil?.let { put("betterModelOfferSnoozedUntil", settingsDouble(it)) }
        phoneModelFile?.let { put("phoneModelFile", it) }
        handPickedModelFile?.let { put("handPickedModelFile", it) }
        phoneSpeed?.let { put("phoneSpeed", it.toJsonObject()) }
        phoneLiveMeasurement?.let { put("phoneLiveMeasurement", it.toJsonObject()) }
        put("modelFitDismissed", JsonArray(modelFitDismissed.map { JsonPrimitive(it) }))
        homeServerCodeId?.let { put("homeServerCodeId", it.toString()) }
        homeServerCertificatePin?.let { put("homeServerCertificatePin", it) }
        put("flashCameraLight", flashCameraLight)
        put("helperPhone", helperPhone)
    }.toString()

    companion object {
        /**
         * Which scale `speakerSimilarityThreshold` was saved on: 1 for files
         * written before the CAM++ embedder, whose untouched 0.75 was the old
         * default rather than a choice.
         */
        private const val SPEAKER_THRESHOLD_SCALE = 2

        val homeServerBeamRange = 1..7

        /**
         * How many days each successive "Not now" puts the offer of the
         * recommended model away for.
         */
        val betterModelOfferSnoozeDays = listOf(3, 14, 60)

        /**
         * The phrases a hard-of-hearing person needs most often in
         * conversation, ready before she has typed anything.
         */
        val defaultQuickPhrases: List<String> = listOf(
            "רגע, לא הבנתי",
            "אפשר לחזור על זה?",
            "לאט יותר בבקשה",
            "דברו קרוב יותר לטלפון, בבקשה",
            "הכתוביות מולי, תנו לי רגע",
            "כן",
            "לא",
            "תודה",
            "בואו נדבר אחד אחד",
        )

        /**
         * The same ready-made phrases in English, for someone who has the app
         * in English. Same order and meaning as [defaultQuickPhrases].
         */
        val defaultQuickPhrasesEnglish: List<String> = listOf(
            "Wait, I didn't catch that",
            "Could you say that again?",
            "Slower, please",
            "Please speak closer to the phone",
            "I'm reading the captions, give me a moment",
            "Yes",
            "No",
            "Thank you",
            "Let's talk one at a time",
        )

        /**
         * The ready-made phrases in the other interface languages: same order
         * and meaning, and the Say screen speaks them aloud, so they are
         * written as a person would say them, not as button labels, and in
         * words anyone can say: where a language marks the speaker's gender,
         * the phrase is turned so it doesn't.
         */
        internal val otherQuickPhrases: Map<UILanguage, List<String>> = mapOf(
        UILanguage.Arabic to listOf("لحظة، لم أفهم", "ممكن تعيد ذلك؟", "أبطأ من فضلك", "تكلّم أقرب إلى الهاتف من فضلك", "أنا أقرأ الترجمة النصية، أعطني لحظة", "نعم", "لا", "شكرًا", "لنتكلم واحدًا تلو الآخر"),
        UILanguage.Russian to listOf("Подождите, мне непонятно", "Можете повторить?", "Помедленнее, пожалуйста", "Говорите ближе к телефону, пожалуйста", "Я читаю субтитры, дайте мне минутку", "Да", "Нет", "Спасибо", "Давайте говорить по одному"),
        UILanguage.Amharic to listOf("ይቅርታ፣ አልገባኝም", "እባክዎ እንደገና ይድገሙት", "እባክዎ ቀስ ብለው ይናገሩ", "እባክዎ ወደ ስልኩ ቀርበው ይናገሩ", "ካፕሽኑን እያነበብኩ ነው፣ ትንሽ ይጠብቁኝ", "አዎ", "አይ", "አመሰግናለሁ", "አንድ በአንድ እንነጋገር"),
        UILanguage.French to listOf("Attendez, je n’ai pas compris", "Vous pouvez répéter ?", "Plus lentement, s’il vous plaît", "Parlez plus près du téléphone, s’il vous plaît", "Je lis les sous-titres, laissez-moi un instant", "Oui", "Non", "Merci", "Parlons chacun à notre tour"),
        UILanguage.Spanish to listOf("Espera, no entendí", "¿Puedes repetirlo?", "Más despacio, por favor", "Habla más cerca del teléfono, por favor", "Estoy leyendo los subtítulos, dame un momento", "Sí", "No", "Gracias", "Hablemos de uno en uno"),
        UILanguage.Ukrainian to listOf("Зачекайте, мені незрозуміло", "Можете повторити?", "Повільніше, будь ласка", "Говоріть ближче до телефону, будь ласка", "Я читаю субтитри, дайте мені хвилинку", "Так", "Ні", "Дякую", "Давайте говорити по одному"),
        UILanguage.German to listOf("Moment, das habe ich nicht verstanden", "Können Sie das wiederholen?", "Langsamer, bitte", "Bitte sprechen Sie näher am Telefon", "Ich lese die Untertitel, einen Moment bitte", "Ja", "Nein", "Danke", "Bitte nacheinander sprechen"),
        UILanguage.Portuguese to listOf("Espere, não percebi", "Pode repetir?", "Mais devagar, por favor", "Fale mais perto do telemóvel, por favor", "Estou a ler as legendas, dê-me um momento", "Sim", "Não", "Agradeço", "Vamos falar um de cada vez"),
        UILanguage.ChineseSimplified to listOf("等一下，我没听懂", "可以再说一遍吗？", "请说慢一点", "请靠近手机说话", "我在看字幕，请稍等", "是的", "不是", "谢谢", "我们一个一个说吧"),
        UILanguage.Hindi to listOf("रुकिए, समझ नहीं आया", "क्या आप दोबारा कह सकते हैं?", "कृपया धीरे बोलिए", "कृपया फ़ोन के पास आकर बोलिए", "कैप्शन पढ़ने के लिए एक पल दीजिए", "हाँ", "नहीं", "धन्यवाद", "चलिए, एक-एक करके बोलें"),
        )

        // The lists before the wording above, which spoke in the feminine: a phone still
        // holding one untouched gets the new wording and keeps following the language.
        private val legacyQuickPhrases: List<List<String>> = listOf(
            listOf("רגע, לא הבנתי", "אפשר לחזור על זה?", "לאט יותר בבקשה", "דברו קרוב יותר לטלפון, בבקשה", "אני קוראת את הכתוביות, תנו לי רגע", "כן", "לא", "תודה", "בואו נדבר אחד אחד"),
            listOf("Подождите, я не поняла", "Можете повторить?", "Помедленнее, пожалуйста", "Говорите ближе к телефону, пожалуйста", "Я читаю субтитры, дайте мне минутку", "Да", "Нет", "Спасибо", "Давайте говорить по одному"),
            listOf("Зачекайте, я не зрозуміла", "Можете повторити?", "Повільніше, будь ласка", "Говоріть ближче до телефону, будь ласка", "Я читаю субтитри, дайте мені хвилинку", "Так", "Ні", "Дякую", "Давайте говорити по одному"),
            listOf("रुकिए, मैं समझी नहीं", "क्या आप दोबारा कह सकते हैं?", "कृपया धीरे बोलिए", "कृपया फ़ोन के पास आकर बोलिए", "मैं कैप्शन पढ़ रही हूँ, मुझे एक पल दीजिए", "हाँ", "नहीं", "धन्यवाद", "चलिए, एक-एक करके बोलें"),
            listOf("Espere, não percebi", "Pode repetir?", "Mais devagar, por favor", "Fale mais perto do telemóvel, por favor", "Estou a ler as legendas, dê-me um momento", "Sim", "Não", "Obrigada", "Vamos falar um de cada vez"),
        )

        fun defaultQuickPhrases(language: UILanguage): List<String> = when (language) {
            UILanguage.Hebrew -> defaultQuickPhrases
            UILanguage.English -> defaultQuickPhrasesEnglish
            else -> otherQuickPhrases[language] ?: defaultQuickPhrasesEnglish
        }

        /**
         * What the Say screen lists. A list nobody has edited is one of the
         * built-in lists, and follows the app's language: it is stored as
         * Hebrew before anyone chooses otherwise, so without this, switching
         * the app to another language left every ready-made phrase in Hebrew.
         * A list she has changed in any way is hers and is shown as it is.
         */
        fun displayedQuickPhrases(stored: List<String>, language: UILanguage): List<String> =
            if (UILanguage.entries.any { defaultQuickPhrases(it) == stored } || stored in legacyQuickPhrases) defaultQuickPhrases(language) else stored

        val default: AppSettings
            get() = AppSettings(
                engine = TranscriptionEngineKind.WhisperKit,
                languageCode = "he",
                preferredInputUID = null,
                speakerProfiles = emptyList(),
                creditLine = "Arbel",
            )

        /**
         * Reads settings leniently one value at a time: a single value a
         * build doesn't understand (an engine name from a newer version, a
         * damaged field) falls back to its default instead of failing the
         * whole file. Failing the whole file meant starting from defaults,
         * and the next save then overwrote the enrolled voices, vocabulary
         * and alerts that were still perfectly readable. Throws only when
         * [json] is not a JSON object at all.
         */
        fun fromJson(json: String): AppSettings {
            val container = Json.parseToJsonElement(json) as? JsonObject
                ?: throw IllegalArgumentException("settings are not a JSON object")
            val defaults = default
            val settings = AppSettings(
                engine = container.lenientString("engine")?.let { TranscriptionEngineKind.fromRawValue(it) } ?: defaults.engine,
                languageCode = container.lenientString("languageCode") ?: defaults.languageCode,
                preferredInputUID = container.lenientString("preferredInputUID"),
                speakerProfiles = container.lenientArray("speakerProfiles") { SpeakerProfile.fromElement(it) }
                    ?.filter { it.isUsable }
                    ?.map { it.withCurrentVoicePrint } ?: emptyList(),
                // The credit line is not user-editable; whatever an old file says,
                // the current build's text wins.
                creditLine = defaults.creditLine,
                whisperModelVariant = container.lenientString("whisperModelVariant") ?: defaults.whisperModelVariant,
                allowServerFallbackForAppleSpeech = container.lenientBoolean("allowServerFallbackForAppleSpeech")
                    ?: defaults.allowServerFallbackForAppleSpeech,
                cloudModel = container.lenientString("cloudModel")?.takeIf { it.isNotEmpty() } ?: defaults.cloudModel,
                cloudProvider = container.lenientString("cloudProvider")?.let { raw -> CloudProvider.entries.firstOrNull { it.rawValue == raw } }
                    ?: CloudProvider.OpenRouter,
                cloudSoundAcknowledged = container.lenientStrings("cloudSoundAcknowledged")
                    ?.let { raws -> CloudProvider.entries.filter { it.rawValue in raws }.toSet() } ?: emptySet(),
                homeServerAddress = container.lenientString("homeServerAddress") ?: defaults.homeServerAddress,
                homeServerBeam = container.lenientInt("homeServerBeam")
                    ?.let { minOf(maxOf(it, homeServerBeamRange.first), homeServerBeamRange.last) } ?: defaults.homeServerBeam,
                display = container.lenientObject("display") { DisplayPreferences.fromElement(it) } ?: defaults.display,
                hapticOnSpeechResume = container.lenientBoolean("hapticOnSpeechResume") ?: defaults.hapticOnSpeechResume,
                keywordAlerts = container.lenientArray("keywordAlerts") { element ->
                    try {
                        KeywordAlert.fromJson(element.toString())
                    } catch (_: Exception) {
                        null
                    }
                } ?: defaults.keywordAlerts,
                soundAlerts = container.lenientObject("soundAlerts") { SoundAlertPreferences.fromJson(it.toString()) } ?: defaults.soundAlerts,
                saveHistory = container.lenientBoolean("saveHistory") ?: defaults.saveHistory,
                quickPhrases = container.lenientStrings("quickPhrases") ?: defaults.quickPhrases,
                vocabulary = container.lenientStrings("vocabulary") ?: emptyList(),
                wordFixes = container.lenientArray("wordFixes") { element ->
                    val entry = element as? JsonObject ?: return@lenientArray null
                    val heard = entry["heard"].settingsString() ?: return@lenientArray null
                    val written = entry["written"].settingsString() ?: return@lenientArray null
                    WordFix(heard, written)
                } ?: emptyList(),
                hasCompletedOnboarding = container.lenientBoolean("hasCompletedOnboarding") ?: false,
                appLanguage = container.lenientString("appLanguage")?.let { AppLanguage.fromRawValue(it) } ?: defaults.appLanguage,
                notifyWhenInBackground = container.lenientBoolean("notifyWhenInBackground") ?: defaults.notifyWhenInBackground,
                allowCellularModelDownload = container.lenientBoolean("allowCellularModelDownload")
                    ?: defaults.allowCellularModelDownload,
                historyRetention = container.lenientString("historyRetention")?.let { HistoryRetention.fromRawValue(it) }
                    ?: defaults.historyRetention,
                quietHours = container.lenientObject("quietHours") { QuietHours.fromJson(it.toString()) } ?: defaults.quietHours,
                nameAlertOfferDismissed = container.lenientBoolean("nameAlertOfferDismissed") ?: defaults.nameAlertOfferDismissed,
                betterModelOfferDeclines = maxOf(0, container.lenientInt("betterModelOfferDeclines") ?: 0),
                betterModelOfferSnoozedUntil = container.lenientDouble("betterModelOfferSnoozedUntil"),
                phoneModelFile = container.lenientString("phoneModelFile"),
                handPickedModelFile = container.lenientString("handPickedModelFile"),
                phoneSpeed = container.lenientObject("phoneSpeed") { PhoneSpeed.fromJsonObject(it as JsonObject) ?: error("not a usable speed") },
                phoneLiveMeasurement = container.lenientObject("phoneLiveMeasurement") { LiveMeasurement.fromJsonObject(it as JsonObject) ?: error("not a usable measurement") },
                modelFitDismissed = container.lenientStrings("modelFitDismissed") ?: emptyList(),
                homeServerCodeId = container.lenientString("homeServerCodeId")?.takeIf { settingsUuidPattern.matches(it) }?.let(UUID::fromString),
                homeServerCertificatePin = container.lenientString("homeServerCertificatePin")?.takeIf { CertificatePin.shape.matches(it) },
                flashCameraLight = container.lenientBoolean("flashCameraLight") ?: defaults.flashCameraLight,
                helperPhone = container.lenientString("helperPhone") ?: defaults.helperPhone,
            )
            var threshold = container.lenientFloat("speakerSimilarityThreshold") ?: defaults.speakerSimilarityThreshold
            // The Settings slider's range; a file saying otherwise gets the nearest edge.
            threshold = if (threshold.isFinite()) minOf(maxOf(threshold, 0.2f), 0.95f) else defaults.speakerSimilarityThreshold
            // Files from before 2026-09-14 saved the old default, 0.75, even when
            // nobody touched the slider; read as a choice, it kept CAM++ from
            // telling voices apart (it wants about 0.45).
            if ((container.lenientInt("speakerThresholdScale") ?: 1) < 2 && threshold == 0.75f) {
                threshold = defaults.speakerSimilarityThreshold
            }
            settings.speakerSimilarityThreshold = threshold
            val known = mapOf(
                "engine" to TranscriptionEngineKind.entries.map { it.rawValue },
                "cloudProvider" to CloudProvider.entries.map { it.rawValue },
                "historyRetention" to HistoryRetention.entries.map { it.rawValue },
            )
            for ((key, names) in known) {
                container.lenientString(key)?.takeIf { it !in names }?.let { settings.unread[key] = it }
            }
            settings.speechRate = minOf(maxOf(container.lenientFloat("speechRate") ?: defaults.speechRate, 0.2f), 0.7f)
            return settings
        }
    }
}

/**
 * Loads and saves [AppSettings] as JSON at a caller-supplied file. Kept
 * separate from `AppSettings` itself, and taking the file as a parameter
 * rather than reaching for the app's folders internally, purely so tests
 * can point it at a temp file instead of touching real app storage.
 */
class SettingsStore(
    private val file: File,
    private val phoneFile: File = File(file.absoluteFile.parentFile, "${file.name}.helper"),
) {
    private var localPhone: String? = null

    private fun readPhone(): String? = try {
        Files.readAllBytes(phoneFile.toPath()).decodeToString()
    } catch (_: NoSuchFileException) {
        ""
    } catch (_: Exception) {
        null
    }

    /**
     * The settings this store handed out or was last given in place of a
     * file it couldn't read, as JSON; null when the caller holds what the
     * file holds.
     */
    private var standIn: JsonObject? = null

    /**
     * Whether the file is there but couldn't be read at the last [load], or
     * at the last [save] that had to read it first: the settings in use then
     * stand in for it, and the caption screen says so before anything is
     * saved. A missing file (a first run) or a damaged one that was moved
     * aside is not that. It stays so until a later [save] or [load] finds the file readable.
     * With [saveTakingUp] the caller still holds defaults until the write
     * succeeds and it can take up the recovered settings.
     */
    @Volatile
    var isUnreadable: Boolean = false
        private set

    /**
     * Whether this store has moved a damaged file aside, at a [load] or a
     * later [save]. It stays so for as long as the store lives.
     */
    @Volatile
    var wasReset: Boolean = false
        private set

    /**
     * The saved settings, or the defaults when there are none or the file
     * can't be read as settings at all. A damaged file is moved aside
     * first (see [damagedCopy]): the next save would otherwise write
     * the defaults over the only copy of recorded voices, names and alert
     * words, which take real effort to make again.
     *
     * A file that is there but can't be read right now (a read error) isn't
     * damaged and stays where it is: [unreadableStandIn] only stands in for
     * it, and [save] never writes that over it. A damaged file that can't
     * be moved aside is treated the same way until it can be.
     */
    @Synchronized
    fun load(): AppSettings {
        val settings = loadSettings()
        localPhone = readPhone()
        settings.helperPhone = localPhone.orEmpty()
        return settings
    }

    private fun loadSettings(): AppSettings {
        standIn = null
        keptNo.clear()
        isUnreadable = false
        val data = when (val read = read()) {
            FileRead.Missing -> return AppSettings.default
            is FileRead.Unreadable -> return standInForUnreadable()
            is FileRead.Bytes -> read.data
        }
        decoded(data)?.let { return it }
        return try {
            setAside()
            wasReset = true
            AppSettings.default
        } catch (_: Exception) {
            standInForUnreadable()
        }
    }

    private fun standInForUnreadable(): AppSettings {
        isUnreadable = true
        standIn = settingsJson(unreadableStandIn())
        return unreadableStandIn()
    }

    /**
     * What stands in for a file that is there but can't be read: the
     * defaults, as for someone who has used the app (the file being there
     * says so). The first-run guide doesn't take the place of the captions,
     * and the caption screen makes no offer that rests on the defaults, such
     * as the alert for a name the saved settings may well have. Saves
     * compare against this stand-in, so neither answer reaches the file
     * unless the person changes it. The iPhone's store does the same.
     */
    private fun unreadableStandIn(): AppSettings = AppSettings.default.apply {
        standInAnswers.forEach { it.set(this, true) }
    }

    /** The answers [unreadableStandIn] gives in the file's place. */
    private val standInAnswers = listOf(AppSettings::hasCompletedOnboarding, AppSettings::nameAlertOfferDismissed)

    /**
     * The stand-in's answers a caller took up in place of the file's no (see
     * [saveTakingUp]): written as no while the caller's stay.
     */
    private val keptNo = mutableListOf<KMutableProperty1<AppSettings, Boolean>>()

    /**
     * Where a settings file that couldn't be read is kept, next to it:
     * "ozen-settings.json" becomes "ozen-settings.damaged.json". Only the
     * latest one is kept.
     */
    val damagedCopy: File
        get() = File(file.absoluteFile.parentFile, "${file.nameWithoutExtension}.damaged.json")

    /** Only regular files count as a damaged copy. Leave links alone. */
    @get:Synchronized
    val hasDamagedCopy: Boolean
        get() = Files.isRegularFile(damagedCopy.toPath(), LinkOption.NOFOLLOW_LINKS)

    /**
     * Removes the damaged copy, for use only once the person has confirmed.
     * True when it is gone or there was none. A folder or a link there is
     * left alone.
     */
    @Synchronized
    fun deleteDamagedCopy(): Boolean = try {
        val path = damagedCopy.toPath()
        val attributes = Files.readAttributes(path, BasicFileAttributes::class.java, LinkOption.NOFOLLOW_LINKS)
        if (attributes.isRegularFile) Files.delete(path)
        attributes.isRegularFile
    } catch (_: NoSuchFileException) {
        true
    } catch (_: Exception) {
        false
    }

    /**
     * Creates the folder first: on a fresh install the app's folder may
     * not exist yet, and without this the very first saves (finishing the
     * walkthrough, say) fail and are forgotten on relaunch.
     *
     * After a [load] that couldn't read the file, [settings] began as the
     * stand-in, not as what the file holds, so the file is read again
     * first. Still unreadable: nothing is written and this throws
     * [SettingsFileUnreadableException]; the caller keeps its settings in
     * memory and the next save tries again. Readable again: what changed
     * in [settings] since the stand-in (or since the last such save) is
     * added to the file's own settings, so neither the saved voices, names
     * and alerts nor this session's changes are lost (see
     * [mergedSettingsJson]). A caller that goes on holding only its own
     * settings has later saves added to the file the same way; the app takes
     * up the whole file instead, with [saveTakingUp]. The iPhone's store does
     * the same.
     */
    @Synchronized
    fun save(settings: AppSettings) {
        write(settings, takingUp = false)
    }

    /**
     * [save], for a caller that goes on with what this hands back. Once a save
     * after a [load] that couldn't read the file reaches it, that is the
     * file's own settings with this session's changes added, as if loaded
     * now: the person's language, engine, voices and alert words come back
     * without waiting for the next launch, and later saves are written as
     * they are. The stand-in's answers the file says no to (the first-run
     * guide finished, the name offer turned down) stay as [settings] has
     * them, so the guide doesn't open over the captions, and the file keeps
     * its no until the caller's answer changes. Any other time this hands
     * back [settings]. The iPhone's store does the same.
     */
    @Synchronized
    fun saveTakingUp(settings: AppSettings): AppSettings = write(settings, takingUp = true)

    /** Cleanup must not guess which file to keep from defaults or a stale in-memory copy. */
    @Synchronized
    fun confirmsHomeServerCode(id: UUID?): Boolean {
        if (standIn != null) return false
        val bytes = (read() as? FileRead.Bytes)?.data ?: return false
        val json = try {
            Json.parseToJsonElement(bytes.decodeToString()) as? JsonObject ?: return false
        } catch (_: IllegalArgumentException) {
            return false
        }
        val saved = json["homeServerCodeId"] ?: return id == null
        return id != null && id.toString().equals(saved.settingsString(), ignoreCase = true)
    }

    private fun write(settings: AppSettings, takingUp: Boolean): AppSettings {
        val phone = settings.helperPhone
        if (phone != localPhone.orEmpty()) {
            PrivateFileWrites.write(phoneFile, phone.encodeToByteArray())
            localPhone = phone
        }
        val portable = if (phone.isEmpty()) settings else settings.copy().apply { helperPhone = "" }
        val held = writeSettings(portable, takingUp)
        if (localPhone == null && takingUp) localPhone = readPhone()
        if (held === portable && localPhone.orEmpty() == phone) return settings
        return held.copy().apply { helperPhone = localPhone.orEmpty() }
    }

    private fun writeSettings(settings: AppSettings, takingUp: Boolean): AppSettings {
        val base = standIn
        if (base == null) {
            keptNo.retainAll { it.get(settings) }
            val written = if (keptNo.isEmpty()) settings else settings.copy().apply { keptNo.forEach { it.set(this, false) } }
            PrivateFileWrites.write(file, written.toJson().toByteArray(Charsets.UTF_8))
            return settings
        }
        val mine = settingsJson(settings)
        val read = read()
        if (!takingUp) isUnreadable = read is FileRead.Unreadable
        val written = when (read) {
            FileRead.Missing -> mine
            is FileRead.Unreadable -> {
                isUnreadable = true
                throw SettingsFileUnreadableException(read.error)
            }
            is FileRead.Bytes -> {
                val saved = decoded(read.data)
                if (saved == null) {
                    try {
                        setAside()
                        wasReset = true
                    } catch (error: Exception) {
                        isUnreadable = true
                        throw SettingsFileUnreadableException(error)
                    }
                    mine
                } else {
                    val merged = mergedSettingsJson(base, mine, settingsJson(saved)) ?: mine
                    settingsJson(AppSettings.fromJson(merged.toString()))
                }
            }
        }
        PrivateFileWrites.write(file, written.toString().toByteArray(Charsets.UTF_8))
        isUnreadable = false
        if (written == mine) {
            standIn = null
            return settings
        }
        if (!takingUp) {
            standIn = mine
            return settings
        }
        standIn = null
        val held = AppSettings.fromJson(written.toString())
        keptNo.clear()
        keptNo += standInAnswers.filter { it.get(settings) && !it.get(held) }
        keptNo.forEach { it.set(held, true) }
        return held
    }

    private sealed interface FileRead {
        object Missing : FileRead

        class Unreadable(val error: Exception) : FileRead

        class Bytes(val data: ByteArray) : FileRead
    }

    /**
     * Only "no such file" counts as no settings yet; any other failure means a
     * file may well be there. A plain file standing where one of its folders
     * should be counts as none too: no file can be there then, and the read
     * fails as "not a directory". The iPhone's store does the same.
     */
    private fun read(): FileRead = try {
        FileRead.Bytes(Files.readAllBytes(file.toPath()))
    } catch (_: NoSuchFileException) {
        FileRead.Missing
    } catch (error: Exception) {
        if (liesUnderAPlainFile()) FileRead.Missing else FileRead.Unreadable(error)
    }

    private fun liesUnderAPlainFile(): Boolean =
        generateSequence(file.absoluteFile.parentFile) { it.parentFile }.firstOrNull { it.exists() }?.isFile == true

    private fun decoded(data: ByteArray): AppSettings? = try {
        AppSettings.fromJson(String(data, Charsets.UTF_8)).apply { helperPhone = "" }
    } catch (_: Exception) {
        null
    }

    /**
     * An atomic move is a plain rename: it replaces an older copy in one
     * step and refuses to put a file where a folder is. Without it,
     * replacing deletes the destination first, an empty folder included.
     */
    private fun setAside() {
        Files.move(file.toPath(), damagedCopy.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
    }
}

/**
 * Why a settings save wrote nothing: the saved file is there but can't be
 * read, and writing would replace it with settings that never saw it.
 */
class SettingsFileUnreadableException(cause: Exception) :
    IOException("The saved settings can't be read right now, so they were not written over", cause)

private fun settingsJson(settings: AppSettings): JsonObject = Json.parseToJsonElement(settings.toJson()) as JsonObject

/**
 * [theirs] (the file) with the changes from [base] to [mine] (the caller's
 * settings) added. A value [mine] didn't change keeps the file's; one it
 * changed is [mine]'s. Lists (voices, names, word fixes, alerts, muted
 * sounds) are merged by entry: entries [mine] added join the file's,
 * entries it removed leave them, and the file's other entries stay. The
 * iPhone merges by the same rules (`SettingsJSON` in AppSettings.swift).
 * The names list (`vocabulary`) is newest first and cloud recognition reads
 * its first 100, so names [mine] added go in front of the file's, and one added again moves
 * to the front instead of staying where the file had it.
 */
private fun settingsListKey(item: JsonElement): String? = item.settingsString()?.let { VocabularyHints.dedupKey(it) }

private fun mergedSettingsJson(
    base: JsonElement?,
    mine: JsonElement?,
    theirs: JsonElement?,
    addedFirst: Boolean = false,
): JsonElement? {
    if (mine == base) return theirs
    if (base is JsonObject && mine is JsonObject && theirs is JsonObject) {
        val fields = (base.keys + mine.keys + theirs.keys).mapNotNull { key ->
            mergedSettingsJson(base[key], mine[key], theirs[key], key == "vocabulary")?.let { key to it }
        }
        return JsonObject(fields.toMap())
    }
    if (base is JsonArray && mine is JsonArray && theirs is JsonArray) {
        val kept = theirs.filter { it in mine || it !in base }
        if (addedFirst) {
            val added = mine.filter { it !in base }
            val addedKeys = added.mapNotNull { settingsListKey(it) }.toSet()
            return JsonArray(added + kept.filter { settingsListKey(it).let { key -> key == null || key !in addedKeys } })
        }
        return JsonArray(kept + mine.filter { it !in base && it !in theirs })
    }
    return mine
}

private val settingsUuidPattern = Regex("[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}")

private fun settingsUuidText(id: UUID): String = id.toString().uppercase(Locale.ROOT)

private fun roundedAwayFromZero(value: Double): Double = if (value < 0) -floor(-value + 0.5) else floor(value + 0.5)

private fun settingsDouble(value: Double): JsonPrimitive {
    require(value.isFinite()) { "JSON has no place for $value" }
    return JsonPrimitive(value)
}

private fun settingsFloat(value: Float): JsonPrimitive {
    require(value.isFinite()) { "JSON has no place for $value" }
    return JsonPrimitive(value)
}

private fun JsonElement?.settingsString(): String? = (this as? JsonPrimitive)?.takeIf { it.isString }?.content

private fun JsonElement?.settingsNumberText(): String? =
    (this as? JsonPrimitive)?.takeIf { !it.isString && it !is JsonNull }?.content

private fun JsonElement?.settingsFloat(): Float? = settingsNumberText()?.toFloatOrNull()?.takeIf { it.isFinite() }

private fun JsonObject.lenientString(key: String): String? = this[key].settingsString()

private fun JsonObject.lenientBoolean(key: String): Boolean? =
    (this[key] as? JsonPrimitive)?.takeIf { !it.isString }?.content?.toBooleanStrictOrNull()

private fun JsonObject.lenientInt(key: String): Int? = this[key].settingsNumberText()?.toIntOrNull()

private fun JsonObject.lenientDouble(key: String): Double? =
    this[key].settingsNumberText()?.toDoubleOrNull()?.takeIf { it.isFinite() }

private fun JsonObject.lenientFloat(key: String): Float? = this[key].settingsFloat()

private fun JsonObject.lenientStrings(key: String): List<String>? {
    val array = this[key] as? JsonArray ?: return null
    val strings = array.map { it.settingsString() }
    return if (strings.any { it == null }) null else strings.filterNotNull()
}

private fun <T : Any> JsonObject.lenientArray(key: String, read: (JsonElement) -> T?): List<T>? {
    val array = this[key] as? JsonArray ?: return null
    return array.mapNotNull {
        try {
            read(it)
        } catch (_: Exception) {
            null
        }
    }
}

private fun <T : Any> JsonObject.lenientObject(key: String, read: (JsonElement) -> T): T? {
    val element = this[key] ?: return null
    if (element is JsonNull) return null
    return try {
        read(element)
    } catch (_: Exception) {
        null
    }
}
