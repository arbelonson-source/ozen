package com.arbelonson.ozen.core

import java.io.File
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.charset.CodingErrorAction
import java.nio.file.Files
import java.nio.file.LinkOption.NOFOLLOW_LINKS
import java.nio.file.NoSuchFileException
import java.nio.file.attribute.FileTime
import java.text.BreakIterator
import java.util.Locale
import java.util.UUID
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/**
 * One committed or pending caption line as saved to disk. [speakerName] is
 * a snapshot of whatever was actually shown onscreen at save time (a
 * profile's name, or a generic "dover 2" - "speaker 2") rather than a live
 * reference to a speaker profile - a profile can be renamed or deleted
 * later, and history should keep reading the way the conversation actually
 * looked.
 */
class SavedSegment(
    val id: UUID,
    val text: String,
    val speakerName: String?,
    val speakerClusterID: Int?,
    val startTimestamp: Double,
    val isCommitted: Boolean,
    /**
     * Marked as important while it was said ("what the doctor said about
     * the pills"), so it can be found again.
     */
    val isStarred: Boolean = false,
    confidence: Float? = null,
    /**
     * See `TranscriptSegment.scoredBy`. Lines saved before it existed are
     * judged by the conversation's engine and model.
     */
    val scoredBy: CaptionConfidence.Scorer? = null,
    /**
     * The spoken language this line was heard in, which can differ from its
     * conversation's when the setting changed partway. Lines saved before it
     * existed follow the conversation's.
     */
    val languageCode: String? = null,
    recordingEndSeconds: Double? = null,
) {
    /** Seconds from the start of the recording, when the transcriber supplied an end. */
    val recordingEndSeconds = recordingEndSeconds?.takeIf { it.isFinite() }

    /**
     * The engine's confidence in the line when it was saved. Only a real
     * number is kept: JSON can't hold "not a number" or infinity, and one
     * such line made every save of its conversation fail.
     */
    val confidence: Float? = confidence?.takeIf { it.isFinite() }

    fun copy(
        id: UUID = this.id,
        text: String = this.text,
        speakerName: String? = this.speakerName,
        speakerClusterID: Int? = this.speakerClusterID,
        startTimestamp: Double = this.startTimestamp,
        isCommitted: Boolean = this.isCommitted,
        isStarred: Boolean = this.isStarred,
        confidence: Float? = this.confidence,
        scoredBy: CaptionConfidence.Scorer? = this.scoredBy,
        languageCode: String? = this.languageCode,
        recordingEndSeconds: Double? = this.recordingEndSeconds,
    ): SavedSegment = SavedSegment(id, text, speakerName, speakerClusterID, startTimestamp, isCommitted, isStarred, confidence, scoredBy, languageCode, recordingEndSeconds)

    override fun equals(other: Any?): Boolean =
        other is SavedSegment && id == other.id && text == other.text && speakerName == other.speakerName &&
            speakerClusterID == other.speakerClusterID && startTimestamp == other.startTimestamp &&
            isCommitted == other.isCommitted && isStarred == other.isStarred && confidence == other.confidence &&
            scoredBy == other.scoredBy && languageCode == other.languageCode && recordingEndSeconds == other.recordingEndSeconds

    override fun hashCode(): Int =
        listOf(id, text, speakerName, speakerClusterID, startTimestamp, isCommitted, isStarred, confidence, scoredBy, languageCode, recordingEndSeconds).hashCode()

    override fun toString(): String = "SavedSegment(id=$id, text=$text, speakerName=$speakerName, isStarred=$isStarred)"

    internal fun toJsonObject(): JsonObject = buildJsonObject {
        put("id", historyUuidText(id))
        put("text", text)
        speakerName?.let { put("speakerName", it) }
        speakerClusterID?.let { put("speakerClusterID", it) }
        put("startTimestamp", historyNumber(startTimestamp))
        recordingEndSeconds?.let { put("recordingEndSeconds", historyNumber(it)) }
        put("isCommitted", isCommitted)
        put("isStarred", isStarred)
        confidence?.let { put("confidence", JsonPrimitive(it)) }
        scoredBy?.let { scorer ->
            put(
                "scoredBy",
                buildJsonObject {
                    put("engine", scorer.engine.rawValue)
                    scorer.model?.let { put("model", it) }
                },
            )
        }
        languageCode?.let { put("languageCode", it) }
    }

    companion object {
        /** Lines saved before stars existed load as not starred; a value that cannot be read is left out, the line stays. */
        internal fun fromJsonElement(element: JsonElement): SavedSegment {
            val container = element.asHistoryObject()
            return SavedSegment(
                id = container.required("id").asHistoryUuid(),
                text = container.required("text").asHistoryString(),
                speakerName = lenientHistory { container.optional("speakerName")?.asHistoryString() },
                speakerClusterID = lenientHistory { container.optional("speakerClusterID")?.asHistoryInt() },
                startTimestamp = container.required("startTimestamp").asHistoryDouble(),
                recordingEndSeconds = lenientHistory { container.optional("recordingEndSeconds")?.asHistoryDouble() },
                isCommitted = container.required("isCommitted").asHistoryBoolean(),
                isStarred = lenientHistory { container.optional("isStarred")?.asHistoryBoolean() } ?: false,
                confidence = lenientHistory { container.optional("confidence")?.asHistoryFloat() },
                scoredBy = lenientHistory { container.optional("scoredBy")?.let { decodedScorer(it) } },
                languageCode = lenientHistory { container.optional("languageCode")?.asHistoryString() }?.let(TranscriptSessionRecord.Companion::plausibleLanguageCode),
            )
        }

        private fun decodedScorer(element: JsonElement): CaptionConfidence.Scorer {
            val container = element.asHistoryObject()
            val engine = container.required("engine").asHistoryEngine()
            return CaptionConfidence.Scorer.stored(engine, container.optional("model")?.asHistoryString())
        }

        fun fromJson(json: String): SavedSegment = fromJsonElement(parseHistoryJson(json))
    }

    fun toJson(): String = toJsonObject().toString()
}

/**
 * One captioning session as persisted to disk. `CaptionStabilizer` and
 * `CaptionPipeline` only ever hold the current session in memory, so this
 * is the whole answer to "can I look back at what was said yesterday" -
 * anything meant to survive past the current run has to become one of
 * these first.
 */
data class TranscriptSessionRecord(
    val id: UUID = UUID.randomUUID(),
    val startedAt: Double,
    val endedAt: Double? = null,
    val engine: TranscriptionEngineKind,
    val modelVariant: String?,
    val inputName: String?,
    val segments: List<SavedSegment>,
    /** A name the reader gave the conversation ("bikur etzel harofe" - "visit to the doctor"). */
    val title: String? = null,
    /**
     * The title was made by the app (a transcribed recording takes its file
     * name), not given by the person, so it does not keep the conversation
     * from being cleared out. Renaming it removes the mark. Records saved
     * before this existed read as named.
     */
    val titleIsAutomatic: Boolean = false,
    /**
     * The language the conversation was spoken in (the spoken-language
     * setting when it was first saved). Number highlights and the reading
     * direction of its lines follow it, not whatever the setting says by
     * the time it is opened again. Conversations saved before it existed
     * have none.
     */
    val languageCode: String? = null,
    /** A recording that was being turned into text when Ozen was closed: it ends where the text had got to. */
    val cutShort: Boolean = false,
    /**
     * A recording that was turned into text, not a conversation heard live:
     * its lines say how far into the recording they were, not what time it
     * was when the transcription ran. Records saved before this existed read
     * as live conversations.
     */
    val fromRecording: Boolean = false,
    /**
     * Seconds east of UTC where the conversation took place when it started.
     * Its clock times and its day follow it, not the zone the phone is in when
     * it is read or shared. Records saved before this existed have none and
     * follow the phone's zone.
     */
    val utcOffsetSeconds: Int? = null,
    /**
     * The zone's name (such as "Asia/Jerusalem") where the conversation
     * started. A conversation that runs across the night the clocks change
     * reads each line by the offset the zone had at that line, which the
     * single offset above cannot say. Records saved before this existed have
     * none and keep reading by that offset.
     */
    val timeZoneId: String? = null,
    val wordsFrozen: Boolean = false,
) {
    /** The offset to read a time of this conversation by: its own, or the phone's at that moment. */
    fun utcOffsetSeconds(orPhone: (Double) -> Int, at: Double): Int = utcOffsetSeconds(at) ?: orPhone(at)

    /**
     * The conversation's own offset at [at]: its zone's at that moment, or the
     * one it started with when it has no zone (or one this phone does not
     * know). Null for a record saved with neither.
     */
    fun utcOffsetSeconds(at: Double): Int? = zoneOffset(timeZoneId, at) ?: utcOffsetSeconds

    /** How a line's time reads: the time into the recording, or the clock time of a live conversation. */
    fun timeText(segment: SavedSegment, utcOffsetSeconds: Int): String =
        if (fromRecording) TranscriptFormats.clock(segment.startTimestamp - startedAt)
        else TranscriptHistoryStore.formattedClockTime(segment.startTimestamp, utcOffsetSeconds)

    /**
     * The language to show and export this conversation in: its own, or
     * the current setting for one saved before the language was kept.
     */
    fun languageCode(orCurrent: String): String = languageCode ?: orCurrent

    /** The language to show and export one line in: its own, or else the conversation's. */
    fun languageCode(segment: SavedSegment, orCurrent: String): String = segment.languageCode ?: languageCode(orCurrent)

    /**
     * The details line under a saved conversation: what wrote it, and
     * through which microphone. The record keeps the technical model id
     * (`AppSettings.modelDescription`, which Diagnostics also reads); here
     * a Whisper id becomes the name the model screen shows, and the home
     * computer's placeholder, which only repeated the engine in English,
     * is left out.
     */
    val sourceLine: String get() = sourceLine(Localization.language)

    fun sourceLine(language: UILanguage): String =
        listOfNotNull(engine.displayName(language), modelName, inputName).joinToString(" · ")

    private val modelName: String?
        get() {
            val variant = modelVariant ?: return null
            return when (engine) {
                TranscriptionEngineKind.WhisperKit -> WhisperModelCatalog.option(variant)?.displayName ?: variant
                TranscriptionEngineKind.Cloud -> when (variant) {
                    CloudSpeech.FAST_MODEL -> "OpenRouter · Gemini Flash Lite"
                    CloudSpeech.ACCURATE_MODEL -> "OpenRouter · Gemini Flash"
                    DeepgramSpeech.MODEL -> "Deepgram · Nova-3"
                    SonioxSpeech.model -> "Soniox"
                    OpenAICompatibleSpeech.openAI.model -> "OpenAI"
                    OpenAICompatibleSpeech.groq.model -> "Groq · Whisper large-v3"
                    ElevenLabsSpeech.MODEL -> "ElevenLabs · Scribe v2"
                    GeminiSpeech.MODEL -> "Google Gemini · Transcribe"
                    SpeechmaticsSpeech.model -> "Speechmatics · Enhanced"
                    AssemblyAISpeech.model -> "AssemblyAI · Universal-3.6 Pro"
                    else -> variant
                }
                TranscriptionEngineKind.HomeServer, TranscriptionEngineKind.AppleSpeech -> null
            }
        }

    fun toJson(): String = buildJsonObject {
        put("id", historyUuidText(id))
        put("startedAt", historyNumber(startedAt))
        endedAt?.let { put("endedAt", historyNumber(it)) }
        put("engine", engine.rawValue)
        modelVariant?.let { put("modelVariant", it) }
        inputName?.let { put("inputName", it) }
        put("segments", JsonArray(segments.map { it.toJsonObject() }))
        title?.let { put("title", it) }
        if (titleIsAutomatic) put("titleIsAutomatic", true)
        languageCode?.let { put("languageCode", it) }
        if (cutShort) put("cutShort", true)
        if (wordsFrozen) put("wordsFrozen", true)
        if (fromRecording) put("fromRecording", true)
        utcOffsetSeconds?.let { put("utcOffsetSeconds", it) }
        timeZoneId?.let { put("timeZoneId", it) }
    }.toString()

    companion object {
        /** Said when a cut-short conversation is opened or shared; the same words as on the iPhone. */
        val cutShortNote: String
            get() = tr("התמלול נעצר לפני סוף ההקלטה, ולכן חלק מהטקסט חסר.", "This transcript stops before the end of the recording, so some text is missing.")

        fun hasWords(from: List<TranscriptSegment>): Boolean = from.any { historyTrimmed(it.text).isNotEmpty() }

        /**
         * Converts a live in-memory transcript into a saveable record. A
         * segment whose text is empty (an utterance the engine opened but
         * never filled in, e.g. right as the app was stopped) carries no
         * information and is dropped rather than becoming a blank line in
         * exported text.
         */
        fun make(
            from: List<TranscriptSegment>,
            speakerName: (TranscriptSegment) -> String?,
            id: UUID,
            startedAt: Double,
            endedAt: Double?,
            engine: TranscriptionEngineKind,
            modelVariant: String?,
            inputName: String?,
            starred: Set<UUID> = emptySet(),
            languageCode: String? = null,
            utcOffsetSeconds: Int? = null,
            timeZoneId: String? = null,
        ): TranscriptSessionRecord {
            val saved = from.mapNotNull { segment ->
                if (historyTrimmed(segment.text).isEmpty()) {
                    null
                } else {
                    SavedSegment(
                        id = segment.id,
                        text = segment.text,
                        speakerName = speakerName(segment),
                        speakerClusterID = segment.speakerClusterID,
                        startTimestamp = segment.startTimestamp,
                        isCommitted = segment.isCommitted,
                        isStarred = segment.id in starred,
                        confidence = segment.confidence,
                        scoredBy = segment.scoredBy,
                        languageCode = segment.languageCode,
                    )
                }
            }
            return TranscriptSessionRecord(
                id = id,
                startedAt = startedAt,
                endedAt = endedAt,
                engine = engine,
                modelVariant = modelVariant,
                inputName = inputName,
                segments = saved,
                languageCode = languageCode,
                utcOffsetSeconds = utcOffsetSeconds,
                timeZoneId = timeZoneId,
            )
        }

        internal fun zoneOffset(timeZoneId: String?, at: Double): Int? {
            return runCatching {
                java.time.ZoneId.of(timeZoneId ?: return null).rules.getOffset(java.time.Instant.ofEpochSecond(Math.floor(at).toLong())).totalSeconds
            }.getOrNull()
        }

        /**
         * Decoding is tolerant of missing keys on the fields a later build
         * could plausibly add or a caller could plausibly omit: an old
         * record on disk must still load rather than losing a whole session
         * to a decode error. Throws when the text isn't a record at all.
         */
        fun fromJson(json: String): TranscriptSessionRecord {
            val container = parseHistoryJson(json).asHistoryObject()
            return TranscriptSessionRecord(
                id = container.required("id").asHistoryUuid(),
                startedAt = container.required("startedAt").asHistoryDouble(),
                endedAt = lenientHistory { container.optional("endedAt")?.asHistoryDouble() },
                // Which engine wrote it only labels the conversation; one this
                // build doesn't know mustn't hide everything that was said.
                engine = lenientHistory { container.optional("engine")?.asHistoryEngine() } ?: TranscriptionEngineKind.WhisperKit,
                modelVariant = lenientHistory { container.optional("modelVariant")?.asHistoryString() },
                inputName = lenientHistory { container.optional("inputName")?.asHistoryString() },
                // A damaged line is left out; the rest of the conversation loads.
                segments = lenientHistory {
                    container.optional("segments")?.asHistoryArray()?.mapNotNull { entry -> lenientHistory { SavedSegment.fromJsonElement(entry) } }
                } ?: emptyList(),
                title = lenientHistory { container.optional("title")?.asHistoryString() },
                titleIsAutomatic = lenientHistory { container.optional("titleIsAutomatic")?.asHistoryBoolean() } ?: false,
                // A value the reader cannot make sense of reads as none.
                languageCode = lenientHistory { container.optional("languageCode")?.asHistoryString() }?.let(::plausibleLanguageCode),
                wordsFrozen = lenientHistory { container.optional("wordsFrozen")?.asHistoryBoolean() } ?: false,
                cutShort = lenientHistory { container.optional("cutShort")?.asHistoryBoolean() } ?: false,
                fromRecording = lenientHistory { container.optional("fromRecording")?.asHistoryBoolean() } ?: false,
                utcOffsetSeconds = lenientHistory { container.optional("utcOffsetSeconds")?.asHistoryInt() }?.let(::plausibleUtcOffset),
                timeZoneId = lenientHistory { container.optional("timeZoneId")?.asHistoryString() },
            )
        }

        /** Real zones lie within 18 hours of UTC; anything else is damage. */
        internal fun plausibleUtcOffset(seconds: Int): Int? = seconds.takeIf { it in -64_800..64_800 }

        /**
         * A language tag as the settings write it ("he", "en", "pt-BR"):
         * letters in non-empty parts joined by hyphens, of a believable length. Anything else
         * is damage.
         */
        internal fun plausibleLanguageCode(code: String): String? =
            code.takeIf { text ->
                val parts = text.split('-')
                text.length in 2..12 && parts.size <= 4 && parts.all { part -> part.isNotEmpty() && part.all { it.isLetter() } }
            }
    }
}

/** One line marked as important, with the conversation it came from. */
data class StarredLine(
    val sessionID: UUID,
    val sessionStartedAt: Double,
    val segment: SavedSegment,
    /** The conversation's name, if it was given one. */
    val sessionTitle: String? = null,
    /**
     * What the conversation was recorded with: the line's score is on
     * that engine's scale.
     */
    val engine: TranscriptionEngineKind = TranscriptionEngineKind.WhisperKit,
    /** And with which of the phone's models, whose cutoffs can be its own. */
    val model: String? = null,
    /** The language the conversation was spoken in, when it kept one. */
    val languageCode: String? = null,
    /** See [TranscriptSessionRecord.utcOffsetSeconds]. */
    val utcOffsetSeconds: Int? = null,
    /** See [TranscriptSessionRecord.timeZoneId]. */
    val timeZoneId: String? = null,
    val fromRecording: Boolean = false,
) {
    val id: UUID get() = segment.id
    val recordingPosition: Double? get() = if (fromRecording) segment.startTimestamp - sessionStartedAt else null

    /** See [TranscriptSessionRecord.utcOffsetSeconds]. */
    fun utcOffsetSeconds(at: Double): Int? = TranscriptSessionRecord.zoneOffset(timeZoneId, at) ?: utcOffsetSeconds

    /** The line's own language, else its conversation's, or the current setting when neither was kept. */
    fun languageCode(orCurrent: String): String = segment.languageCode ?: languageCode ?: orCurrent

    /** Whether the line carried the question mark on screen. */
    val isUncertain: Boolean get() = CaptionConfidence.isUncertain(segment, engine, model)
}

/**
 * The starred lines of one saved conversation, under one heading in the
 * starred list, as on the iPhone: its name, when it was given one, over its
 * day and time. Without the name, two conversations of the same morning
 * looked alike.
 */
data class StarredConversation(
    val sessionID: UUID,
    val startedAt: Double,
    val title: String?,
    val lines: List<StarredLine>,
) {
    companion object {
        /** In the order the lines come, each conversation once, with its lines in their order. A name of only spaces counts as none. */
        fun grouping(lines: List<StarredLine>): List<StarredConversation> =
            lines.groupBy { it.sessionID }.map { (session, starred) ->
                val first = starred.first()
                StarredConversation(session, first.sessionStartedAt, first.sessionTitle?.trim()?.takeIf { it.isNotEmpty() }, starred)
            }
    }
}

data class ExportAllOutcome(val wroteAny: Boolean, val skipped: Int)

/**
 * A lightweight stand-in for a [TranscriptSessionRecord] used for listing
 * and searching, so browsing years of history never has to decode every
 * segment of every session just to show a list of dates and previews.
 */
data class TranscriptSessionSummary(
    val id: UUID,
    val startedAt: Double,
    val endedAt: Double?,
    val segmentCount: Int,
    val preview: String,
    val engine: TranscriptionEngineKind,
    /**
     * The real names that took part, in order of first appearance. Generic
     * labels ("dover 2" - "speaker 2") say nothing about who was there and are
     * left out.
     */
    val speakerNames: List<String> = emptyList(),
    /** Lines marked as important. */
    val starredCount: Int = 0,
    val title: String? = null,
    /** See [TranscriptSessionRecord.titleIsAutomatic]. */
    val titleIsAutomatic: Boolean = false,
    /**
     * When the newest line began. A conversation the app never got to
     * close (the system ended the app in the background) has no end time, and
     * this is the closest thing to one.
     */
    val lastLineAt: Double? = null,
    /** See [TranscriptSessionRecord.languageCode]. */
    val languageCode: String? = null,
    /** See [TranscriptSessionRecord.utcOffsetSeconds]. */
    val utcOffsetSeconds: Int? = null,
    /** Only on search results, never written to the summary cache. */
    internal val searchFallback: Boolean = false,
) {
    /**
     * Up to the last line when the conversation was never closed: the
     * app ended or was put away mid-conversation, and nothing goes back
     * to close a record, so its row showed no length forever.
     */
    val durationSeconds: Double?
        get() {
            val end = endedAt ?: lastLineAt ?: return null
            return maxOf(0.0, end - startedAt)
        }

    /** See [TranscriptSessionRecord.languageCode]. */
    fun languageCode(orCurrent: String): String = languageCode ?: orCurrent

    data class JournalWindow(val start: Double, val end: Double?)

    fun journalWindow(running: Boolean, nextStartedAt: Double? = null): JournalWindow {
        fun hundredths(time: Double): Double = Math.round(time * 100).toDouble() / 100
        return JournalWindow(hundredths(startedAt), if (running) null else nextStartedAt?.let(::hundredths))
    }

    internal fun toJsonObject(): JsonObject = buildJsonObject {
        put("id", historyUuidText(id))
        put("startedAt", historyNumber(startedAt))
        endedAt?.let { put("endedAt", historyNumber(it)) }
        put("segmentCount", segmentCount)
        put("preview", preview)
        put("engine", engine.rawValue)
        put("speakerNames", JsonArray(speakerNames.map { JsonPrimitive(it) }))
        put("starredCount", starredCount)
        title?.let { put("title", it) }
        if (titleIsAutomatic) put("titleIsAutomatic", true)
        lastLineAt?.let { put("lastLineAt", historyNumber(it)) }
        languageCode?.let { put("languageCode", it) }
        utcOffsetSeconds?.let { put("utcOffsetSeconds", it) }
    }

    companion object {
        /**
         * The preview is capped well short of a full segment so a list of
         * sessions stays scannable at a glance instead of each row wrapping
         * to several lines.
         */
        internal const val previewCharacterLimit = 80

        internal fun summarizing(record: TranscriptSessionRecord): TranscriptSessionSummary {
            val firstNonEmpty = record.segments.firstOrNull { historyTrimmed(it.text).isNotEmpty() }
            return TranscriptSessionSummary(
                id = record.id,
                startedAt = record.startedAt,
                endedAt = record.endedAt,
                segmentCount = record.segments.size,
                preview = truncatedForPreview(firstNonEmpty?.text ?: ""),
                engine = record.engine,
                speakerNames = realNames(record.segments),
                starredCount = record.segments.count { it.isStarred },
                title = record.title,
                titleIsAutomatic = record.titleIsAutomatic,
                lastLineAt = record.segments.maxOfOrNull { it.startTimestamp },
                languageCode = firstNonEmpty?.languageCode ?: record.languageCode,
                utcOffsetSeconds = record.utcOffsetSeconds,
            )
        }

        internal fun fromJsonElement(element: JsonElement): TranscriptSessionSummary {
            val container = element.asHistoryObject()
            return TranscriptSessionSummary(
                id = container.required("id").asHistoryUuid(),
                startedAt = container.required("startedAt").asHistoryDouble(),
                endedAt = container.optional("endedAt")?.asHistoryDouble(),
                segmentCount = container.required("segmentCount").asHistoryInt(),
                preview = container.required("preview").asHistoryString(),
                engine = container.required("engine").asHistoryEngine(),
                speakerNames = container.required("speakerNames").asHistoryArray().map { it.asHistoryString() },
                starredCount = container.required("starredCount").asHistoryInt(),
                title = container.optional("title")?.asHistoryString(),
                titleIsAutomatic = lenientHistory { container.optional("titleIsAutomatic")?.asHistoryBoolean() } ?: false,
                lastLineAt = container.optional("lastLineAt")?.asHistoryDouble(),
                languageCode = lenientHistory { container.optional("languageCode")?.asHistoryString() },
                utcOffsetSeconds = lenientHistory { container.optional("utcOffsetSeconds")?.asHistoryInt() }?.let(TranscriptSessionRecord.Companion::plausibleUtcOffset),
            )
        }

        internal fun realNames(segments: List<SavedSegment>): List<String> {
            val seen = HashSet<String>()
            val names = ArrayList<String>()
            for (segment in segments) {
                val name = segment.speakerName?.let { historyTrimmed(it) } ?: continue
                if (name.isEmpty() || isGenericLabel(name) || name in seen) continue
                seen.add(name)
                names.add(name)
            }
            return names
        }

        /**
         * The name chosen above the history list, after it loaded [found]. A
         * name none of every conversation holds any more (its last one was
         * deleted) is dropped, or it would filter everything out with no chip
         * left to clear it. A search that finds none of theirs keeps it: the
         * list then says nothing was found, instead of quietly showing other
         * people's conversations under her search.
         */
        fun speakerFilter(filter: String?, keptAfterLoading: List<TranscriptSessionSummary>, everyConversation: Boolean): String? {
            if (filter == null) return null
            if (!everyConversation) return filter
            return if (keptAfterLoading.any { filter in it.speakerNames }) filter else null
        }

        /**
         * Named speakers across [summaries], most-appeared first, ties broken
         * alphabetically, for a short list of filter chips above a history
         * list a person can actually scan.
         */
        fun topSpeakerNames(summaries: List<TranscriptSessionSummary>, limit: Int = 8): List<String> {
            val counts = HashMap<String, Int>()
            val order = ArrayList<String>()
            for (summary in summaries) {
                for (name in summary.speakerNames.toSet()) {
                    if (counts[name] == null) order.add(name)
                    counts[name] = (counts[name] ?: 0) + 1
                }
            }
            return order
                .sortedWith { a, b -> if (counts[a] != counts[b]) counts.getValue(b).compareTo(counts.getValue(a)) else compareScalars(a, b) }
                .take(limit)
        }

        /**
         * "dover 3" ("speaker 3"), "dover lo yadu'a" ("unknown speaker"), in
         * any of the app's languages.
         */
        fun isGenericLabel(name: String): Boolean {
            if (isUnknownSpeakerLabel(name)) return true
            val characters = historyGraphemes(name)
            return numberedLabels.any { (prefix, suffix) ->
                val prefixLength = historyGraphemes(prefix).size
                val suffixLength = historyGraphemes(suffix).size
                name.startsWith(prefix) && name.endsWith(suffix) && characters.size > prefixLength + suffixLength &&
                    isSwiftInteger(characters.subList(prefixLength, characters.size - suffixLength).joinToString(""))
            }
        }

        /**
         * Checked against every language's text, not the current language's
         * `EmbeddingClusterer.unknownSpeakerName`: a saved line keeps the
         * placeholder of the language it was saved in (the speaker name is a
         * snapshot), so the current language alone stops recognizing it the
         * moment the language is switched.
         */
        fun isUnknownSpeakerLabel(name: String): Boolean = name in unknownLabels

        private val unknownLabels: Set<String> by lazy {
            UILanguage.entries.map { tr("דובר לא ידוע", "Unknown speaker", it) }.toSet()
        }

        private val numberedLabels: List<Pair<String, String>> by lazy {
            UILanguage.entries.mapNotNull { language ->
                val marker = ""
                val label = tr("דובר %1", "Speaker %1", listOf(marker), language)
                val at = label.indexOf(marker)
                if (at < 0) null else label.substring(0, at) to label.substring(at + marker.length)
            }
        }

        private fun isSwiftInteger(text: String): Boolean =
            Regex("[+-]?[0-9]+").matches(text) && text.toIntOrNull() != null

        private fun compareScalars(a: String, b: String): Int {
            val left = a.codePoints().toArray()
            val right = b.codePoints().toArray()
            for (index in 0 until minOf(left.size, right.size)) {
                if (left[index] != right[index]) return left[index].compareTo(right[index])
            }
            return left.size.compareTo(right.size)
        }

        /**
         * Shared by the default line-1 preview and by [TranscriptHistoryStore]'s
         * search-result preview, so both read the same length in a history
         * list row.
         */
        internal fun truncatedForPreview(text: String): String {
            val characters = historyGraphemes(text)
            if (characters.size <= previewCharacterLimit) return text
            return characters.subList(0, previewCharacterLimit).joinToString("") + "…"
        }
    }
}

/**
 * Reads and writes [TranscriptSessionRecord]s as one JSON file per session
 * in a caller-supplied directory. Kept file-based and pointed at an
 * injected directory purely so tests can use a temp directory instead of
 * touching real app storage - there's no database here, just a folder of
 * small JSON files.
 *
 * Next to each conversation sits a tiny summary file in `summaries/`.
 * The history list reads only those, so opening it after a year of daily
 * conversations doesn't decode every line ever captioned. A summary is a
 * cache: if it is missing (a session saved by an older build), older than
 * its conversation, or unreadable, the list rebuilds it from the full
 * record and writes it back.
 */
class TranscriptHistoryStore(
    private val directory: File,
    private val nowMillis: () -> Long = System::currentTimeMillis,
    /**
     * False when the store is made on the main thread: its owner then calls
     * [sweepStrayTemporaries] on another one, and the store's first save,
     * edit, delete or listing runs the sweep first if it has not run yet.
     */
    sweepsOnOpen: Boolean = true,
) {
    /** Test-only: runs between an edit's read of a conversation file and its write. */
    internal var betweenPatchReadAndWrite: (() -> Unit)? = null

    /** Test-only: runs in a sweep after it retries cache deletes, before it looks for old temporaries. */
    internal var beforeTemporarySweep: (() -> Unit)? = null

    /** Test-only: runs in a save once its temporary copy is written, before the copy is moved into place. */
    internal var whileSaving: ((File) -> Unit)? = null

    private val shared = sharedStateForFolder(directory)
    private val lock: Any = shared.lock

    internal val conversationReads = AtomicInteger()
    internal val cacheRefreshes = AtomicInteger()
    internal val linesEncoded = AtomicInteger()

    private val summariesDirectory: File get() = File(directory, SUMMARIES_FOLDER_NAME)

    private val sweepPending = AtomicBoolean(!sweepsOnOpen)

    /** What deletions left behind: conversations that should have expired, and the marked lines and sound of deleted ones. Each ends only when its own step works. */
    private data class Leftovers(val expired: Boolean = false, val lines: Boolean = false, val sound: Boolean = false)

    private var left = Leftovers()
        set(value) {
            field = value
            lastExpiryFailed.value = value != Leftovers()
        }

    private val lastExpiryFailed = MutableStateFlow(false)

    /** Whether a deletion left behind something it should have removed. */
    internal val expiryFailed: Boolean get() = lastExpiryFailed.value

    init {
        if (sweepsOnOpen) sweepStrayTemporaries()
    }

    private fun sweepIfPending() {
        if (!sweepPending.get()) return
        synchronized(lock) { if (sweepPending.get()) sweepStrayTemporaries() }
    }

    private fun fileFor(id: UUID): File = File(directory, "${historyUuidText(id)}.json")

    private fun summaryFile(recordFile: File): File = File(summariesDirectory, recordFile.name)

    /**
     * The searchable words of one conversation, already lowercased and
     * stripped of niqqud, one caption line or speaker name per line, then
     * the same lines as they were said (see [searchableText]). The
     * format is in the file name, so a future change simply stops
     * finding the old files and rebuilds them. (v1 also held "speaker 2"
     * and "unknown speaker" labels; v3 had no lines as said, so a result's
     * preview showed "10:30" as "1030"; v4 left out a line whose optional
     * value was damaged, which is kept now; v5 kept Arabic spelling variants
     * apart, which are folded together now; v6 did not keep each line's
     * language, so a result's preview was set in the first line's.)
     */
    private fun searchTextFile(recordFile: File): File =
        File(summariesDirectory, recordFile.nameWithoutExtension + ".search-v8.txt")

    /**
     * Search files of earlier formats hold the conversation's words too,
     * so deleting it deletes them.
     */
    private fun olderSearchTextFiles(recordFile: File): List<File> =
        listOf("v1", "v2", "v3", "v4", "v5", "v6", "v7").map { File(summariesDirectory, recordFile.nameWithoutExtension + ".search-$it.txt") }

    /**
     * Saves a session, overwriting any earlier save with the same id -
     * that's what lets a caller autosave periodically during a live
     * session and again when it ends, without creating duplicates. A
     * session with no segments is noise rather than history (the user
     * opened the app and closed it again) so it's deliberately not
     * written at all.
     *
     * A conversation still being captioned is autosaved from the live
     * transcript, which knows nothing of a name given to it meanwhile on
     * the history screen. A save without a title therefore keeps the one
     * already on disk (read from the small summary file, not the whole
     * conversation); [rename] is how a title is changed or removed.
     * A conversation file that is there but can't be read right now makes
     * the save throw and write nothing (see [readConversation]).
     *
     * [updateSearchCaches] skips the summary and search-text files: real
     * work over every segment, worth skipping when a caller is waiting
     * synchronously for this save to land. Reading the history back without
     * them is unaffected - a missing or stale cache is already rebuilt from
     * the record the next time anything asks for it (see [listSummaries]).
     *
     * Only the lines that are new or changed since this store's last save of
     * the same conversation are encoded again (see [EncodedLines]); the file
     * is written whole, as before.
     */
    fun save(
        record: TranscriptSessionRecord,
        updateSearchCaches: Boolean = true,
        throttleCaches: Boolean = false,
    ): Boolean = synchronized(lock) {
        sweepIfPending()
        if (record.segments.isEmpty()) return false
        Files.createDirectories(directory.toPath())
        val file = fileFor(record.id)
        val toSave = keepingSavedDetails(record)
        forget(record.id)
        PrivateFileWrites.write(file, encodedLines.encode(toSave)) { whileSaving?.invoke(it) }
        remember(toSave, file)
        if (!updateSearchCaches) return true
        if (throttleCaches && !cacheRefreshDue(record.id)) return true
        // Written after the record, so a fresh summary is never older than
        // its conversation. If this write fails the conversation is still
        // saved; the list just rebuilds the summary next time.
        val written = modificationDate(file)
        cacheRefreshes.incrementAndGet()
        writeSummary(TranscriptSessionSummary.summarizing(toSave), file, written)
        writeSearchText(searchableText(toSave), file, written)
        return true
    }

    /**
     * The encoded lines of the conversation this store saved last, so its
     * next autosave encodes only the lines that are new or changed and puts
     * the rest in as they were. The file is the same, byte for byte, as
     * encoding the whole conversation (see [EncodedLines]).
     */
    private val encodedLines = EncodedLines(linesEncoded)

    /**
     * [record] as [save] writes it: without a title it takes the one the
     * file has, and it takes the source, language and time zone of the
     * file's first save. History shows a version waiting for room this way
     * (see [TranscriptHistoryWriter.loadNow]). Throws when the file is there
     * but can't be read right now.
     */
    private fun takesSavedTitle(record: TranscriptSessionRecord, savedTitle: String?, savedIsAutomatic: Boolean, cleared: Boolean): Boolean {
        if (cleared) return false
        if (record.title == null) return true
        return record.titleIsAutomatic && !(savedTitle != null && savedIsAutomatic)
    }

    fun keepingSavedDetails(record: TranscriptSessionRecord): TranscriptSessionRecord = synchronized(lock) {
        val file = fileFor(record.id)
        val cleared = record.title == ""
        var toSave = if (cleared) record.copy(title = null, titleIsAutomatic = false) else record
        val remembered = remembered(record.id, file)
        if (remembered != null) {
            if (takesSavedTitle(toSave, remembered.title, remembered.titleIsAutomatic, cleared)) toSave = toSave.copy(title = remembered.title, titleIsAutomatic = remembered.titleIsAutomatic)
            val engine = remembered.engine
            if (engine != null) {
                toSave = toSave.copy(engine = engine, modelVariant = remembered.modelVariant, inputName = remembered.inputName, languageCode = remembered.languageCode, utcOffsetSeconds = remembered.utcOffsetSeconds, timeZoneId = remembered.timeZoneId)
            }
        } else {
            val data = readConversation(file)
            if (data != null) {
                if ((toSave.title == null || toSave.titleIsAutomatic) && !cleared) {
                    // A save that skipped the caches leaves the summary older than
                    // the conversation, so the next save can't trust it: the name
                    // is then read from the conversation file itself.
                    val cached = cachedSummary(file)
                    if (cached != null) {
                        if (takesSavedTitle(toSave, cached.title, cached.titleIsAutomatic, cleared)) {
                            toSave = toSave.copy(title = cached.title, titleIsAutomatic = cached.titleIsAutomatic)
                        }
                    } else {
                        val saved = lenientHistory { savedTitle(data) }
                        if (saved != null && takesSavedTitle(toSave, saved.first, saved.second, cleared)) {
                            toSave = toSave.copy(title = saved.first, titleIsAutomatic = saved.second)
                        }
                    }
                }
                // What wrote a conversation is what its first save said, within
                // seconds of its first lines. Later saves (the stop after an engine
                // switch, a rename the next day) stamped it with whatever engine
                // and microphone were in use by then, and History showed those,
                // and judged its uncertain lines by them.
                val source = lenientHistory { savedSource(data) }
                if (source != null) {
                    toSave = toSave.copy(engine = source.engine ?: toSave.engine, modelVariant = source.modelVariant, inputName = source.inputName, languageCode = source.languageCode, utcOffsetSeconds = source.utcOffsetSeconds, timeZoneId = source.timeZoneId)
                }
            }
        }
        toSave
    }

    /**
     * Null only when there is no such file yet. A file that is there but
     * can't be read right now (a read error) throws, and [save] writes
     * nothing: it would replace the name and source the file holds with
     * none and this save's. [TranscriptHistoryWriter] keeps the
     * conversation waiting and tries it again after the next save. The
     * iPhone's store does the same.
     */
    private fun readConversation(file: File): ByteArray? {
        conversationReads.incrementAndGet()
        return try {
            Files.readAllBytes(file.toPath())
        } catch (_: NoSuchFileException) {
            null
        }
    }

    /**
     * Every twenty seconds the autosave encoded the whole conversation again:
     * after three hours about a megabyte of text, built from tens of megabytes
     * of short-lived objects, a third of a second to a second on a slow phone,
     * and growing with the talk, though only the last line or two had changed.
     * Each line's encoding is kept with the line it was made from and used
     * again only for a line equal to it in every field, its numbers compared
     * bit for bit (0.0 and -0.0 are equal numbers but are written apart); any
     * other line is encoded afresh. The lines are put into the conversation's
     * own encoding where its empty list of lines is, so the file is the same
     * as before. Only touched under the folder's lock, inside [save].
     */
    private class EncodedLines(private val encodes: AtomicInteger) {
        private var conversation: UUID? = null
        private var lines = HashMap<UUID, Pair<SavedSegment, ByteArray>>()

        /** Lets go of the lines of a deleted conversation (of whichever is held, without an id), so its words don't stay in memory. */
        fun forget(id: UUID? = null) {
            if (id != null && conversation != id) return
            conversation = null
            lines = HashMap()
        }

        fun encode(record: TranscriptSessionRecord): ByteArray {
            val shell = record.copy(segments = emptyList()).toJson().toByteArray(Charsets.UTF_8)
            val at = indexOf(shell, EMPTY_LINES, 0)
            if (record.segments.isEmpty() || at < 0 || indexOf(shell, EMPTY_LINES, at + 1) >= 0) {
                conversation = null
                lines = HashMap()
                encodes.addAndGet(record.segments.size)
                return record.toJson().toByteArray(Charsets.UTF_8)
            }
            val known = if (conversation == record.id) lines else HashMap()
            val next = HashMap<UUID, Pair<SavedSegment, ByteArray>>(record.segments.size * 2)
            val parts = ArrayList<ByteArray>(record.segments.size)
            var size = shell.size + record.segments.size
            for (line in record.segments) {
                val kept = known[line.id]?.takeIf { sameEncoding(it.first, line) }
                val bytes = kept?.second ?: line.toJson().toByteArray(Charsets.UTF_8).also { encodes.incrementAndGet() }
                next[line.id] = line to bytes
                parts += bytes
                size += bytes.size
            }
            conversation = record.id
            lines = next
            val split = at + EMPTY_LINES.size - 1
            val out = ByteArray(size - 1)
            System.arraycopy(shell, 0, out, 0, split)
            var position = split
            for ((index, part) in parts.withIndex()) {
                if (index > 0) out[position++] = ','.code.toByte()
                System.arraycopy(part, 0, out, position, part.size)
                position += part.size
            }
            System.arraycopy(shell, split, out, position, shell.size - split)
            return out
        }

        private fun sameEncoding(a: SavedSegment, b: SavedSegment): Boolean =
            a == b && a.startTimestamp.toRawBits() == b.startTimestamp.toRawBits() &&
                a.confidence?.toRawBits() == b.confidence?.toRawBits()

        private fun indexOf(data: ByteArray, part: ByteArray, from: Int): Int {
            outer@ for (start in from..data.size - part.size) {
                for (offset in part.indices) if (data[start + offset] != part[offset]) continue@outer
                return start
            }
            return -1
        }

        private companion object {
            val EMPTY_LINES = "\"segments\":[]".toByteArray(Charsets.UTF_8)
        }
    }

    private class Remembered(
        val title: String?,
        val titleIsAutomatic: Boolean,
        val engine: TranscriptionEngineKind?,
        val modelVariant: String?,
        val inputName: String?,
        val languageCode: String?,
        val utcOffsetSeconds: Int?,
        val timeZoneId: String?,
        val modifiedAt: Long,
        val size: Long,
        val version: Long,
    )

    private val memory = object : LinkedHashMap<UUID, Remembered>(16, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<UUID, Remembered>?): Boolean = size > REMEMBERED_CONVERSATIONS
    }
    private val lastCacheRefresh = HashMap<UUID, Long>()

    private fun remembered(id: UUID, file: File): Remembered? = synchronized(memory) {
        val entry = memory[id] ?: return null
        if (file.lastModified() != entry.modifiedAt || file.length() != entry.size || shared.version(id) != entry.version) {
            memory.remove(id)
            return null
        }
        entry
    }

    private fun remember(saved: TranscriptSessionRecord, file: File) = synchronized(memory) {
        val modifiedAt = file.lastModified()
        if (modifiedAt == 0L) return@synchronized
        memory[saved.id] = Remembered(saved.title, saved.titleIsAutomatic, saved.engine, saved.modelVariant, saved.inputName, saved.languageCode, saved.utcOffsetSeconds, saved.timeZoneId, modifiedAt, file.length(), shared.version(saved.id))
    }

    private fun forget(id: UUID) = synchronized(memory) {
        shared.bump(id)
        memory.remove(id)
    }

    private fun cacheRefreshDue(id: UUID): Boolean = synchronized(memory) {
        val now = nowMillis()
        val last = lastCacheRefresh[id]
        if (last != null && now - last in 0 until CACHE_REFRESH_MILLIS) return false
        if (lastCacheRefresh.size >= REMEMBERED_CONVERSATIONS * 4) lastCacheRefresh.clear()
        lastCacheRefresh[id] = now
        true
    }

    private class SavedSource(val engine: TranscriptionEngineKind?, val modelVariant: String?, val inputName: String?, val languageCode: String?, val utcOffsetSeconds: Int?, val timeZoneId: String?)

    private fun savedTitle(data: ByteArray): Pair<String?, Boolean> {
        val container = parseHistoryBytes(data).asHistoryObject()
        val automatic = lenientHistory { container.optional("titleIsAutomatic")?.asHistoryBoolean() } ?: false
        return container.optional("title")?.asHistoryString() to automatic
    }

    private fun savedSource(data: ByteArray): SavedSource {
        val container = parseHistoryBytes(data).asHistoryObject()
        return SavedSource(
            engine = lenientHistory { container.optional("engine")?.asHistoryEngine() },
            modelVariant = lenientHistory { container.optional("modelVariant")?.asHistoryString() },
            inputName = lenientHistory { container.optional("inputName")?.asHistoryString() },
            languageCode = lenientHistory { container.optional("languageCode")?.asHistoryString() }?.let(TranscriptSessionRecord.Companion::plausibleLanguageCode),
            utcOffsetSeconds = lenientHistory { container.optional("utcOffsetSeconds")?.asHistoryInt() }?.let(TranscriptSessionRecord.Companion::plausibleUtcOffset),
            timeZoneId = lenientHistory { container.optional("timeZoneId")?.asHistoryString() },
        )
    }

    fun load(id: UUID): TranscriptSessionRecord? = decodeRecord(fileFor(id))

    /**
     * As [load], but a file that is there and can't be read right now (a
     * read error) throws instead of reading as no conversation: the
     * conversation open in History then stays on screen. Null when there is
     * no such file, or it is damaged for good. The iPhone's store does the
     * same.
     */
    @Throws(IOException::class)
    fun loadThrowing(id: UUID): TranscriptSessionRecord? {
        val data = try {
            Files.readAllBytes(fileFor(id).toPath())
        } catch (_: NoSuchFileException) {
            return null
        }
        return decodeRecord(data)
    }

    /** The conversation files in the directory, without reading them. */
    private fun recordFiles(forDeletion: Boolean = false): List<File> {
        sweepIfPending()
        val files = directory.listFiles()
        if (files == null && forDeletion && !historyFolderIsMissing()) {
            throw IOException("Could not list saved conversations")
        }
        return files?.filter { it.extension == "json" } ?: emptyList()
    }

    /**
     * Also when a file is in the place of a folder above it: nothing can be
     * saved there, so nothing is left to delete.
     */
    private fun historyFolderIsMissing(): Boolean =
        Files.notExists(directory.toPath(), NOFOLLOW_LINKS) ||
            generateSequence(directory.absoluteFile.parentFile) { it.parentFile }.firstOrNull { it.exists() }?.let { Files.isRegularFile(it.toPath()) } == true

    private fun readBytes(file: File): ByteArray? = try {
        file.readBytes()
    } catch (_: IOException) {
        null
    }

    /**
     * A file that fails to decode (truncated write, a future format the
     * current build doesn't understand) comes back null and is skipped by
     * the list and search - one bad session must never hide every other.
     */
    private fun decodeRecord(file: File): TranscriptSessionRecord? {
        val data = readBytes(file) ?: return null
        return decodeRecord(data)
    }

    /**
     * A file cut off mid-write still gives every whole line before the cut
     * (see [TornConversationFile]); a complete file that does not decode is
     * damaged for good and comes back null.
     */
    private fun decodeRecord(data: ByteArray): TranscriptSessionRecord? =
        lenientHistory { TranscriptSessionRecord.fromJson(strictUtf8(data)) }
            ?: TornConversationFile.recovered(data)?.let { repaired -> lenientHistory { TranscriptSessionRecord.fromJson(strictUtf8(repaired)) } }

    /**
     * A cache file is trusted only if it was written after its conversation.
     * The same time is not after: a phone's file clock ticks every few
     * milliseconds, so a newer save can carry its old cache's time, and a
     * tie only costs rebuilding the summary.
     */
    private fun isFresh(cache: File, recordFile: File): Boolean {
        val cacheDate = modificationDate(cache) ?: return false
        val recordDate = modificationDate(recordFile) ?: return false
        return cacheDate > recordDate
    }

    private fun cachedSummary(recordFile: File): TranscriptSessionSummary? {
        val cache = summaryFile(recordFile)
        if (!isFresh(cache, recordFile)) return null
        val data = readBytes(cache) ?: return null
        return lenientHistory {
            val container = parseHistoryBytes(data).asHistoryObject()
            val format = container.required("format").asHistoryInt()
            val summary = TranscriptSessionSummary.fromJsonElement(container.required("summary"))
            summary.takeIf { format == SUMMARY_FORMAT && (it.segmentCount == 0 || it.lastLineAt != null) }
        }
    }

    internal fun writeSummary(summary: TranscriptSessionSummary, recordFile: File, recordModifiedAt: FileTime?) {
        val data = buildJsonObject {
            put("format", SUMMARY_FORMAT)
            put("summary", summary.toJsonObject())
        }.toString().toByteArray(Charsets.UTF_8)
        try {
            summariesDirectory.mkdirs()
            PrivateFileWrites.write(summaryFile(recordFile), data)
        } catch (_: IOException) {
        }
        removeCacheIfConversationChanged(summaryFile(recordFile), recordFile, recordModifiedAt)
    }

    /**
     * A listing off the main thread can read a conversation just before
     * it is deleted, or saved again, and write its cache just after. A
     * cache for a deleted conversation still holds its words; one for an
     * older version is newer than the file and would pass as fresh. Either
     * way the cache goes, and the next listing rebuilds it.
     */
    private fun removeCacheIfConversationChanged(cache: File, recordFile: File, recordModifiedAt: FileTime?) {
        val now = modificationDate(recordFile)
        if (now == null || now != recordModifiedAt) removeCache(cache)
    }

    private fun cachedSearchText(recordFile: File): String? {
        val cache = searchTextFile(recordFile)
        if (!isFresh(cache, recordFile)) return null
        val data = readBytes(cache) ?: return null
        return lenientHistory { strictUtf8(data) }
    }

    private fun writeSearchText(text: String, recordFile: File, recordModifiedAt: FileTime?) {
        var written = false
        try {
            summariesDirectory.mkdirs()
            PrivateFileWrites.write(searchTextFile(recordFile), text.toByteArray(Charsets.UTF_8))
            written = true
        } catch (_: IOException) {
        }
        removeCacheIfConversationChanged(searchTextFile(recordFile), recordFile, recordModifiedAt)
        // Only now that the new file is on disk: a failed or interrupted
        // rebuild keeps the old file, so search never loses a conversation.
        // Done per conversation as it is rebuilt, so no folder scan is needed.
        if (written && searchTextFile(recordFile).exists()) {
            for (older in olderSearchTextFiles(recordFile)) removeCache(older)
        }
    }

    fun listSummaries(): List<TranscriptSessionSummary> = summaries(recordFiles())

    /** Keep a place for each file that could not even supply a History row. */
    fun listForExport(): List<TranscriptSessionSummary?> {
        val files = recordFiles().filter { historyUuidPattern.matches(it.nameWithoutExtension) }
        val readable = summaries(files)
        return if (readable.size == files.size) readable else readable + List(files.size - readable.size) { null }
    }

    /**
     * Summaries of the conversations whose file was written at or after
     * [cutoff]. Checking a file's date is far cheaper than opening it, so
     * "what was being saved in the last half hour" doesn't read a year of
     * history at launch.
     */
    fun summariesModifiedSince(cutoff: Double): List<TranscriptSessionSummary> {
        val recent = recordFiles().filter { file ->
            val modified = modificationDate(file) ?: return@filter true
            modified.toMillis() / 1_000.0 >= cutoff
        }
        return summaries(recent)
    }

    private fun summaries(files: List<File>): List<TranscriptSessionSummary> =
        files.mapNotNull { summaryForListing(it) }.sortedByDescending { it.startedAt }

    private fun summaryForListing(file: File, unreadable: (ByteArray, FileTime?) -> Unit = { _, _ -> }): TranscriptSessionSummary? {
        cachedSummary(file)?.let { return it }
        val read = modificationDate(file)
        val data = readBytes(file) ?: return null
        val record = decodeRecord(data)
        if (record == null) {
            unreadable(data, read)
            return null
        }
        val summary = TranscriptSessionSummary.summarizing(record)
        writeSummary(summary, file, read)
        return summary
    }

    /**
     * Case-insensitive substring search over segment text and speaker
     * names, with Hebrew niqqud stripped from both the query and the
     * stored text first. Niqqud is how vowels are written in Hebrew, but
     * almost nobody types it when searching, and speech engines rarely
     * emit it either - without stripping it, a search for a plain-typed
     * word would fail to find a session where the transcript happened to
     * include the pointed form.
     *
     * A matching summary's `preview` is replaced with the line that
     * actually matched (see [matchingSnippet]), so a search result shows
     * why it matched instead of always repeating the conversation's
     * first line - this only changes the copy returned here, never the
     * cached summary written to disk.
     */
    fun search(query: String): List<TranscriptSessionSummary> {
        val words = searchWords(query)
        if (words.isEmpty()) return listSummaries()

        val ranked = words.any { it.forms.size > 1 }
        class Hit(val summary: TranscriptSessionSummary, val rank: SearchRank)
        fun result(summary: TranscriptSessionSummary, prepared: PreparedSearch): Hit {
            val snippet = matchingSnippet(words, prepared)
            // The best preview can use a variant even when every word
            // occurs as typed elsewhere in the conversation.
            val rank = when {
                !ranked || snippet?.asTyped == true -> SearchRank.SAME_LINE
                words.size > 1 && words.none { it.needsVariant(prepared.words) } -> SearchRank.ACROSS_LINES
                else -> SearchRank.VARIANT
            }
            val result = summary.copy(
                preview = snippet?.text ?: summary.preview,
                languageCode = if (snippet == null) summary.languageCode else snippet.languageCode,
                searchFallback = rank != SearchRank.SAME_LINE,
            )
            return Hit(result, rank)
        }

        return recordFiles()
            .mapNotNull { file ->
                // Fast path: the conversation's prepared search text says
                // no, or says yes and its summary is ready.
                val prepared = cachedSearchText(file)?.let(::preparedSearch)
                if (prepared != null) {
                    if (!words.all { it.found(prepared.words) }) return@mapNotNull null
                    val cached = cachedSummary(file)
                    if (cached != null) return@mapNotNull result(cached, prepared)
                }
                // Slow path, once per conversation: read it whole and write
                // the files that make the next search fast.
                val read = modificationDate(file)
                val record = decodeRecord(file) ?: return@mapNotNull null
                val summary = TranscriptSessionSummary.summarizing(record)
                val text = searchableText(record)
                writeSummary(summary, file, read)
                writeSearchText(text, file, read)
                val made = preparedSearch(text) ?: return@mapNotNull null
                if (!words.all { it.found(made.words) }) return@mapNotNull null
                result(summary, made)
            }
            .sortedWith(compareBy<Hit> { it.rank }.thenByDescending { it.summary.startedAt })
            .map { it.summary }
    }

    /**
     * Every starred line in saved history, newest conversation first and
     * in spoken order within one. Only conversations whose summary counts
     * a star are opened.
     */
    fun starredLines(): List<StarredLine> =
        listSummaries()
            .filter { it.starredCount > 0 }
            .mapNotNull { load(it.id) }
            .flatMap { record ->
                record.segments
                    .filter { it.isStarred }
                    .map { StarredLine(record.id, record.startedAt, it, record.title, record.engine, record.modelVariant, record.languageCode, record.utcOffsetSeconds, record.timeZoneId, record.fromRecording) }
            }

    /**
     * A saved voice was renamed: every saved conversation that said the
     * old name now says the new one, so fixing a misspelling reaches the
     * days before it too, and a search for the new name finds them. Every
     * conversation is checked as raw JSON, because its search text leaves
     * out a line this build cannot read. Returns how many changed.
     */
    fun renameSpeaker(from: String, to: String): Int {
        if (from.isEmpty() || to.isEmpty() || from == to) return 0
        var changed = 0
        for (file in recordFiles()) {
            val patched = patchRecordFile(file, writeSearchText = true) { object_ ->
                var any = false
                val lines = object_["segments"] as? JsonArray ?: return@patchRecordFile null
                val renamed = lines.map { entry ->
                    val line = entry as? JsonObject
                    if (line != null && (line["speakerName"] as? JsonPrimitive)?.takeIf { it.isString }?.content == from) {
                        any = true
                        JsonObject(line + ("speakerName" to JsonPrimitive(to)))
                    } else {
                        entry
                    }
                }
                if (any) JsonObject(object_ + ("segments" to JsonArray(renamed))) else null
            }
            if (!patched) continue
            changed += 1
        }
        return changed
    }

    /**
     * Names a saved conversation, or removes its name with an empty one.
     * [read] runs once the file is read, before the name is written. A file
     * that is there but can't be read just now throws, as in [fixText]:
     * taken for gone, it was named with nothing written, and History said
     * the name was saved.
     */
    fun rename(id: UUID, title: String, read: () -> Unit = {}) {
        val file = fileFor(id)
        val trimmed = historyTrimmed(title)
        patchRecordFile(file, writeSearchText = true, throwIfUnreadable = true) { object_ ->
            read()
            val untouched = object_ - "titleIsAutomatic"
            if (trimmed.isEmpty()) JsonObject(untouched - "title") else JsonObject(untouched + ("title" to JsonPrimitive(trimmed)))
        }
    }

    /**
     * Stars a saved line, or takes its star away, after the conversation
     * ended: a line starred later protects its conversation from being
     * cleared out just as one starred while it was said does. Returns the
     * line's new state, or null when the conversation or line is gone. With
     * [to], the line takes that state instead of the other one. With
     * [throwIfUnreadable], a file that is there but can't be read just now
     * throws, as in [fixText], so a star waiting for room keeps waiting
     * instead of being taken for gone.
     */
    fun toggleStar(segmentID: UUID, inSession: UUID, to: Boolean? = null, throwIfUnreadable: Boolean = false): Boolean? {
        val file = fileFor(inSession)
        var state: Boolean? = null
        patchRecordFile(file, writeSearchText = false, throwIfUnreadable = throwIfUnreadable) { object_ ->
            val lines = object_["segments"] as? JsonArray ?: return@patchRecordFile null
            val index = lines.indexOfFirst { rawSegmentID(it) == segmentID }
            if (index < 0) return@patchRecordFile null
            val line = lines[index] as JsonObject
            val starred = to ?: !((line["isStarred"] as? JsonPrimitive)?.takeIf { !it.isString }?.content == "true")
            state = starred
            JsonObject(object_ + ("segments" to JsonArray(lines.toMutableList().also { it[index] = JsonObject(line + ("isStarred" to JsonPrimitive(starred))) })))
        }
        return state
    }

    private fun rawSegmentID(entry: JsonElement): UUID? {
        val text = ((entry as? JsonObject)?.get("id") as? JsonPrimitive)?.takeIf { it.isString }?.content ?: return null
        return if (historyUuidPattern.matches(text)) UUID.fromString(text) else null
    }

    /**
     * Changes one field of a conversation file in place. The file is
     * patched as raw JSON, so a line this build cannot read, or a field it
     * does not know, is written back with its values instead of being
     * dropped by a decode and re-encode (spacing is not kept). `patch` returns null to leave the
     * file untouched. Returns whether the file was rewritten.
     */
    private fun patchRecordFile(
        file: File,
        writeSearchText: Boolean,
        throwIfUnreadable: Boolean = false,
        patch: (JsonObject) -> JsonObject?,
    ): Boolean = synchronized(lock) {
        sweepIfPending()
        if (!file.exists()) return false
        val data = (if (throwIfUnreadable) file.readBytes() else readBytes(file)) ?: return false
        val whole = lenientHistory { parseHistoryJson(strictUtf8(data)).asHistoryObject() }
            ?: TornConversationFile.recovered(data)?.let { repaired -> lenientHistory { parseHistoryJson(strictUtf8(repaired)).asHistoryObject() } }
        val patched = lenientHistory { whole?.let(patch) } ?: return false
        val id = lenientHistory { UUID.fromString(file.nameWithoutExtension) }
        betweenPatchReadAndWrite?.invoke()
        if (id != null) forget(id)
        PrivateFileWrites.write(file, patched.toString().toByteArray(Charsets.UTF_8))
        val record = lenientHistory { TranscriptSessionRecord.fromJson(patched.toString()) } ?: return true
        val written = modificationDate(file)
        writeSummary(TranscriptSessionSummary.summarizing(record), file, written)
        if (writeSearchText) writeSearchText(searchableText(record), file, written)
        return true
    }

    fun fixText(segmentID: UUID, inSession: UUID, text: String): Boolean = fixText(segmentID, inSession) { text }

    /**
     * Changes the text of one line as the file has it now, and writes
     * nothing when that leaves it as it was. False when the conversation or
     * line is not there, the text stays the same, or the file is damaged for
     * good; a
     * file that exists but cannot be read now throws, so the caller keeps the
     * change waiting instead of taking it for gone.
     */
    fun fixText(segmentID: UUID, inSession: UUID, change: (String) -> String): Boolean {
        val file = fileFor(inSession)
        return patchRecordFile(file, writeSearchText = true, throwIfUnreadable = true) { object_ ->
            if (object_["wordsFrozen"] == JsonPrimitive(true)) return@patchRecordFile null
            val lines = object_["segments"] as? JsonArray ?: return@patchRecordFile null
            val index = lines.indexOfFirst { rawSegmentID(it) == segmentID }
            if (index < 0) return@patchRecordFile null
            val line = lines[index] as JsonObject
            val old = (line["text"] as? JsonPrimitive)?.takeIf { it.isString }?.content ?: return@patchRecordFile null
            val text = change(old)
            if (text == old) return@patchRecordFile null
            JsonObject(object_ + ("segments" to JsonArray(lines.toMutableList().also { it[index] = JsonObject(line + ("text" to JsonPrimitive(text))) })))
        }
    }

    private fun removeCache(cache: File) {
        try {
            Files.deleteIfExists(cache.toPath())
        } catch (_: IOException) {
            System.err.println("History cache delete failed: ${cache.name}")
        }
    }

    private fun removeCaches(file: File) {
        removeCache(summaryFile(file))
        removeCache(searchTextFile(file))
        for (older in olderSearchTextFiles(file)) removeCache(older)
    }

    // An orphan is its own persistent retry request. Only a successful listing
    // can tell us which records are gone. Hold the save lock until removal.
    private fun retryCacheDeletes() = synchronized(lock) {
        val caches = summariesDirectory.list() ?: return@synchronized
        val records = directory.list()?.toHashSet() ?: return@synchronized
        for (name in caches) {
            val stem = name.substringBefore('.')
            if ("$stem.json" in records || stem.length != 36) continue
            if (runCatching { UUID.fromString(stem) }.isFailure) continue
            if (name == "$stem.json" || (name.startsWith("$stem.search-v") && name.endsWith(".txt"))) {
                removeCache(File(summariesDirectory, name))
            }
        }
    }

    // The whole sweep holds the save lock: a save or an edit has its
    // temporary copy on disk only while it holds that lock, so the sweep
    // never takes one still in flight for a leftover, however old a clock
    // jump or a long pause makes it look.
    fun sweepStrayTemporaries(olderThanMillis: Long = 60_000): Unit = synchronized(lock) {
        sweepPending.set(false)
        retryCacheDeletes()
        beforeTemporarySweep?.invoke()
        removeOldTemporaries(olderThanMillis)
    }

    private fun removeOldTemporaries(olderThanMillis: Long = 60_000) {
        val cutoff = System.currentTimeMillis() - olderThanMillis
        for (folder in listOf(directory, summariesDirectory)) {
            for (stray in PrivateFileWrites.leftovers(folder)) {
                try {
                    if (stray.lastModified() < cutoff) removeCache(stray)
                } catch (_: Exception) {
                }
            }
        }
    }

    fun delete(id: UUID) = delete(id, null, 0.0) {}

    private fun manualJournalWindows(id: UUID? = null, deletedAt: Double? = null): Map<UUID, TranscriptSessionSummary.JournalWindow> {
        // An unreadable neighbour may have started partway through the
        // interval. In that case only lines identified by ID are safe.
        val files = recordFiles()
        if (id != null && fileFor(id) !in files) return emptyMap()
        val windows = mutableMapOf<UUID, TranscriptSessionSummary.JournalWindow>()
        for (file in files) {
            val summary = summaryForListing(file) ?: return emptyMap()
            if (!summary.id.toString().equals(file.nameWithoutExtension, ignoreCase = true)) return emptyMap()
            if (summary.id in windows) return emptyMap()
            windows[summary.id] = summary.journalWindow(running = false, nextStartedAt = deletedAt)
        }
        return windows
    }

    /** Removes the sound of deleted conversations. What can't go shows as a failed deletion and is tried again at the next sweep. */
    internal fun removeSound(clips: ProblemAudioStore) = synchronized(lock) {
        left = left.copy(sound = !clips.emptyTrash())
    }

    internal fun delete(id: UUID, journal: SessionJournal?, deletedAt: Double, clips: ProblemAudioStore? = null, log: (String) -> Unit): Unit = synchronized(lock) {
        sweepIfPending()
        removeOldTemporaries()
        val file = fileFor(id)
        val exists = try {
            Files.getLastModifiedTime(file.toPath())
            true
        } catch (_: NoSuchFileException) {
            false
        }
        val windows = if (journal != null && exists) manualJournalWindows(id, deletedAt) else emptyMap()
        forget(id)
        encodedLines.forget(id)
        removeCaches(file)
        if (!exists && clips == null) return
        // The queue may include an earlier expiry that had no next
        // conversation at the time. Bound that one too before retrying.
        fun bounded(start: Double, owner: UUID? = null): TranscriptSessionSummary.JournalWindow? {
            val cutoff = windows[id]?.end ?: return null
            val next = windows.asSequence().filter { it.key != owner && it.value.start >= start }
                .minOfOrNull { it.value.start }
            if (owner == null && next == null) return null
            return TranscriptSessionSummary.JournalWindow(start, minOf(cutoff, next ?: cutoff))
        }
        val window = windows[id]?.let { bounded(it.start, id) }
        val target = PendingCaptionRemovals.Target(file.nameWithoutExtension, window)
        // As with expiry, reserve the retry before removing the record.
        // A broken queue or a full disk must leave an item the user can retry.
        val pending = if (journal == null || !exists) null else try {
            PendingCaptionRemovals(directory, journal, listOf(target)) { start -> bounded(start) }
        } catch (error: Exception) {
            throw IOException("Could not prepare journal cleanup", error)
        }
        clips?.discard(id)
        if (exists) {
            try {
                Files.delete(file.toPath())
            } catch (error: IOException) {
                if (clips?.restore(id) == false) left = left.copy(sound = true)
                throw error
            }
        }
        if (pending != null) left = left.copy(lines = !pending.finish(listOf(target), log))
        if (clips != null) removeSound(clips)
        if (exists) clearExpiryFailureIfEmpty()
    }

    private fun clearExpiryFailureIfEmpty() {
        if (!left.expired && !left.lines) return
        val files = directory.listFiles() ?: return
        if (files.none { it.extension == "json" || it.name == ".pending-caption-removals" || it.name == ".pending-expiry-removals" }) {
            left = left.copy(expired = false, lines = false)
        }
    }

    /**
     * Deletes the conversation files that cannot be read (damaged for good,
     * or empty) and were last written before [modifiedBefore]: the list
     * skips them, so nothing else would ever remove the words they may
     * still hold. A file in [protecting], or one that cannot be read at this
     * moment (not the same as damaged), stays. So does a file that is valid
     * JSON this build cannot decode: a newer build may have written it, and
     * it may be a conversation kept by choice. Both that and a file that
     * cannot be deleted are reported to [log] by name, never by content. The
     * marked caption lines of a deleted file's conversation leave [journal].
     * Returns how many went.
     */
    fun deleteUnreadable(modifiedBefore: Double, protecting: Set<UUID> = emptySet(), journal: SessionJournal? = null, log: (String) -> Unit = {}): Int =
        deleteExpiredFiles(modifiedBefore, protecting, onlyDamaged = true, journal, null, log)

    private class HistoryFile(val file: File, val id: UUID?, val summary: TranscriptSessionSummary?, val modified: Double?) {
        fun expires(cutoff: Double, onlyDamaged: Boolean): Boolean =
            if (summary != null) !onlyDamaged && !summary.isKeptByChoice && summary.lastActiveAt < cutoff
            else modified != null && modified < cutoff
    }

    private fun retentionFiles(protecting: Set<UUID>, cutoff: Double, log: (String) -> Unit): List<HistoryFile> =
        recordFiles().map { file ->
            val id = lenientHistory { UUID.fromString(file.nameWithoutExtension) }?.takeIf { it.toString().equals(file.nameWithoutExtension, ignoreCase = true) }
            var damaged: Double? = null
            val summary = summaryForListing(file) { data, date ->
                val modified = date?.toMillis()?.div(1_000.0) ?: return@summaryForListing
                if (modified >= cutoff || id in protecting) return@summaryForListing
                if (isJson(data)) {
                    log("kept, valid JSON this version cannot read: ${file.name}")
                } else {
                    damaged = modified
                }
            }
            HistoryFile(file, id, summary, damaged)
        }

    private fun isJson(data: ByteArray): Boolean {
        val value = lenientHistory { parseHistoryBytes(data) } ?: return false
        return value !is JsonPrimitive || value.isString || value is JsonNull ||
            value.content == "true" || value.content == "false" || historyNumberPattern.matches(value.content)
    }

    /** A search has no retention scan. Only a full listing can report zero damaged files. */
    data class Listing(
        val summaries: List<TranscriptSessionSummary>,
        val damagedDates: List<Double>?,
        val unreadable: Int,
        val expiryFailed: StateFlow<Boolean> = MutableStateFlow(false),
    )

    fun historyForDisplay(query: String, protecting: Set<UUID>): Listing {
        if (query.isNotBlank()) return Listing(search(query), null, 0)
        val files = retentionFiles(protecting, Double.POSITIVE_INFINITY) {}
        return Listing(
            files.mapNotNull { it.summary }.sortedByDescending { it.startedAt },
            files.mapNotNull { it.modified },
            files.count { it.id != null && it.summary == null },
            lastExpiryFailed.asStateFlow(),
        )
    }

    internal fun deleteExpiredFiles(cutoff: Double, protecting: Set<UUID>, onlyDamaged: Boolean, journal: SessionJournal?, clips: ProblemAudioStore?, log: (String) -> Unit): Int = synchronized(lock) {
        var deleted = 0
        var failed = false
        var soundLost = false
        val files = retentionFiles(protecting, cutoff, log)
        var expired = files.filter { it.expires(cutoff, onlyDamaged) && it.id !in protecting }
        val targets = mutableMapOf<File, PendingCaptionRemovals.Target>()
        var leftInJournal = false
        val pending = journal?.let {
            // A shared hundredth gives neither conversation an exclusive time window.
            val starts = files.mapNotNull { it.summary?.journalWindow(false)?.start }.sorted()
            // An unreadable neighbour could start inside any inferred window.
            val allStartsKnown = starts.size == files.size
            val next = mutableMapOf<Double, Double>()
            for (i in 1 until starts.size) next.putIfAbsent(starts[i - 1], starts[i])
            for (entry in expired) {
                val id = entry.id ?: continue
                val summary = entry.summary?.takeIf { allStartsKnown && it.id == id }
                val window = summary?.journalWindow(running = false, nextStartedAt = cutoff)?.let {
                    it.copy(end = next[it.start] ?: it.end)
                }
                targets[entry.file] = PendingCaptionRemovals.Target(entry.file.nameWithoutExtension, window)
            }
            // Reserve the retry record before deleting anything, even when
            // there may not be room for a second copy of the journal.
            try {
                pendingCleanup(journal, targets.values.toList(), log) { leftInJournal = true }
            } catch (_: Exception) {
                // Without room for a retry, only unmarked conversations can safely go.
                log("could not prepare journal cleanup")
                if (!PendingCaptionRemovals.clean(targets.values, journal, checkOnlyBefore = cutoff)) {
                    log("journal cleanup blocked expiry")
                    failed = true
                    expired = expired.filter { entry ->
                        val target = targets[entry.file] ?: return@filter true
                        PendingCaptionRemovals.clean(listOf(target), journal, checkOnlyBefore = cutoff)
                    }
                }
                null
            }
        }
        val removed = mutableListOf<PendingCaptionRemovals.Target>()
        for (entry in expired) {
            val file = entry.file
            entry.id?.let { clips?.discard(it) }
            try {
                Files.delete(file.toPath())
                deleted += 1
                entry.id?.let { id ->
                    targets[file]?.let { removed += it }
                    forget(id)
                    encodedLines.forget(id)
                }
                removeCaches(file)
            } catch (_: Exception) {
                failed = true
                if (entry.id != null && clips?.restore(entry.id) == false) soundLost = true
                log("delete failed: ${file.name}")
            }
        }
        if (pending?.finish(removed, log) == false) leftInJournal = true
        // A sweep limited to damaged files cannot clear a previous expiry failure.
        if (onlyDamaged) return deleted
        // Without a readable record an earlier cleanup is still unfinished.
        val linesLeft = if (journal == null || pending != null) leftInJournal else left.lines
        var soundLeft = left.sound
        if (clips != null) {
            clips.deleteClips(olderThan = cutoff)
            soundLeft = !clips.emptyTrash() || soundLost || clips.clips(olderThan = cutoff).isNotEmpty()
        }
        left = Leftovers(failed, linesLeft, soundLeft)
        deleted
    }

    private fun pendingCleanup(journal: SessionJournal, adding: List<PendingCaptionRemovals.Target>, log: (String) -> Unit, leftBehind: () -> Unit = {}): PendingCaptionRemovals {
        // Only a legacy open window needs a scan. Without a reliable successor use the ID alone.
        val starts by lazy { manualJournalWindows().values.map { it.start } }
        fun bound(start: Double) = starts.asSequence().filter { it >= start }.minOrNull()?.let {
            TranscriptSessionSummary.JournalWindow(start, it)
        }
        val alternate = File(directory, ".pending-expiry-removals")
        val primary = try {
            PendingCaptionRemovals(directory, journal, adding, boundOpenWindow = ::bound)
        } catch (_: Exception) {
            log("using a separate expiry record")
            if (left.lines) leftBehind()
            return PendingCaptionRemovals(directory, journal, adding, alternate, ::bound)
        }
        // Retry any unfinished work even if the original record is usable again.
        if (alternate.exists()) {
            try {
                if (!PendingCaptionRemovals(directory, journal, emptyList(), alternate, ::bound).finish(emptyList(), log)) leftBehind()
            } catch (_: Exception) {
                log("could not read pending expiry")
                if (left.lines) leftBehind()
            }
        }
        return primary
    }

    internal fun retryJournalCleanup(journal: SessionJournal, log: (String) -> Unit) = synchronized(lock) {
        try {
            var leftBehind = false
            val pending = pendingCleanup(journal, emptyList(), log) { leftBehind = true }
            left = Leftovers(lines = !pending.finish(emptyList(), log) || leftBehind, sound = left.sound)
        } catch (_: Exception) {
            left = left.copy(expired = false)
            log("could not read pending journal cleanup")
        }
    }

    fun deleteAll(): Unit = synchronized(lock) {
        shared.bumpAll()
        synchronized(memory) { memory.clear() }
        encodedLines.forget()
        for (file in recordFiles(forDeletion = true)) Files.delete(file.toPath())
        // A save the system cut short (the app killed between writing the
        // copy and moving it into place) leaves that copy, her words, here.
        for (leftover in PrivateFileWrites.leftovers(directory)) removeCache(leftover)
        // The caches are rebuilt from the conversations. A folder that can't
        // go at once (a listing writing into it at that moment) must not make
        // deleting fail after the conversations themselves are gone; what
        // can be removed of it is.
        if (summariesDirectory.exists() && !summariesDirectory.deleteRecursively()) {
            System.err.println("History cache delete failed: ${summariesDirectory.name}")
            for (entry in summariesDirectory.listFiles() ?: emptyArray()) removeCache(entry)
        }
        left = Leftovers()
    }

    /**
     * Bytes used by conversations and their summaries. A file deleted or
     * replaced while this counts is passed over, as on the iPhone: walking
     * with java.nio threw then, and History's opening went with it.
     */
    fun totalSizeOnDisk(): Long = directory.walkTopDown().filter { it.isFile }.sumOf { it.length() }

    /**
     * One word of a search. Saved text is searched for the word as typed,
     * which also finds it with a prefix attached ("rofe" finds "la-rofe",
     * to the doctor). The reverse needs help: a query itself carrying one
     * of Hebrew's inseparable prefixes - vav ("and"), he ("the"), bet
     * ("in/with"), lamed ("to"), mem ("from"), shin ("that"), kaf ("as"),
     * and the everyday two-letter stacks of them (vav-he, vav-lamed,
     * vav-bet, vav-mem, shin-he, bet-he, lamed-he, mem-he) - is also looked
     * for with that prefix stripped, so "la-rofe" or "ve-ha-rofe" (typed
     * with the prefix, as people naturally do) also finds a bare "rofe".
     * Only stripped when three letters or more remain underneath, so a
     * short name is not cut down to something found everywhere. Unlike
     * the typed word, a stripped Hebrew form must fill a word. Only a
     * longer stem can take another prefix, since three letters after a
     * common prefix can just as easily belong to an unrelated word.
     *
     * Each of those is also looked for with the other number's ending,
     * which changes the word's last letter so "contains" can't reach it:
     * "trufa" (medicine) finds "trufot" and "trufat" (medicine of), "makom"
     * (place) finds "mekomot", and the other way round, "yeladim"
     * (children) finds "yeled" and "zmanim" (times) finds "zman". Run
     * over 4,635 broadcast and lecture lines, a singular from an everyday
     * list found 102 more of them, about nine in ten the same word ("zman"
     * also finds "muzmanim", invited); a plural finds the singular and
     * words on the same letters ("she'elot", questions, also finds
     * "sha'alti", I asked). A word of two letters is left as it is.
     */
    internal class SearchWord(word: String) {
        val forms: List<String>
        private val stripped = HashSet<String>()
        private var allowTypedPrefix = true

        init {
            val collected = variants(word)
            for (prefix in attachedPrefixes) {
                if (!word.startsWith(prefix)) continue
                val stem = word.substring(prefix.length)
                val length = historyGraphemes(stem).size
                // Keep shin in short names: dropping it turns Shlomo into "why".
                val minimum = if (prefix == "\u05E9") 4 else 3
                if (length < minimum) continue
                // When the stem can itself take a prefix, a second prefix
                // indicates a variant. Keep literal names with shorter stems.
                if (length >= 4) allowTypedPrefix = false
                for (form in variants(stem)) {
                    if (form in collected) continue
                    collected.add(form)
                    stripped.add(form)
                }
            }
            forms = collected
        }

        private fun variants(word: String): MutableList<String> {
            val result = arrayListOf(word)
            result.addAll(lastLetterForms(word))
            for (form in result.toList()) {
                for (other in numberForms(form)) if (other !in result) result.add(other)
            }
            return result
        }

        fun needsVariant(text: String) = forms.size > 1 && !wholeWord(text, forms.first(), allowTypedPrefix)

        fun found(text: String): Boolean = forms.any { form ->
            if (form in stripped) wholeWord(text, form) else text.contains(form)
        }

        private fun wholeWord(text: String, form: String, allowPrefix: Boolean = true): Boolean {
            fun boundary(index: Int) = index !in text.indices || isSearchWhitespace(text[index].code)
            var start = text.indexOf(form)
            while (start >= 0) {
                if (boundary(start + form.length)) {
                    if (boundary(start - 1)) return true
                    if (allowPrefix && form.length > 3 && attachedPrefixes.any { prefix ->
                            val from = start - prefix.length
                            from >= 0 && boundary(from - 1) && text.startsWith(prefix, from)
                        }) return true
                }
                start = text.indexOf(form, start + 1)
            }
            return false
        }

        companion object {
            /**
             * Longest first, so a two-letter stack is tried whole before its
             * first letter alone is tried on top of it.
             */
            val attachedPrefixes: List<String> = listOf(
                "וה", "ול", "וב", "ומ", "שה", "בה", "לה", "מה",
                "ו", "ה", "ב", "ל", "מ", "ש", "כ",
            )

            val finalForms: Map<String, String> = HebrewText.finalLetters.entries.associate { (final, ordinary) -> ordinary to final }

            /**
             * The word with its last letter in the other form: a name that
             * ends in a final letter is looked for with the ordinary one, as
             * it is written once a suffix follows ("shalom" finds "shlomi",
             * "alon" finds "aloni"), and one typed with the ordinary letter is
             * looked for with the final one. Not for a plural in -im, and not
             * for a word of two letters, so a search for "dan" does not find
             * "dani".
             */
            fun lastLetterForms(word: String): List<String> {
                val characters = historyGraphemes(word)
                if (characters.size < 3 || word.endsWith("ים")) return emptyList()
                val last = characters.last()
                val stem = characters.dropLast(1).joinToString("")
                HebrewText.finalLetters[last]?.let { return listOf(stem + it) }
                finalForms[last]?.let { return listOf(stem + it) }
                return emptyList()
            }

            fun numberForms(word: String): List<String> {
                val characters = historyGraphemes(word)
                if (characters.size < 3) return emptyList()
                val last = characters.last()
                val forms = ArrayList<String>()
                if (last == "ה" && characters.size >= 4) {
                    val stem = characters.dropLast(1).joinToString("")
                    forms += listOf(stem + "ות", stem + "ת")
                }
                val ordinary = HebrewText.finalLetters[last]
                if (ordinary != null && !word.endsWith("ים")) {
                    val stem = characters.dropLast(1).joinToString("") + ordinary
                    forms += listOf(stem + "ים", stem + "ות")
                }
                for (ending in listOf("ות", "ים")) {
                    if (word.endsWith(ending) && characters.size >= 5) {
                        val stemCharacters = characters.dropLast(2)
                        val stem = stemCharacters.joinToString("")
                        if (ending == "ות") forms.add(stem + "ה")
                        val stemLast = stemCharacters.lastOrNull()
                        val final = stemLast?.let { finalForms[it] }
                        if (final != null) {
                            forms.add(stemCharacters.dropLast(1).joinToString("") + final)
                        } else {
                            forms.add(stem)
                        }
                    }
                }
                return forms
            }
        }
    }

    /**
     * What every store on one folder shares: the lock, and a count of the writes
     * made to each conversation file. A store's autosave memory of a file is
     * trusted only while the count is what it was when the entry was made: a
     * rename through another store to a title of the same length, within the
     * file clock's resolution, leaves the file's date and size as they were,
     * and the count is then the only thing that shows the change.
     */
    private class FolderState {
        val lock = Any()
        private val counts = HashMap<UUID, Long>()
        private var epoch = 0L

        @Synchronized fun version(id: UUID): Long = epoch * VERSION_EPOCH_STEP + (counts[id] ?: 0L)

        @Synchronized fun bump(id: UUID) {
            counts[id] = (counts[id] ?: 0L) + 1
        }

        @Synchronized fun bumpAll() {
            epoch++
        }
    }

    companion object {
        private const val VERSION_EPOCH_STEP = 1L shl 32
        private val folderStates = HashMap<String, FolderState>()

        /** One lock and one edit counter per conversation folder, shared by every store on it. */
        private fun sharedStateForFolder(folder: File): FolderState = synchronized(folderStates) {
            folderStates.getOrPut(folder.absoluteFile.normalize().path) { FolderState() }
        }

        /**
         * Bumped whenever [TranscriptSessionSummary] changes meaning, so
         * summaries written by an older build are rebuilt instead of trusted.
         */
        internal const val SUMMARY_FORMAT = 6
        internal const val SUMMARIES_FOLDER_NAME = "summaries"
        internal const val REMEMBERED_CONVERSATIONS = 8
        internal const val CACHE_REFRESH_MILLIS = 120_000L

        /**
         * java.nio's file times come in whole seconds on Android, which made
         * two saves in the same second look like one; File keeps the
         * milliseconds on both platforms.
         */
        internal fun modificationDate(file: File): FileTime? {
            val millis = file.lastModified()
            return if (millis == 0L) null else FileTime.fromMillis(millis)
        }

        /**
         * One line per title, caption line and speaker name: first all of
         * them in the form searches compare (see [normalizedForSearch]),
         * then [SAID_MARK] on a line of its own, then the same lines as
         * they were said, for a result's preview. The mark is punctuation,
         * which the searchable form never holds. After a second mark, each of
         * those lines' language, empty where none is known.
         */
        internal fun searchableText(record: TranscriptSessionRecord): String {
            val said = ArrayList<String>()
            val languages = ArrayList<String>()
            record.title?.let {
                said.add(it)
                languages.add(record.languageCode.orEmpty())
            }
            for (segment in record.segments) {
                val language = (segment.languageCode ?: record.languageCode).orEmpty()
                said.add(segment.text)
                languages.add(language)
                // Not "speaker 2" or "unknown speaker": searching for "2" found
                // every conversation with a numbered voice.
                val name = segment.speakerName
                if (name != null && !TranscriptSessionSummary.isGenericLabel(name)) {
                    said.add(name)
                    languages.add(language)
                }
            }
            return said.joinToString("\n") { normalizedForSearch(it) } + "\n" + SAID_MARK + "\n" +
                said.joinToString("\n") { it.replace("\n", " ") } + "\n" + SAID_MARK + "\n" + languages.joinToString("\n")
        }

        internal const val SAID_MARK = "§"

        /** Walk the three sections together only as far as the preview needs, keeping empty lines aligned. */
        internal class PreparedSearch(val words: String, private val saidText: String, private val languageText: String) {
            class Lines(private val text: String) {
                private var start = 0
                private var end = -1

                fun advance(): Boolean {
                    start = end + 1
                    if (start > text.length) return false
                    end = text.indexOf('\n', start).let { if (it < 0) text.length else it }
                    return true
                }

                fun current(): String = text.substring(start, end)
            }

            val languages get() = Lines(languageText)
            val said get() = Lines(saidText).also { saidSplitCount.incrementAndGet() }
        }

        internal val saidSplitCount = AtomicInteger()

        internal val normalizationCounter = ThreadLocal<AtomicInteger?>()

        internal fun preparedSearch(text: String): PreparedSearch? {
            val separator = "\n" + SAID_MARK + "\n"
            val mark = text.indexOf(separator)
            val languages = text.lastIndexOf(separator)
            if (mark < 0 || mark + separator.length > languages) return null
            return PreparedSearch(text.substring(0, mark), text.substring(mark + separator.length, languages), text.substring(languages + separator.length))
        }

        /**
         * Turns saved or typed text into the form both sides of a search are
         * compared in. A hyphen or Hebrew Maqaf joining two halves of a word
         * is turned into a space before niqqud is stripped, so "tel-aviv" and
         * a Maqaf'd "tel-aviv" both split into two words the same way a plain
         * "tel aviv" does, instead of fusing into one word neither half of a
         * two-word search can find. Punctuation is turned into a space too,
         * rather than deleted outright, so dictation punctuation or Hebrew
         * gershayim quotes glued onto a word by voice dictation or typing
         * don't stop it matching the bare word.
         *
         * A mark between two digits is dropped instead, so an amount, a phone
         * number or a time saved as "2,500", "050-1234567" or "10:30" is
         * found by "2500", "0501234567" or "1030" too, not split in two.
         */
        private fun normalizedForSearch(text: String): String {
            normalizationCounter.get()?.incrementAndGet()
            val separated = HebrewText.separatingJoiners(joiningDigitGroups(text.replace("\n", " ")))
            val withoutNiqqud = foldingArabicSpelling(HebrewText.stripNiqqud(separated))
            val result = StringBuilder(withoutNiqqud.length)
            var index = 0
            while (index < withoutNiqqud.length) {
                val scalar = withoutNiqqud.codePointAt(index)
                if (!isMarkInsideHebrewWord(withoutNiqqud, index)) {
                    if (isPunctuationOrSymbol(scalar)) result.append(' ') else result.appendCodePoint(scalar)
                }
                index += Character.charCount(scalar)
            }
            return HebrewText.restoringFinalLetters(result.toString().lowercase(Locale.ROOT))
        }

        private fun isHebrewLetter(c: Char): Boolean = c in '\u05D0'..'\u05EA'

        /**
         * A geresh or gershayim, or the apostrophe or quote that stands for
         * it, between two Hebrew letters ("ג'ון", "צה"ל") is part of the word,
         * not a space: the line written with it and the search typed without
         * it are then the same word, and the search typed with it is one word,
         * not two single letters found apart.
         */
        private fun isMarkInsideHebrewWord(text: String, index: Int): Boolean {
            val c = text[index]
            if (c != '\u05F3' && c != '\u05F4' && c != '\'' && c != '"' && c != '\u2019') return false
            return index > 0 && index + 1 < text.length && isHebrewLetter(text[index - 1]) && isHebrewLetter(text[index + 1])
        }

        /**
         * Arabic spelling variants that people type one way and engines
         * write another: harakat (U+064B..U+065F), the superscript alef
         * (U+0670) and the stretching tatweel (U+0640) are dropped; hamza
         * and madda alefs and the wasla alef become a plain alef, a hamza on
         * waw or ya the plain letter, alef maqsura becomes ya, and ta marbuta becomes ha. Every folded letter
         * is one letter for one letter, so line numbers and word boundaries
         * are unchanged.
         */
        private fun foldingArabicSpelling(text: String): String {
            val folded = StringBuilder(text.length)
            text.codePoints().forEach { scalar ->
                when (scalar) {
                    in 0x064B..0x065F, 0x0670, 0x0640 -> Unit
                    0x0623, 0x0625, 0x0622, 0x0671 -> folded.append('\u0627')
                    0x0624 -> folded.append('\u0648')
                    0x0626, 0x0649 -> folded.append('\u064A')
                    0x0629 -> folded.append('\u0647')
                    else -> folded.appendCodePoint(scalar)
                }
            }
            return folded.toString()
        }

        private fun isPunctuationOrSymbol(scalar: Int): Boolean = when (Character.getType(scalar).toByte()) {
            Character.CONNECTOR_PUNCTUATION, Character.DASH_PUNCTUATION, Character.START_PUNCTUATION,
            Character.END_PUNCTUATION, Character.INITIAL_QUOTE_PUNCTUATION, Character.FINAL_QUOTE_PUNCTUATION,
            Character.OTHER_PUNCTUATION, Character.MATH_SYMBOL, Character.CURRENCY_SYMBOL,
            Character.MODIFIER_SYMBOL, Character.OTHER_SYMBOL,
            -> true
            else -> false
        }

        private fun isPunctuation(scalar: Int): Boolean = when (Character.getType(scalar).toByte()) {
            Character.CONNECTOR_PUNCTUATION, Character.DASH_PUNCTUATION, Character.START_PUNCTUATION,
            Character.END_PUNCTUATION, Character.INITIAL_QUOTE_PUNCTUATION, Character.FINAL_QUOTE_PUNCTUATION,
            Character.OTHER_PUNCTUATION,
            -> true
            else -> false
        }

        private fun isDecimalDigit(scalar: Int): Boolean = Character.getType(scalar).toByte() == Character.DECIMAL_DIGIT_NUMBER

        private fun joiningDigitGroups(text: String): String {
            val scalars = text.codePoints().toArray()
            val kept = StringBuilder()
            for ((index, scalar) in scalars.withIndex()) {
                val betweenDigits = index > 0 && index + 1 < scalars.size &&
                    isDecimalDigit(scalars[index - 1]) && isDecimalDigit(scalars[index + 1])
                if (betweenDigits && isPunctuation(scalar)) continue
                kept.appendCodePoint(scalar)
            }
            return kept.toString()
        }

        private fun isSearchWhitespace(codePoint: Int): Boolean =
            codePoint in 0x09..0x0D || codePoint == 0x20 || codePoint == 0x85 || codePoint == 0xA0 || codePoint == 0x1680 ||
                codePoint in 0x2000..0x200A || codePoint == 0x2028 || codePoint == 0x2029 || codePoint == 0x202F ||
                codePoint == 0x205F || codePoint == 0x3000

        /**
         * The words of a search, compared the way saved text is: without
         * niqqud, in lower case. A conversation is found when it holds every
         * one of them, in any order and on any line, so "rofe kadurim"
         * ("doctor pills") finds the visit where the doctor spoke about pills
         * three lines before naming them.
         */
        internal fun searchWords(query: String): List<SearchWord> {
            val words = ArrayList<String>()
            val current = StringBuilder()
            normalizedForSearch(query).codePoints().forEach { codePoint ->
                if (isSearchWhitespace(codePoint)) {
                    if (current.isNotEmpty()) words.add(current.toString())
                    current.setLength(0)
                } else {
                    current.appendCodePoint(codePoint)
                }
            }
            if (current.isNotEmpty()) words.add(current.toString())
            return words.map { SearchWord(it) }
        }

        private enum class SearchRank { SAME_LINE, ACROSS_LINES, VARIANT }

        private enum class LineMatch { NONE, VARIANT_PARTIAL, PARTIAL, VARIANT, ALL }

        private fun lineMatch(words: List<SearchWord>, text: String, allowPartial: Boolean): LineMatch {
            var typed = false
            var variant = false
            var miss = false
            for (word in words) {
                if (word.found(text)) {
                    if (word.needsVariant(text)) variant = true else typed = true
                } else if (allowPartial) {
                    miss = true
                } else {
                    return LineMatch.NONE
                }
                if (typed && miss) return LineMatch.PARTIAL
            }
            if (miss) return if (variant) LineMatch.VARIANT_PARTIAL else LineMatch.NONE
            return if (variant) LineMatch.VARIANT else LineMatch.ALL
        }

        /**
         * Lines holding every word as typed come first, followed by lines
         * needing a variant, in spoken order within each group. If no line
         * holds every word, use the same order for partial matches.
         * Opening a search result jumps to these.
         */
        fun matchingSegmentIDs(record: TranscriptSessionRecord, query: String): List<UUID> =
            matchingSegmentIDs(record, query) { true } ?: emptyList()

        /**
         * As above, checking [keepGoing] every few dozen lines: null, with
         * nothing partial, once it says to stop.
         */
        fun matchingSegmentIDs(record: TranscriptSessionRecord, query: String, keepGoing: () -> Boolean): List<UUID>? {
            val words = searchWords(query)
            if (words.isEmpty()) return emptyList()
            val holdingAll = ArrayList<UUID>()
            val variants = ArrayList<UUID>()
            val holdingAny = ArrayList<UUID>()
            val partialVariants = ArrayList<UUID>()
            val names = HashMap<String, String>()
            for ((index, segment) in record.segments.withIndex()) {
                if (index % 64 == 0 && !keepGoing()) return null
                val text = searchableLine(segment, names)
                when (lineMatch(words, text, allowPartial = holdingAll.isEmpty() && variants.isEmpty())) {
                    LineMatch.ALL -> holdingAll.add(segment.id)
                    LineMatch.VARIANT -> variants.add(segment.id)
                    LineMatch.PARTIAL -> holdingAny.add(segment.id)
                    LineMatch.VARIANT_PARTIAL -> partialVariants.add(segment.id)
                    LineMatch.NONE -> Unit
                }
            }
            if (variants.isNotEmpty()) holdingAll.addAll(variants)
            if (holdingAll.isNotEmpty()) return holdingAll
            if (partialVariants.isNotEmpty()) holdingAny.addAll(partialVariants)
            return holdingAny
        }

        private fun searchableLine(segment: SavedSegment, names: MutableMap<String, String>): String {
            val text = normalizedForSearch(segment.text)
            val name = segment.speakerName ?: return text
            val speaker = names.getOrPut(name) {
                if (TranscriptSessionSummary.isGenericLabel(name)) "" else normalizedForSearch(name)
            }
            return "$text\n$speaker"
        }

        /**
         * The first of [matchingSegmentIDs], found without preparing the
         * lines after it when a line holds every word as typed, so a long
         * conversation opened from a search can jump before the rest are
         * looked at.
         */
        fun firstMatchingSegmentID(record: TranscriptSessionRecord, query: String): UUID? {
            val words = searchWords(query)
            if (words.isEmpty()) return null
            var best = LineMatch.NONE
            var first: UUID? = null
            val names = HashMap<String, String>()
            for (segment in record.segments) {
                val line = searchableLine(segment, names)
                val match = lineMatch(words, line, allowPartial = best < LineMatch.PARTIAL)
                if (match <= best) continue
                if (match == LineMatch.ALL) return segment.id
                best = match
                first = segment.id
            }
            return first
        }

        /**
         * Preview the first line of the best match, as it was said and
         * truncated like a normal preview. Read from prepared search text so a
         * search never reads a conversation back off disk to build it.
         */
        internal class Snippet(val text: String, val languageCode: String?, val asTyped: Boolean)

        private fun matchingSnippet(words: List<SearchWord>, prepared: PreparedSearch): Snippet? {
            val searchable = PreparedSearch.Lines(prepared.words)
            val said = prepared.said
            val languages = prepared.languages
            var best = LineMatch.NONE
            var fallback: Snippet? = null
            while (searchable.advance() && said.advance() && languages.advance()) {
                val line = searchable.current()
                if (line.isEmpty()) continue
                val match = lineMatch(words, line, allowPartial = best < LineMatch.PARTIAL)
                if (match <= best) continue
                best = match
                val snippet = Snippet(
                    TranscriptSessionSummary.truncatedForPreview(said.current()),
                    languages.current().ifEmpty { null },
                    match == LineMatch.ALL,
                )
                if (match == LineMatch.ALL) return snippet
                fallback = snippet
            }
            return fallback
        }

        /**
         * A plain-text rendering for sharing or reviewing a session outside
         * the app (e.g. sent as a .txt file). The clock time is computed
         * by hand from the raw seconds plus a caller-supplied UTC offset
         * rather than through a date formatter, which is locale-sensitive and
         * would otherwise make this render differently on a test machine than
         * on the phone. The app passes the phone's offset at each timestamp;
         * tests pass 0.
         *
         * Opens with the conversation's name, if it has one, and its date:
         * pasted into a chat or a note, the lines alone never say which day
         * the doctor said it.
         */
        fun exportText(record: TranscriptSessionRecord, utcOffsetSeconds: Int = 0): String =
            exportText(record, utcOffsetAt = { utcOffsetSeconds })

        /**
         * As above, with the offset looked up per timestamp: a summer
         * conversation shared in winter keeps the clock times it was said at.
         * With [marksUncertain], a line the engine was unsure of says so.
         */
        fun exportText(record: TranscriptSessionRecord, utcOffsetAt: (Double) -> Int, marksUncertain: Boolean = false, decimalComma: Boolean = false, currentLanguageCode: String = "he"): String {
            val body = exportBody(record, utcOffsetAt, marksUncertain, decimalComma, currentLanguageCode)
            return if (record.cutShort) "${TranscriptSessionRecord.cutShortNote}\n\n$body" else body
        }

        private fun exportBody(record: TranscriptSessionRecord, utcOffsetAt: (Double) -> Int, marksUncertain: Boolean, decimalComma: Boolean, currentLanguageCode: String): String {
            val formatted = record.segments.map { segment ->
                val time = record.timeText(segment, record.utcOffsetSeconds(utcOffsetAt, segment.startTimestamp))
                val star = if (segment.isStarred) "★ " else ""
                // As on the caption screen: pasted into a chat, "050 123
                // 4567" in a Hebrew line would read "4567 123 050".
                val said = CaptionLayout.isolatingNumbers(segment.text)
                // The question mark the screen showed, in words: whoever
                // reads "two pills at ten thirty" in a chat should know too.
                val unsure = marksUncertain && CaptionConfidence.isUncertain(segment, record.engine, record.modelVariant)
                val warning = if (unsure) tr("ייתכן שלא נשמעה נכון. ", "May not have been heard correctly. ") else ""
                // "Unknown speaker:" on every unrecognised line says nothing;
                // numbered voices ("Speaker 2") still tell turns apart.
                val name = segment.speakerName?.takeUnless { TranscriptSessionSummary.isUnknownSpeakerLabel(it) }
                // A Hebrew name before an English line set the whole line
                // right to left ("?how did you sleep :סבתא"): the line's own
                // direction mark goes first (SpeakerLine).
                val parts = SpeakerLine.parts(name, said)
                val line = "$star[$time] $warning${parts.name}${parts.text}"
                // Pasted into a chat, a line opening with an English word
                // would be laid out left to right and read out of order.
                if (parts.mark.isEmpty()) CaptionLayout.marked(line) else parts.mark + line
            }
            val date = formattedDate(record.startedAt, record.utcOffsetSeconds ?: utcOffsetAt(record.startedAt))
            val heading = namedHeading(record.title, date) ?: tr("שיחה מתאריך %1", "Conversation from %1", listOf(date))
            if (formatted.isEmpty()) return heading
            val transcript = formatted.joinToString("\n")
            val numbered = if (record.segments.size < NUMBERS_BLOCK_MINIMUM_LINES) {
                emptyList()
            } else {
                record.segments.zip(formatted)
                    .filter { (segment, _) ->
                        val said = segment.languageCode ?: record.languageCode
                        val comma = said?.let { NumberText.usesDecimalComma(UILanguage.match(it) ?: UILanguage.Hebrew) } ?: decimalComma
                        NumberEmphasis.hasListableNumber(segment.text, said ?: currentLanguageCode, comma)
                    }
                    .take(NUMBERS_BLOCK_LIMIT)
                    .map { it.second }
            }
            if (numbered.isEmpty()) return "$heading\n\n$transcript"
            return tr(
                "%1\n\nמספרים שנאמרו:\n%2\n\nהשיחה:\n%3",
                "%1\n\nNumbers mentioned:\n%2\n\nThe conversation:\n%3",
                listOf(heading, numbered.joinToString("\n"), transcript),
            )
        }

        /**
         * Every saved conversation as one text, to keep or move elsewhere:
         * a heading, then each conversation exactly as its own share text,
         * oldest first, with a rule between neighbours and none after the
         * last. Null when there is nothing to share.
         */
        fun exportAllText(
            records: List<TranscriptSessionRecord>,
            utcOffsetAt: (Double) -> Int,
            marksUncertain: Boolean,
            decimalComma: Boolean = false,
            currentLanguageCode: String = "he",
        ): String? {
            val out = StringBuilder()
            val written = exportAll(records.sortedBy { it.startedAt }.asSequence(), utcOffsetAt, marksUncertain, decimalComma, out, currentLanguageCode)
            return if (written) out.toString() else null
        }

        /**
         * [exportAllText] written conversation by conversation into [out]:
         * [records] must already be oldest first, and each one is taken from
         * the sequence only after the one before it was written, so a long
         * history never sits in memory at once. False when there was nothing
         * to write.
         */
        fun exportAll(
            records: Sequence<TranscriptSessionRecord?>,
            utcOffsetAt: (Double) -> Int,
            marksUncertain: Boolean,
            decimalComma: Boolean,
            out: Appendable,
            currentLanguageCode: String = "he",
        ): Boolean = exportAllCounting(records, utcOffsetAt, marksUncertain, decimalComma, out, currentLanguageCode).wroteAny

        /**
         * As [exportAll], and says how many entries of [records] were null,
         * a conversation that could not be read. When some were left out,
         * the text ends with a rule and the line [exportAllSkippedNotice]
         * gives, so the file of "everything" never looks complete when it
         * is not.
         */
        fun exportAllCounting(
            records: Sequence<TranscriptSessionRecord?>,
            utcOffsetAt: (Double) -> Int,
            marksUncertain: Boolean,
            decimalComma: Boolean,
            out: Appendable,
            currentLanguageCode: String = "he",
        ): ExportAllOutcome {
            var first = true
            var skipped = 0
            for (record in records) {
                if (record == null) {
                    skipped++
                    continue
                }
                out.append(if (first) "${tr("כל השיחות מתוך אוזן", "All conversations from Ozen")}\n\n" else EXPORT_ALL_RULE)
                first = false
                out.append(exportText(record, utcOffsetAt, marksUncertain, decimalComma, currentLanguageCode))
            }
            if (!first && skipped > 0) out.append(EXPORT_ALL_RULE).append(exportAllSkippedNotice(skipped, Localization.language))
            return ExportAllOutcome(!first, skipped)
        }

        private const val EXPORT_ALL_RULE = "\n\n──────────\n\n"

        /**
         * "2 conversations could not be read", or null when every
         * conversation was read. Written at the end of the file of
         * everything and shown in the app, so what was left out is never a
         * surprise.
         */
        fun exportAllSkippedNotice(count: Int, language: UILanguage = Localization.language): String? =
            when {
                count <= 0 -> null
                count == 1 -> tr("לא ניתן היה לקרוא שיחה אחת", "1 conversation could not be read", language)
                else -> tr("לא ניתן היה לקרוא %1 שיחות", "%1 conversations could not be read", listOf(count.toString()), language)
            }

        /** "Conversations from Ozen 2026-11-07.txt": the date is the phone's own at [now]. */
        fun exportAllFileName(now: Double, utcOffsetSeconds: Int): String {
            val date = CivilDate.fromDaysSinceEpoch(CivilDate.localDay(now, utcOffsetSeconds))
            val day = "${date.year}-${twoDigits(date.month)}-${twoDigits(date.day)}"
            return tr("שיחות מתוך אוזן %1", "Conversations from Ozen %1", listOf(day)) + ".txt"
        }

        /**
         * "Visit to the doctor 2023-11-14 22-13-20.txt": the title (or what
         * the file is), then the phone's own date and time, so two shares
         * never carry the same name. Characters a file system forbids become
         * "_", and a long title is cut before the time.
         */
        fun sharedFileName(kind: SharedKind, title: String?, at: Double, utcOffsetSeconds: Int): String {
            val fallback = if (kind == SharedKind.Starred) tr("שורות מסומנות מתוך אוזן", "Starred lines from Ozen") else tr("שיחה מתוך אוזן", "Conversation from Ozen")
            val clean = SharedFileName.clean(title.orEmpty(), SHARED_TITLE_BYTES)
            val local = Math.floor(at).toLong() + utcOffsetSeconds
            val date = CivilDate.fromDaysSinceEpoch(CivilDate.localDay(at, utcOffsetSeconds))
            val rest = Math.floorMod(local, 86_400L).toInt()
            val day = "${date.year}-${twoDigits(date.month)}-${twoDigits(date.day)}"
            val time = "${twoDigits(rest / 3_600)}-${twoDigits(rest / 60 % 60)}-${twoDigits(rest % 60)}"
            return "${clean.ifEmpty { fallback }} $day $time.txt"
        }

        private const val SHARED_TITLE_BYTES = 80

        /**
         * A long conversation shared as text opens with the lines that had a
         * time, an amount or a phone number in them (see `NumberEmphasis`), so
         * whoever reads it in a chat finds what the doctor said without
         * scrolling through an hour of talk. A short one is read whole anyway.
         */
        internal const val NUMBERS_BLOCK_MINIMUM_LINES = 20
        internal const val NUMBERS_BLOCK_LIMIT = 12

        /**
         * Starred lines as plain text for sharing: one block per
         * conversation, headed by its date, then each line with its time and
         * who said it. Dates are computed by hand for the same reason as the
         * clock times: identical output on the phone and in tests. With
         * [marksUncertain], a line the engine was unsure of says so.
         */
        fun exportStarredText(lines: List<StarredLine>, utcOffsetSeconds: Int = 0): String =
            exportStarredText(lines, utcOffsetAt = { utcOffsetSeconds })

        fun exportStarredText(lines: List<StarredLine>, utcOffsetAt: (Double) -> Int, marksUncertain: Boolean = false): String {
            val blocks = ArrayList<String>()
            var currentSession: UUID? = null
            var currentDate: String? = null
            var block = ArrayList<String>()
            for (line in lines) {
                val at = if (line.fromRecording) line.sessionStartedAt else line.segment.startTimestamp
                val offset = line.utcOffsetSeconds(at) ?: utcOffsetAt(at)
                val date = formattedDate(at, offset)
                if (line.sessionID != currentSession || date != currentDate) {
                    if (block.isNotEmpty()) blocks.add(block.joinToString("\n"))
                    // Two conversations on one day read apart by their names.
                    currentDate = date
                    block = arrayListOf(namedHeading(line.sessionTitle, date) ?: date)
                    currentSession = line.sessionID
                }
                val time = line.recordingPosition?.let(TranscriptFormats::clock)
                    ?: formattedClockTime(at, offset)
                val said = CaptionLayout.isolatingNumbers(line.segment.text)
                val warning = if (marksUncertain && line.isUncertain) tr("ייתכן שלא נשמעה נכון. ", "May not have been heard correctly. ") else ""
                val name = line.segment.speakerName?.takeUnless { TranscriptSessionSummary.isGenericLabel(it) }
                val parts = SpeakerLine.parts(name, said)
                val text = "[$time] $warning${parts.name}${parts.text}"
                // As in `exportText`: read in order when pasted into a chat.
                block.add(if (parts.mark.isEmpty()) CaptionLayout.marked(text) else parts.mark + text)
            }
            if (block.isNotEmpty()) blocks.add(block.joinToString("\n"))
            return blocks.joinToString("\n\n")
        }

        /**
         * "Name, date" for a named conversation, null otherwise. Like the lines
         * under it: "WhatsApp mehabank" pasted into a chat would be laid out
         * left to right, so a Hebrew name opening with a Latin word gets a
         * right-to-left mark; an all-English name stays as it is.
         */
        private fun namedHeading(title: String?, date: String): String? {
            if (title == null || title.isEmpty()) return null
            return CaptionLayout.marked(title) + ", $date"
        }

        /** Day.month.year of a timestamp in the given UTC offset. */
        private fun formattedDate(timestamp: Double, utcOffsetSeconds: Int): String {
            val date = CivilDate.fromDaysSinceEpoch(CivilDate.localDay(timestamp, utcOffsetSeconds))
            return "${twoDigits(date.day)}.${twoDigits(date.month)}.${date.year}"
        }

        /** "14:02:07": the clock time of [timestamp] at the given offset from UTC. */
        fun formattedClockTime(timestamp: Double, utcOffsetSeconds: Int): String {
            val totalSeconds = Math.floor(timestamp).toLong() + utcOffsetSeconds
            // Wrap into a single day of seconds so a session that (in theory)
            // started with a huge or negative timestamp still prints a valid
            // 24-hour clock reading instead of garbage.
            val secondsOfDay = (((totalSeconds % 86_400) + 86_400) % 86_400).toInt()
            val hours = secondsOfDay / 3_600
            val minutes = (secondsOfDay % 3_600) / 60
            val seconds = secondsOfDay % 60
            return "${twoDigits(hours)}:${twoDigits(minutes)}:${twoDigits(seconds)}"
        }

        private fun twoDigits(value: Int): String = if (value < 10) "0$value" else "$value"
    }
}

private class HistoryDecodeFailure : Exception()

private inline fun <T> lenientHistory(block: () -> T?): T? = try {
    block()
} catch (_: HistoryDecodeFailure) {
    null
} catch (_: kotlinx.serialization.SerializationException) {
    null
} catch (_: IllegalArgumentException) {
    null
}

private fun strictUtf8(data: ByteArray): String {
    // Almost every file is whole, and then this one copy is all that is made:
    // only a replacement character says to look again.
    val text = String(data, Charsets.UTF_8)
    if (text.indexOf('\uFFFD') < 0) return text
    val decoder = Charsets.UTF_8.newDecoder()
        .onMalformedInput(CodingErrorAction.REPORT)
        .onUnmappableCharacter(CodingErrorAction.REPORT)
    try {
        return decoder.decode(ByteBuffer.wrap(data)).toString()
    } catch (_: java.nio.charset.CharacterCodingException) {
        throw HistoryDecodeFailure()
    }
}

private fun parseHistoryBytes(data: ByteArray): JsonElement = parseHistoryJson(strictUtf8(data))

private fun parseHistoryJson(json: String): JsonElement = Json.parseToJsonElement(json)

private fun historyUuidText(id: UUID): String = id.toString().uppercase(Locale.ROOT)

/** Whole numbers are written without a fraction, as Foundation's encoder does. */
private fun historyNumber(value: Double): JsonPrimitive =
    if (value == Math.rint(value) && Math.abs(value) < 1e15) JsonPrimitive(value.toLong()) else JsonPrimitive(value)

private fun JsonElement.asHistoryObject(): JsonObject = this as? JsonObject ?: throw HistoryDecodeFailure()

private fun JsonElement.asHistoryArray(): JsonArray = this as? JsonArray ?: throw HistoryDecodeFailure()

private fun JsonObject.required(key: String): JsonElement = optional(key) ?: throw HistoryDecodeFailure()

private fun JsonObject.optional(key: String): JsonElement? = this[key]?.takeIf { it !is JsonNull }

private fun JsonElement.asHistoryString(): String {
    val primitive = this as? JsonPrimitive ?: throw HistoryDecodeFailure()
    if (!primitive.isString) throw HistoryDecodeFailure()
    return primitive.content
}

private fun JsonElement.asHistoryBoolean(): Boolean {
    val primitive = this as? JsonPrimitive ?: throw HistoryDecodeFailure()
    if (primitive.isString) throw HistoryDecodeFailure()
    return when (primitive.content) {
        "true" -> true
        "false" -> false
        else -> throw HistoryDecodeFailure()
    }
}

private val historyNumberPattern = Regex("-?(0|[1-9][0-9]*)(\\.[0-9]+)?([eE][+-]?[0-9]+)?")

private fun JsonElement.numberText(): String {
    val primitive = this as? JsonPrimitive ?: throw HistoryDecodeFailure()
    if (primitive.isString || !historyNumberPattern.matches(primitive.content)) throw HistoryDecodeFailure()
    return primitive.content
}

private fun JsonElement.asHistoryDouble(): Double {
    val value = numberText().toDouble()
    if (!value.isFinite()) throw HistoryDecodeFailure()
    return value
}

private fun JsonElement.asHistoryFloat(): Float {
    val value = numberText().toDouble().toFloat()
    if (!value.isFinite()) throw HistoryDecodeFailure()
    return value
}

private fun JsonElement.asHistoryInt(): Int {
    val text = numberText()
    text.toIntOrNull()?.let { return it }
    val value = text.toDouble()
    if (value != Math.rint(value) || value < Int.MIN_VALUE || value > Int.MAX_VALUE) throw HistoryDecodeFailure()
    return value.toInt()
}

private val historyUuidPattern = Regex("[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}")

private fun JsonElement.asHistoryUuid(): UUID {
    val text = asHistoryString()
    if (!historyUuidPattern.matches(text)) throw HistoryDecodeFailure()
    return UUID.fromString(text)
}

private fun JsonElement.asHistoryEngine(): TranscriptionEngineKind =
    TranscriptionEngineKind.fromRawValue(asHistoryString()) ?: throw HistoryDecodeFailure()

private fun historyGraphemes(text: String): List<String> {
    val iterator = BreakIterator.getCharacterInstance(Locale.ROOT)
    iterator.setText(text)
    val result = ArrayList<String>()
    var start = iterator.first()
    var end = iterator.next()
    while (end != BreakIterator.DONE) {
        result.add(text.substring(start, end))
        start = end
        end = iterator.next()
    }
    return result
}

private fun historyIsSpaceOrNewline(codePoint: Int): Boolean =
    when (Character.getType(codePoint).toByte()) {
        Character.SPACE_SEPARATOR, Character.LINE_SEPARATOR, Character.PARAGRAPH_SEPARATOR -> true
        else -> codePoint in 0x09..0x0D || codePoint == 0x85
    }

internal fun historyTrimmed(text: String): String {
    val scalars = text.codePoints().toArray()
    var from = 0
    var to = scalars.size
    while (from < to && historyIsSpaceOrNewline(scalars[from])) from++
    while (to > from && historyIsSpaceOrNewline(scalars[to - 1])) to--
    return String(scalars, from, to - from)
}

enum class SharedKind { Conversation, Starred }
