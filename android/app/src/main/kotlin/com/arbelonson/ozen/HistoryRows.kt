package com.arbelonson.ozen

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.arbelonson.ozen.core.CaptionConfidence
import com.arbelonson.ozen.core.CaptionLayout
import com.arbelonson.ozen.core.ClockFormat
import com.arbelonson.ozen.core.ConversationStats
import com.arbelonson.ozen.core.HistoryDays
import com.arbelonson.ozen.core.HistoryRetention
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.NumberEmphasis
import com.arbelonson.ozen.core.PhoneNumbers
import com.arbelonson.ozen.core.SavedLineSpeech
import com.arbelonson.ozen.core.SavedSegment
import com.arbelonson.ozen.core.SpeakerColorSlots
import com.arbelonson.ozen.core.StarredLine
import com.arbelonson.ozen.core.TimeArticle
import com.arbelonson.ozen.core.TranscriptFormats
import com.arbelonson.ozen.core.TranscriptHistoryStore
import com.arbelonson.ozen.core.TranscriptSessionRecord
import com.arbelonson.ozen.core.TranscriptSessionSummary
import com.arbelonson.ozen.core.tr
import java.time.Instant
import java.time.ZoneId
import java.time.ZoneOffset
import java.time.format.FormatStyle
import java.util.UUID
import java.util.concurrent.atomic.AtomicReferenceArray
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.isActive
import kotlinx.coroutines.withContext

data class ConversationRow(
    val id: UUID,
    val title: String?,
    val time: String,
    val duration: String?,
    val speakers: String?,
    val preview: String,
    val previewLanguage: String,
    val previewRightToLeft: Boolean,
    val lines: String,
    val starred: Int = 0,
    val starredSpoken: String? = null,
) {
    companion object {
        fun of(
            summary: TranscriptSessionSummary,
            zone: ZoneId = ZoneId.systemDefault(),
            languageCode: String,
            anniversaryAsOf: Double? = null,
        ) = ConversationRow(
            id = summary.id,
            // A title hit can be the preview itself. Compare before adding direction marks.
            title = summary.title?.takeUnless { it == summary.preview },
            time = if (anniversaryAsOf == null) {
                clockTime(summary.startedAt, ownZone(summary.utcOffsetSeconds, zone))
            } else {
                conversationHeading(summary.startedAt, anniversaryAsOf, zone, summary.utcOffsetSeconds)
            },
            duration = summary.durationSeconds?.let { ConversationStats.minutesText(it) },
            speakers = summary.speakerNames.takeIf { it.isNotEmpty() }?.let { names ->
                names.take(3).joinToString(", ") + if (names.size > 3) tr(" ועוד", " and more") else ""
            },
            preview = if (summary.preview.isBlank()) "" else CaptionLayout.directed(summary.preview, summary.languageCode(languageCode)),
            previewLanguage = summary.languageCode(languageCode),
            previewRightToLeft = CaptionLayout.readsRightToLeft(summary.preview, summary.languageCode(languageCode)),
            lines = ConversationStats.linesText(summary.segmentCount),
            starred = summary.starredCount,
            starredSpoken = summary.starredCount.takeIf { it > 0 }?.let {
                ConversationStats.linesText(it, adjective = "מסומנת" to "מסומנות", englishAdjective = "starred")
            },
        )
    }
}

data class SavedLine(
    val id: UUID,
    val time: String?,
    val speaker: String?,
    val text: String,
    val spoken: String,
    val starred: Boolean = false,
    val unsure: Boolean = false,
    val copied: String = text,
    val phones: List<PhoneNumbers.Match> = emptyList(),
    /** Each of [phones] as a screen reader says it, worked out on the line as written (see `PhoneNumbers.spokenForm`). */
    val phonesSpoken: List<String> = emptyList(),
    /** Laid out from the right, as `CaptionLayout.readsRightToLeft` says for its words. */
    val rightToLeft: Boolean = true,
    /** The voice it was heard in, which with the name picks the speaker's colour. */
    val cluster: Int? = null,
    /** Its speaker's colour among the conversation's people (see `SpeakerColorSlots`); null keeps the name's own. */
    val slot: Int? = null,
    /** The language the line is shown in, which its numbers are picked out by: its conversation's, not the setting's. */
    val languageCode: String = "he",
    /** The words as said, without drawing marks: what [spoken] ends with, to say in its own language. */
    val words: String = text,
) {
    companion object {
        /**
         * [markUncertain]: the caption screen's question mark, kept on saved lines as on the iPhone.
         *
         * Each line is prepared when it is first asked for, and kept: an hour's
         * lecture has a thousand lines and the screen shows a handful, and
         * preparing them all first kept the person waiting to read any. Find a
         * line by its place in [record]'s segments, which is the same here,
         * not by searching this list, which would prepare every line before it.
         */
        fun of(
            record: TranscriptSessionRecord,
            zone: ZoneId = ZoneId.systemDefault(),
            markUncertain: Boolean = false,
            languageCode: String,
            slots: SpeakerColorSlots = slotsOf(record.segments),
        ): List<SavedLine> {
            val here = ownZone(record.utcOffsetSeconds, zone, record.timeZoneId)
            val timed = CaptionLayout.timeMarkedLineIDs(record.segments)
            return LinesPreparedWhenShown(record.segments) { index, segment ->
                val previous = record.segments.getOrNull(index - 1)
                val language = record.languageCode(segment, languageCode)
                val offset = segment.startTimestamp - record.startedAt
                val time = if (segment.id !in timed) null
                else if (record.fromRecording) TranscriptFormats.clock(offset)
                else clockTime(segment.startTimestamp, here)
                val spokenTime = if (time != null && record.fromRecording) ConversationStats.spokenDuration(offset) else time
                val unsure = markUncertain && CaptionConfidence.isUncertain(segment, record.engine, record.modelVariant)
                val phones = PhoneNumbers.matches(segment.text)
                SavedLine(
                    id = segment.id,
                    time = time,
                    speaker = segment.speakerName.takeIf { CaptionLayout.showsSpeakerLabel(segment, previous) },
                    text = CaptionLayout.displayText(segment.text, language),
                    spoken = SavedLineSpeech.label(segment, spokenTime, uncertain = unsure),
                    starred = segment.isStarred,
                    unsure = unsure,
                    copied = CaptionLayout.copiedText(segment.text),
                    phones = phones,
                    phonesSpoken = phones.map { PhoneNumbers.spokenForm(it, segment.text) },
                    rightToLeft = CaptionLayout.readsRightToLeft(segment.text, language),
                    cluster = segment.speakerClusterID,
                    slot = slots.slot(segment.speakerClusterID, segment.speakerName),
                    languageCode = language,
                    words = segment.text,
                )
            }
        }

        /**
         * Prepares every line of [lines] not yet asked for, in order, while
         * [keepGoing] says so: run off the main thread, so scrolling finds its
         * lines ready.
         */
        fun prepareAhead(lines: List<SavedLine>, keepGoing: () -> Boolean) {
            for (index in lines.indices) {
                if (!keepGoing()) return
                lines[index]
            }
        }

        /** The people of a conversation or a starred group, as the iPhone hands out their colours. */
        fun slotsOf(segments: List<SavedSegment>): SpeakerColorSlots = SpeakerColorSlots.of(segments.map { it.speakerClusterID to it.speakerName })

        /**
         * A line on the starred list, as on the iPhone: always with its time,
         * a "Speaker 2" left out, and not read as starred, which the list
         * already says.
         */
        fun of(
            line: StarredLine,
            zone: ZoneId = ZoneId.systemDefault(),
            markUncertain: Boolean = false,
            languageCode: String,
            slots: SpeakerColorSlots? = null,
        ): SavedLine {
            val segment = line.segment
            val language = line.languageCode(languageCode)
            val time = line.recordingPosition?.let(TranscriptFormats::clock)
                ?: clockTime(segment.startTimestamp, ownZone(line.utcOffsetSeconds, zone, line.timeZoneId))
            val spokenTime = line.recordingPosition?.let { ConversationStats.spokenDuration(it) } ?: time
            val speaker = segment.speakerName?.takeUnless { it.isBlank() || TranscriptSessionSummary.isGenericLabel(it) }
            val unsure = markUncertain && line.isUncertain
            return SavedLine(
                id = segment.id,
                time = time,
                speaker = speaker,
                text = CaptionLayout.displayText(segment.text, language),
                spoken = SavedLineSpeech.label(segment.copy(speakerName = speaker, isStarred = false), spokenTime, uncertain = unsure),
                starred = true,
                unsure = unsure,
                copied = CaptionLayout.copiedText(segment.text),
                rightToLeft = CaptionLayout.readsRightToLeft(segment.text, language),
                cluster = segment.speakerClusterID,
                slot = slots?.slot(segment.speakerClusterID, segment.speakerName),
                languageCode = language,
                words = segment.text,
            )
        }
    }
}

/** A conversation's lines, each prepared when first asked for and then kept; safe to read from two threads at once. */
internal class LinesPreparedWhenShown(
    private val segments: List<SavedSegment>,
    private val prepare: (Int, SavedSegment) -> SavedLine,
) : AbstractList<SavedLine>() {
    private val prepared = AtomicReferenceArray<SavedLine>(segments.size)

    override val size: Int get() = segments.size

    val preparedCount: Int get() = (0 until prepared.length()).count { prepared.get(it) != null }

    override fun get(index: Int): SavedLine {
        prepared.get(index)?.let { return it }
        val line = prepare(index, segments[index])
        return if (prepared.compareAndSet(index, null, line)) line else prepared.get(index)
    }
}

/**
 * Reads a conversation that is already on screen again, off the main thread,
 * and hands it back only once every one of its [lines] is prepared: swapped
 * in with none, the lines in view were prepared again on the main thread, and
 * the one still being captioned is read again every twenty seconds, so on a
 * slow phone its later lines might never be ready.
 */
internal suspend fun <T : Any> readWithLinesPrepared(lines: (T) -> List<SavedLine>, read: () -> T?): T? =
    withContext(Dispatchers.IO) { read()?.also { SavedLine.prepareAhead(lines(it)) { isActive } } }

/** The zone a conversation's times are read in: the one it happened in, or the phone's when it was saved without one. */
fun ownZone(utcOffsetSeconds: Int?, phone: ZoneId = ZoneId.systemDefault(), timeZoneId: String? = null): ZoneId =
    timeZoneId?.let { runCatching { ZoneId.of(it) }.getOrNull() }
        ?: utcOffsetSeconds?.let { ZoneOffset.ofTotalSeconds(it) }
        ?: phone

fun clockTime(at: Double, zone: ZoneId = ZoneId.systemDefault()): String =
    ClockFormat.formatter(null, FormatStyle.SHORT, Localization.locale)
        .format(Instant.ofEpochMilli((at * 1_000).toLong()).atZone(zone))

/** A conversation's day and the time it started, over its lines and over each group of starred lines, as on the iPhone. */
fun conversationHeading(startedAt: Double, now: Double, zone: ZoneId = ZoneId.systemDefault(), utcOffsetSeconds: Int? = null): String {
    val offset = { at: Double -> zone.rules.getOffset(Instant.ofEpochMilli((at * 1_000).toLong())).totalSeconds }
    val time = clockTime(startedAt, ownZone(utcOffsetSeconds, zone))
    return TimeArticle.agreeing(tr("%1 בשעה %2", "%1 at %2", listOf(HistoryDays.title(startedAt, utcOffsetSeconds, now, offset), time)), time)
}

/** The time above talk that picked up after a break, as on the iPhone: with the day when the words before it were on another day. */
fun resumedTime(gap: QuietGap, zone: ZoneId = ZoneId.systemDefault()): String {
    val resumed = Instant.ofEpochMilli((gap.resumedAt * 1_000).toLong()).atZone(zone)
    val before = Instant.ofEpochMilli((gap.lastWordsAt * 1_000).toLong()).atZone(zone)
    if (resumed.toLocalDate() == before.toLocalDate()) return clockTime(gap.resumedAt, zone)
    return ClockFormat.formatter(FormatStyle.MEDIUM, FormatStyle.SHORT, Localization.locale).format(resumed)
}

object HistoryTexts {
    fun savingFooter(saving: Boolean, size: String, retention: HistoryRetention): String {
        val base = if (saving) {
            tr("השיחות נשמרות בטלפון הזה (%1). אפשר למחוק אותן בכל רגע.", "Conversations are saved on this phone (%1). They can be deleted anytime.", listOf(size))
        } else {
            tr(
                "שיחות חדשות לא נשמרות. השיחות שכבר נשמרו נשארות בטלפון הזה (%1). אפשר למחוק אותן בכל רגע.",
                "New conversations are not being saved. Those saved before stay on this phone (%1). They can be deleted anytime.",
                listOf(size),
            )
        }
        if (retention == HistoryRetention.Forever) return base
        return base + tr(" שיחות עם שורה מסומנת או עם שם נשמרות תמיד.", " Conversations with a starred line or a name are always kept.") + " " + clipsExpireNote()
    }

    /** Follows the promise to keep starred and named conversations. */
    fun clipsExpireNote(): String = tr(
        "קטעי קול שנשמרו בסימון בעיה נמחקים אחרי הזמן הזה, גם בשיחות האלה.",
        "Sound clips from marked problems are deleted after this time, even in those conversations.",
    )

    fun expiryWarning(count: Int): String = when (count) {
        1 -> tr("שיחה ישנה אחת תימחק עכשיו", "1 old conversation will be deleted now")
        2 -> tr("שתי שיחות ישנות יימחקו עכשיו", "2 old conversations will be deleted now")
        else -> ConversationStats.oldConversationsDeletedText(count)
    }

    fun separateClipsNote(): String = tr(
        "גם קטעי קול ושורות כתוביות שנשמרו בסימון בעיה בשיחה הזו יימחקו. קטעי קול שנשמרו בגרסאות קודמות יישארו. אפשר למחוק אותם דרך הגדרות ← אבחון.",
        "This also deletes sound clips and caption lines from problems marked in this conversation. Sound clips saved by earlier versions stay. You can delete them in Settings → Diagnostics.",
    )

    /** Said before Delete all: it takes the conversations the footer promises to keep, and can't be undone. */
    fun deleteAllMessage(unreadable: Int = 0): String {
        val message = tr(
            "כל השיחות השמורות יימחקו, גם אלה עם שורה מסומנת או עם שם, וגם השיחה הנוכחית. גם קטעי קול ושורות כתוביות שנשמרו בסימון בעיה יימחקו. אי אפשר לבטל את זה.",
            "This deletes every saved conversation, including those with a starred line or a name, and the current one. It also deletes sound clips and caption lines from marked problems. This can’t be undone.",
        )
        if (unreadable <= 0) return message
        return tr("גם שיחות שלא ניתן לקרוא יימחקו, כולל שיחות שנשמרו בגרסה חדשה יותר.", "Unreadable conversations will be deleted, even those saved by a newer version.") + "\n\n" + message
    }

    /**
     * Said before clearing the captions: where the lines go, or that they
     * are lost, with History off or saving to it failing. Without a word
     * when saving worked, some didn't clear mid-lesson for fear of losing
     * what was said, and others thought it gone for good.
     */
    fun clearWarning(saving: Boolean, failing: Boolean): String = when {
        !saving -> tr("שמירת שיחות כבויה, ולכן הן לא יישמרו.", "History is off, so they won’t be saved.")
        failing -> tr("השמירה בהיסטוריה לא עובדת כרגע, ולכן הן לא יישמרו.", "Saving to History isn’t working right now, so they won’t be saved.")
        else -> tr("הן נשארות שמורות בהיסטוריה.", "They stay saved in History.")
    }

    /**
     * The clear question as asked: its words, and whether they promised
     * the lines a place in History, which the clear then keeps to even if
     * a save failed between the question and Delete.
     */
    fun clearQuestion(saving: Boolean, failing: Boolean) = ClearQuestion(clearWarning(saving, failing), saving && !failing)

    fun emptyMessage(query: String, saving: Boolean, speakerFilter: String? = null): String = when {
        query.isNotBlank() -> tr("לא נמצא כלום עבור ״%1״.", "Nothing found for “%1”.", listOf(query.trim()))
        speakerFilter != null -> tr("אין שיחות עם %1.", "No conversations with %1.", listOf(speakerFilter))
        saving -> tr("עדיין אין שיחות שמורות.", "No saved conversations yet.")
        else -> tr("שמירת שיחות כבויה.", "Saving conversations is off.")
    }

    fun name(retention: HistoryRetention): String = when (retention) {
        HistoryRetention.Forever -> tr("אף פעם", "Never")
        HistoryRetention.Year -> tr("אחרי שנה", "After a year")
        HistoryRetention.ThreeMonths -> tr("אחרי 3 חודשים", "After 3 months")
        HistoryRetention.Month -> tr("אחרי חודש", "After a month")
        HistoryRetention.Week -> tr("אחרי שבוע", "After a week")
    }
}

object SearchMatches {
    fun step(current: Int?, count: Int, backwards: Boolean): Int {
        require(count > 0)
        if (current == null || current !in 0 until count) return if (backwards) count - 1 else 0
        return if (backwards) {
            if (current == 0) count - 1 else current - 1
        } else {
            if (current == count - 1) 0 else current + 1
        }
    }

    fun nextTitle(current: Int, count: Int): String =
        tr("התוצאה הבאה (%1 מתוך %2)", "Next match (%1 of %2)", listOf("${current + 1}", "$count"))

    fun position(index: Int, old: List<UUID>, new: List<UUID>): Int? =
        old.getOrNull(index)?.let { new.indexOf(it) }?.takeIf { it >= 0 }

    /** With no search the same button steps through the starred lines, from the first. */
    fun starredTitle(current: Int, count: Int, jumped: Boolean): String = if (jumped) {
        tr("השורה המסומנת הבאה (%1 מתוך %2)", "Next starred (%1 of %2)", listOf("${current + 1}", "$count"))
    } else {
        tr("לשורות המסומנות (%1)", "To starred lines (%1)", listOf("$count"))
    }
}

/**
 * "What time was the appointment again?": the lines of a saved conversation
 * with a time, an amount or a phone number in them, gathered at its top as
 * on the iPhone, the first twelve listed and the rest counted.
 */
class NumbersMentioned(val listed: List<SavedSegment>, val moreText: String?) {
    companion object {
        const val LISTED = 12

        fun of(record: TranscriptSessionRecord, languageCode: String): NumbersMentioned {
            val numbered = record.segments.filter {
                val said = record.languageCode(it, languageCode)
                NumberEmphasis.hasListableNumber(it.text, said, usesDecimalComma(said))
            }
            val more = numbered.size - LISTED
            return NumbersMentioned(
                listed = numbered.take(LISTED),
                moreText = if (more > 0) {
                    tr("ועוד %1 עם מספרים בהמשך השיחה", "Plus %1 with numbers later in the conversation", listOf(ConversationStats.linesText(more)))
                } else {
                    null
                },
            )
        }
    }
}

/**
 * The summary and the numbers over a saved conversation's lines. Every line
 * is read for them, so the lines are shown first and these fill in: on a
 * slow phone a lecture's lines waited seconds behind them.
 */
internal class ConversationExtras(val stats: ConversationStats?, val numbers: NumbersMentioned?) {
    /** How many rows they add above the lines. */
    val rows: Int get() = listOfNotNull(stats, numbers).size

    companion object {
        fun of(record: TranscriptSessionRecord, query: String, languageCode: String) = ConversationExtras(
            stats = ConversationStats.compute(record).takeIf { it.totalWords > 0 },
            numbers = if (query.isBlank()) NumbersMentioned.of(record, languageCode).takeIf { it.listed.isNotEmpty() } else null,
        )
    }
}

/** A conversation as its screen shows it: [extras] is null until the summary and the numbers are worked out. */
internal class OpenConversation(
    val record: TranscriptSessionRecord?,
    val lines: List<SavedLine>,
    matches: List<UUID>,
    val starred: List<UUID>,
    /** Who gets which colour, the same for the lines and the summary's bars. */
    val slots: SpeakerColorSlots,
    extras: ConversationExtras? = null,
    matchesAreAll: Boolean = true,
) {
    var extras: ConversationExtras? by mutableStateOf(extras)

    /** Every line a search found; until [findAllMatches] has run on a reading that began with only the first, just that one. */
    var matches: List<UUID> by mutableStateOf(matches)
        private set

    var matchesAreAll: Boolean by mutableStateOf(matchesAreAll)
        private set

    fun findAllMatches(all: List<UUID>) {
        matches = all
        matchesAreAll = true
    }

    /** Where a line is among [lines], found without preparing any of them. */
    fun indexOfLine(id: UUID?): Int = record?.segments?.indexOfFirst { it.id == id } ?: -1

    /**
     * The rows before the first line, which a jump is aimed past: the name,
     * the summary and the numbers once they are in, the date, and the note
     * that the conversation was cut short.
     */
    val headerItems: Int
        get() = (if (record?.title != null) 1 else 0) + (extras?.rows ?: 0) + 1 + (if (record?.cutShort == true) 1 else 0)

    companion object {
        fun of(
            record: TranscriptSessionRecord?,
            query: String,
            marksUncertain: Boolean,
            languageCode: String,
            withExtras: Boolean,
            slots: SpeakerColorSlots = SavedLine.slotsOf(record?.segments.orEmpty()),
        ): OpenConversation {
            val searching = record != null && query.isNotBlank()
            val firstMatch = if (searching && !withExtras) TranscriptHistoryStore.firstMatchingSegmentID(record, query) else null
            return OpenConversation(
                record = record,
                lines = record?.let { SavedLine.of(it, markUncertain = marksUncertain, languageCode = languageCode, slots = slots) } ?: emptyList(),
                matches = when {
                    !searching -> emptyList()
                    withExtras -> TranscriptHistoryStore.matchingSegmentIDs(record, query)
                    else -> listOfNotNull(firstMatch)
                },
                starred = record?.takeIf { query.isBlank() }?.segments?.filter { it.isStarred }?.map { it.id } ?: emptyList(),
                slots = slots,
                extras = record?.takeIf { withExtras }?.let { ConversationExtras.of(it, query, languageCode) },
                matchesAreAll = withExtras || !searching || firstMatch == null,
            )
        }
    }
}

/** A row on screen: its key, where it is in the list, how far below the list's top it starts, and how tall it is. */
internal data class RowOnScreen(val key: Any, val index: Int, val offset: Int, val height: Int = 0)

/** Where to put the list: the row at its top, and how far past that row's start. */
internal data class ListPlace(val index: Int, val offset: Int)

/**
 * Where the list must be put as [added] rows go in under the name and above
 * the date, or null where it keeps its place by itself, which a list does for
 * the row at its top. [untouched] since it opened, it shows them at its top,
 * however late they are: the person is there, and they matter. Otherwise
 * nothing being read moves: with the name at the top, the rows below it would
 * be pushed down, so the first of those is held where it is instead. With the
 * screen reader on the name ([focused]), the name is held, as scrolling it
 * away would take the screen reader's place with it. [nameGone] when the
 * same reading took the name away, so the rows below it are one higher.
 */
internal fun placeForExtras(added: Int, untouched: Boolean, focused: Any?, visible: List<RowOnScreen>, nameGone: Boolean = false): ListPlace? {
    if (added == 0) return null
    if (untouched) return ListPlace(0, 0)
    if (focused == "name" || visible.firstOrNull()?.key != "name") return null
    val below = visible.getOrNull(1) ?: return null
    return ListPlace(below.index + added - (if (nameGone) 1 else 0), -below.offset)
}

data class ClearQuestion(val text: String, val keepsHistory: Boolean)

/**
 * What Delete in the question before clearing the captions can do once the
 * question has closed: its answer says at once whether to ask again, but a
 * save it promised is refused only after the phone has written it, and the
 * question is then asked again through [askAgain].
 */
fun interface ClearAgain {
    fun askAgain()
}
