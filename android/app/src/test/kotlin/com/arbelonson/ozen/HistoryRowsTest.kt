package com.arbelonson.ozen

import com.arbelonson.ozen.core.CaptionLayout
import com.arbelonson.ozen.core.ConversationStats
import com.arbelonson.ozen.core.HistoryRereads
import com.arbelonson.ozen.core.HistoryRetention
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.SavedSegment
import com.arbelonson.ozen.core.SpeakerColorSlots
import com.arbelonson.ozen.core.StarredLine
import com.arbelonson.ozen.core.TranscriptHistoryStore
import com.arbelonson.ozen.core.TranscriptSessionRecord
import com.arbelonson.ozen.core.TranscriptSessionSummary
import com.arbelonson.ozen.core.TranscriptionEngineKind
import com.arbelonson.ozen.core.UILanguage
import java.time.ZoneId
import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotEquals
import kotlin.test.assertNull
import kotlin.test.assertSame
import kotlin.test.assertTrue
import kotlinx.coroutines.runBlocking

class HistoryRowsTest {
    private val jerusalem = ZoneId.of("Asia/Jerusalem")
    private val morning = 1_800_000_000.0

    private fun summary(names: List<String> = emptyList(), title: String? = null, starred: Int = 0) = TranscriptSessionSummary(
        id = UUID.randomUUID(),
        startedAt = morning,
        endedAt = morning + 25 * 60,
        segmentCount = 12,
        preview = "Good morning",
        engine = TranscriptionEngineKind.WhisperKit,
        speakerNames = names,
        title = title,
        starredCount = starred,
    )

    private fun line(text: String, at: Double, speaker: String? = null) =
        SavedSegment(UUID.randomUUID(), text, speaker, null, at, true)

    @Test
    fun `a conversation row shows its start in the phone's time zone, how long it ran, and how many lines`() = Localization.withLanguage(UILanguage.English) {
        val row = ConversationRow.of(summary(), jerusalem, languageCode = "he")
        assertTrue(row.time.contains("10:00"), row.time)
        assertEquals("25 minutes", row.duration)
        assertEquals("12 lines", row.lines)
        assertEquals("Good morning", row.preview)
        assertNull(row.title)
        assertNull(row.speakers)
    }

    @Test
    fun `history previews keep the matched language and the reading side of the actual words`() {
        val saved = summary().copy(languageCode = "he", preview = "בשעה 10:30")
        val hebrew = ConversationRow.of(saved, jerusalem, languageCode = "en")
        assertEquals("he", hebrew.previewLanguage)
        assertTrue(hebrew.previewRightToLeft)
        val english = ConversationRow.of(saved.copy(preview = "Good morning"), jerusalem, languageCode = "he")
        assertFalse(english.previewRightToLeft)
        val earlier = ConversationRow.of(summary().copy(preview = "10:30"), jerusalem, languageCode = "he")
        assertTrue(earlier.previewRightToLeft)
    }

    @Test
    fun `a row shows how many of its lines are starred, said in words to a screen reader, and nothing when none are`() = Localization.withLanguage(UILanguage.English) {
        val starred = ConversationRow.of(summary(starred = 2), jerusalem, languageCode = "he")
        assertEquals(2, starred.starred)
        assertEquals("2 starred lines", starred.starredSpoken)
        val none = ConversationRow.of(summary(), jerusalem, languageCode = "he")
        assertEquals(0, none.starred)
        assertNull(none.starredSpoken)
    }

    @Test
    fun `up to three names are listed, then and more`() = Localization.withLanguage(UILanguage.English) {
        assertEquals("Dana, Yossi", ConversationRow.of(summary(listOf("Dana", "Yossi")), jerusalem, languageCode = "he").speakers)
        assertEquals(
            "Dana, Yossi, Ronit and more",
            ConversationRow.of(summary(listOf("Dana", "Yossi", "Ronit", "Avi")), jerusalem, languageCode = "he").speakers,
        )
    }

    @Test
    fun `the saving footer says where conversations are kept, without the iPhone's backups`() = Localization.withLanguage(UILanguage.English) {
        assertEquals(
            "Conversations are saved on this phone (2 MB). They can be deleted anytime.",
            HistoryTexts.savingFooter(saving = true, size = "2 MB", retention = HistoryRetention.Forever),
        )
        assertEquals(
            "New conversations are not being saved. Those saved before stay on this phone (2 MB). They can be deleted anytime." +
                " Conversations with a starred line or a name are always kept." +
                " Sound clips from marked problems are deleted after this time, even in those conversations.",
            HistoryTexts.savingFooter(saving = false, size = "2 MB", retention = HistoryRetention.Week),
        )
    }

    @Test
    fun `delete all warns that starred and named conversations and the current one go too, for good`() {
        Localization.withLanguage(UILanguage.English) {
            assertEquals(
                "This deletes every saved conversation, including those with a starred line or a name, and the current one. It also deletes sound clips and caption lines from marked problems. This can’t be undone.",
                HistoryTexts.deleteAllMessage(),
            )
        }
        Localization.withLanguage(UILanguage.Hebrew) {
            assertTrue(HistoryTexts.separateClipsNote().contains("הגדרות ← אבחון"))
            val message = HistoryTexts.deleteAllMessage()
            assertTrue(message.contains("קטעי קול ושורות כתוביות"))
            assertTrue(message.contains("שורה מסומנת או עם שם") && message.contains("השיחה הנוכחית") && message.contains("אי אפשר לבטל"))
        }
    }

    @Test
    fun `a shorter keeping time says how many old conversations go now`() = Localization.withLanguage(UILanguage.English) {
        assertEquals("1 old conversation will be deleted now", HistoryTexts.expiryWarning(1))
        assertEquals("2 old conversations will be deleted now", HistoryTexts.expiryWarning(2))
        assertEquals("5 old conversations will be deleted now", HistoryTexts.expiryWarning(5))
        assertEquals(
            listOf("Never", "After a year", "After 3 months", "After a month", "After a week"),
            HistoryRetention.entries.map(HistoryTexts::name),
        )
    }

    @Test
    fun `an empty list says whether nothing matched the search, nothing is saved yet, or saving is off`() = Localization.withLanguage(UILanguage.English) {
        assertEquals("Nothing found for “dentist”.", HistoryTexts.emptyMessage(query = "dentist", saving = true))
        assertEquals("No saved conversations yet.", HistoryTexts.emptyMessage(query = "  ", saving = true))
        assertEquals("Saving conversations is off.", HistoryTexts.emptyMessage(query = "", saving = false))
    }

    @Test
    fun `an empty list under a chosen name says nobody by that name was found, unless a search said nothing matched first`() = Localization.withLanguage(UILanguage.English) {
        assertEquals("No conversations with Grandma.", HistoryTexts.emptyMessage(query = "", saving = true, speakerFilter = "Grandma"))
        assertEquals("No conversations with Grandma.", HistoryTexts.emptyMessage(query = " ", saving = false, speakerFilter = "Grandma"))
        assertEquals("Nothing found for “dentist”.", HistoryTexts.emptyMessage(query = "dentist", saving = true, speakerFilter = "Grandma"))
        assertEquals("No saved conversations yet.", HistoryTexts.emptyMessage(query = "", saving = true, speakerFilter = null))
    }

    @Test
    fun `clearing the captions says they stay in History, or that they will not be saved while History is off or saving is failing`() = Localization.withLanguage(UILanguage.English) {
        assertEquals("History is off, so they won’t be saved.", HistoryTexts.clearWarning(saving = false, failing = false))
        assertEquals("History is off, so they won’t be saved.", HistoryTexts.clearWarning(saving = false, failing = true))
        assertEquals("Saving to History isn’t working right now, so they won’t be saved.", HistoryTexts.clearWarning(saving = true, failing = true))
        assertEquals("They stay saved in History.", HistoryTexts.clearWarning(saving = true, failing = false))
        assertEquals(ClearQuestion("They stay saved in History.", keepsHistory = true), HistoryTexts.clearQuestion(saving = true, failing = false))
        assertFalse(HistoryTexts.clearQuestion(saving = true, failing = true).keepsHistory)
        assertFalse(HistoryTexts.clearQuestion(saving = false, failing = false).keepsHistory)
    }

    @Test
    fun `the next match says which of how many, and keeps its place when the conversation grows`() = Localization.withLanguage(UILanguage.English) {
        assertEquals("Next match (2 of 5)", SearchMatches.nextTitle(current = 1, count = 5))
        val first = UUID.randomUUID()
        val second = UUID.randomUUID()
        assertEquals(2, SearchMatches.position(1, old = listOf(first, second), new = listOf(UUID.randomUUID(), first, second)))
        assertNull(SearchMatches.position(1, old = listOf(first, second), new = listOf(first)))
    }

    @Test
    fun `stepping back reaches the previous line or wraps to the last, even before the first jump`() {
        assertEquals(2, SearchMatches.step(null, 3, backwards = true))
        assertEquals(0, SearchMatches.step(null, 3, backwards = false))
        assertEquals(2, SearchMatches.step(0, 3, backwards = true))
        assertEquals(0, SearchMatches.step(2, 3, backwards = false))
        assertEquals(1, SearchMatches.step(2, 3, backwards = true))
        assertEquals(2, SearchMatches.step(1, 3, backwards = false))
        assertEquals(0, SearchMatches.step(2, 1, backwards = true))
        assertEquals(0, SearchMatches.step(2, 1, backwards = false))
    }

    @Test
    fun `with no search the button leads to the starred lines, then says which of how many`() = Localization.withLanguage(UILanguage.English) {
        assertEquals("To starred lines (3)", SearchMatches.starredTitle(current = 0, count = 3, jumped = false))
        assertEquals("Next starred (1 of 3)", SearchMatches.starredTitle(current = 0, count = 3, jumped = true))
        assertEquals("Next starred (3 of 3)", SearchMatches.starredTitle(current = 2, count = 3, jumped = true))
    }

    @Test
    fun `numbers mentioned lists the first twelve lines with a time, an amount or a phone number, and counts the rest`() = Localization.withLanguage(UILanguage.English) {
        val numbered = (1..14).map { line("Take $it pills at 8:00", at = morning + it) }
        val record = TranscriptSessionRecord(
            startedAt = morning, endedAt = null, engine = TranscriptionEngineKind.WhisperKit, modelVariant = null, inputName = null,
            segments = listOf(line("Good morning", at = morning)) + numbered + line("See you then", at = morning + 20),
        )
        val mentioned = NumbersMentioned.of(record, "he")
        assertEquals(numbered.take(12).map { it.id }, mentioned.listed.map { it.id })
        assertEquals("Plus 2 lines with numbers later in the conversation", mentioned.moreText)
    }

    @Test
    fun `a conversation without numbers lists none and says nothing more`() {
        val record = TranscriptSessionRecord(
            startedAt = morning, endedAt = null, engine = TranscriptionEngineKind.WhisperKit, modelVariant = null, inputName = null,
            segments = listOf(line("Good morning", at = morning), line("See you then", at = morning + 20)),
        )
        val mentioned = NumbersMentioned.of(record, "he")
        assertTrue(mentioned.listed.isEmpty())
        assertNull(mentioned.moreText)
    }

    @Test
    fun `a line heard in another language is laid out, read and listed in its own`() {
        val saved = TranscriptSessionRecord(
            startedAt = morning, endedAt = null, engine = TranscriptionEngineKind.WhisperKit, modelVariant = null, inputName = null,
            segments = listOf(line("בוקר טוב", at = morning), line("10:30", at = morning + 10), line("Take three pills", at = morning + 20)),
            languageCode = "he",
        ).toJson()
        val record = TranscriptSessionRecord.fromJson(
            saved.replace("\"text\":\"10:30\"", "\"text\":\"10:30\",\"languageCode\":\"en\"")
                .replace("\"text\":\"Take three pills\"", "\"text\":\"Take three pills\",\"languageCode\":\"en\""),
        )
        val lines = SavedLine.of(record, jerusalem, languageCode = "he")
        assertEquals(listOf("he", "en", "en"), lines.map { it.languageCode })
        assertEquals(listOf(true, false, false), lines.map { it.rightToLeft })
        assertTrue(NumbersMentioned.of(record, "he").listed.any { it.text == "Take three pills" })
    }

    @Test
    fun `a named conversation keeps its name`() = Localization.withLanguage(UILanguage.English) {
        assertEquals("Doctor's visit", ConversationRow.of(summary(title = "Doctor's visit"), jerusalem, languageCode = "he").title)
    }

    @Test
    fun `saved lines show the time every five minutes, and the speaker where their turn starts or after five quiet minutes`() = Localization.withLanguage(UILanguage.English) {
        val record = TranscriptSessionRecord(
            startedAt = morning,
            endedAt = morning + 600,
            engine = TranscriptionEngineKind.WhisperKit,
            modelVariant = null,
            inputName = null,
            segments = listOf(
                line("Hello", morning, "Dana"),
                line("How are you", morning + 10, "Dana"),
                line("Fine", morning + 20, "Yossi"),
                line("Later on", morning + 400, "Yossi"),
            ),
        )
        val lines = SavedLine.of(record, jerusalem, languageCode = "he")
        assertEquals(listOf(true, false, false, true), lines.map { it.time != null })
        assertTrue(lines[0].time!!.contains("10:00"), lines[0].time)
        assertEquals(listOf("Dana", null, "Yossi", "Yossi"), lines.map { it.speaker })
        assertEquals(listOf("Hello", "How are you", "Fine", "Later on"), lines.map { it.text })
        assertTrue(lines[2].spoken.startsWith("Yossi: Fine"), lines[2].spoken)
        assertTrue(lines[3].spoken.startsWith(lines[3].time!!), lines[3].spoken)
    }

    @Test
    fun `a saved line that may have been misheard is marked and says so while the marks are on, and a starred one says it is important`() = Localization.withLanguage(UILanguage.English) {
        val record = TranscriptSessionRecord(
            startedAt = morning,
            endedAt = morning + 60,
            engine = TranscriptionEngineKind.HomeServer,
            modelVariant = "home server",
            inputName = null,
            segments = listOf(
                SavedSegment(UUID.randomUUID(), "Two pills after dinner", null, null, morning, true, confidence = 0.05f),
                SavedSegment(UUID.randomUUID(), "Call the pharmacy", null, null, morning + 10, true, isStarred = true, confidence = 0.95f),
            ),
        )
        val marked = SavedLine.of(record, jerusalem, markUncertain = true, languageCode = "he")
        assertEquals(listOf(true, false), marked.map { it.unsure })
        assertEquals(listOf(false, true), marked.map { it.starred })
        assertTrue(marked[0].spoken.contains("May not have been heard correctly. Two pills after dinner"), marked[0].spoken)
        assertTrue(marked[1].spoken.contains("Marked as important. Call the pharmacy"), marked[1].spoken)

        val unmarked = SavedLine.of(record, jerusalem, markUncertain = false, languageCode = "he")
        assertEquals(listOf(false, false), unmarked.map { it.unsure })
        assertFalse(unmarked[0].spoken.contains("May not have been heard"), unmarked[0].spoken)
        assertEquals(listOf(false, true), unmarked.map { it.starred })
    }

    @Test
    fun `a saved line reads from the side its own words do, and a time alone follows the spoken language, as on the iPhone`() {
        val record = TranscriptSessionRecord(
            startedAt = morning,
            endedAt = morning + 60,
            engine = TranscriptionEngineKind.WhisperKit,
            modelVariant = null,
            inputName = null,
            segments = listOf(line("How did you sleep?", morning), line("10:30", morning + 10), line("שלום לכולם", morning + 20)),
        )
        val english = SavedLine.of(record, jerusalem, languageCode = "en")
        assertEquals(listOf(false, false, true), english.map { it.rightToLeft })
        assertEquals("10:30", english[1].text)

        val hebrew = SavedLine.of(record, jerusalem, languageCode = "he")
        assertEquals(listOf(false, true, true), hebrew.map { it.rightToLeft })
        assertEquals(CaptionLayout.displayText("10:30", "he"), hebrew[1].text)

        val starred = StarredLine(UUID.randomUUID(), morning, line("10:30", morning).copy(isStarred = true))
        assertFalse(SavedLine.of(starred, jerusalem, languageCode = "en").rightToLeft)
        assertEquals("10:30", SavedLine.of(starred, jerusalem, languageCode = "en").text)
        assertTrue(SavedLine.of(starred, jerusalem, languageCode = "he").rightToLeft)
    }

    @Test
    fun `two people whose names share a colour by hash each get their own in a saved conversation and on the starred list`() {
        val mom = SavedSegment(UUID.randomUUID(), "Good morning", "Mom", 1, morning, true, isStarred = true)
        val dad = SavedSegment(UUID.randomUUID(), "Morning", "Dad", 2, morning + 5, true, isStarred = true)
        val record = TranscriptSessionRecord(
            startedAt = morning,
            endedAt = morning + 60,
            engine = TranscriptionEngineKind.WhisperKit,
            modelVariant = null,
            inputName = null,
            segments = listOf(mom, dad),
        )
        val lines = SavedLine.of(record, jerusalem, languageCode = "he")
        assertNotEquals(lines[0].slot, lines[1].slot)
        val starred = listOf(mom, dad).map { StarredLine(record.id, morning, it) }
        val slots = SpeakerColorSlots.of(starred.map { it.segment.speakerClusterID to it.segment.speakerName })
        val shown = starred.map { SavedLine.of(it, jerusalem, slots = slots, languageCode = "he") }
        assertNotEquals(shown[0].slot, shown[1].slot)
        assertEquals(lines.map { it.slot }, shown.map { it.slot })
    }

    @Test
    fun `a saved line and a starred one keep the voice they were heard in, for the speaker's colour`() {
        val heard = SavedSegment(UUID.randomUUID(), "Good morning", "Speaker 3", 2, morning, true, isStarred = true)
        val record = TranscriptSessionRecord(
            startedAt = morning,
            endedAt = morning + 60,
            engine = TranscriptionEngineKind.HomeServer,
            modelVariant = "home server",
            inputName = null,
            segments = listOf(heard),
        )
        assertEquals(2, SavedLine.of(record, jerusalem, languageCode = "he").single().cluster)
        assertEquals(2, SavedLine.of(StarredLine(record.id, morning, heard, engine = TranscriptionEngineKind.HomeServer, model = "home server"), jerusalem, languageCode = "he").cluster)
    }

    @Test
    fun `a saved line copies as said, its phone number kept in order for a Hebrew chat`() {
        val record = TranscriptSessionRecord(
            startedAt = morning,
            endedAt = morning + 60,
            engine = TranscriptionEngineKind.HomeServer,
            modelVariant = "home server",
            inputName = null,
            segments = listOf(line("תתקשרי למרפאה 050 123 4567", morning)),
        )
        val copied = SavedLine.of(record, jerusalem, languageCode = "he").single().copied
        assertEquals(CaptionLayout.copiedText("תתקשרי למרפאה 050 123 4567"), copied)
        assertTrue(copied.contains("050 123 4567"), copied)
        assertTrue(copied != "תתקשרי למרפאה 050 123 4567", copied)
        assertEquals(listOf("0501234567"), SavedLine.of(record, jerusalem, languageCode = "he").single().phones.map { it.dialable })
    }

    @Test
    fun `a starred line always shows its time and a real speaker's name, and is read without saying it is starred`() = Localization.withLanguage(UILanguage.English) {
        val at = morning + 90
        val pills = SavedSegment(UUID.randomUUID(), "Two pills after dinner", "Dana", null, at, true, isStarred = true, confidence = 0.05f)
        val row = SavedLine.of(StarredLine(UUID.randomUUID(), morning, pills, engine = TranscriptionEngineKind.HomeServer, model = "home server"), jerusalem, markUncertain = true, languageCode = "he")
        val time = clockTime(at, jerusalem)
        assertEquals(time, row.time)
        assertEquals("Dana", row.speaker)
        assertTrue(row.unsure)
        assertEquals("$time. May not have been heard correctly. Dana: Two pills after dinner", row.spoken)
        assertEquals(CaptionLayout.copiedText("Two pills after dinner"), row.copied)

        val unnamed = SavedSegment(UUID.randomUUID(), "Call the pharmacy", "Speaker 2", null, at, true, isStarred = true, confidence = 0.05f)
        val plain = SavedLine.of(StarredLine(UUID.randomUUID(), morning, unnamed, engine = TranscriptionEngineKind.HomeServer, model = "home server"), jerusalem, markUncertain = false, languageCode = "he")
        assertNull(plain.speaker)
        assertFalse(plain.unsure)
        assertEquals("$time. Call the pharmacy", plain.spoken)
    }

    @Test
    fun `a conversation is headed by its day and the time it started, as on the iPhone`() = Localization.withLanguage(UILanguage.English) {
        val evening = 1_791_741_600.0
        assertEquals("Today at ${clockTime(evening - 3_600, jerusalem)}", conversationHeading(evening - 3_600, now = evening, zone = jerusalem))
        assertEquals("Yesterday at ${clockTime(evening - 86_400, jerusalem)}", conversationHeading(evening - 86_400, now = evening, zone = jerusalem))
    }

    @Test
    fun `the time above talk that picked up after a break is the clock time, with the day when the words before it were on another day`() = Localization.withLanguage(UILanguage.English) {
        val later = morning + 10 * 60
        assertEquals(clockTime(later, jerusalem), resumedTime(QuietGap(lastWordsAt = morning, resumedAt = later), jerusalem))
        val tomorrow = morning + 24 * 60 * 60
        val text = resumedTime(QuietGap(lastWordsAt = morning, resumedAt = tomorrow), jerusalem)
        assertTrue(text.contains("Jan") && text.contains("16") && text.contains(clockTime(tomorrow, jerusalem)), text)
    }

    @Test
    fun `a transcribed recording's line shows 1_02 but is read as a spoken position, and a live line keeps its clock time`() = Localization.withLanguage(UILanguage.English) {
        fun record(fromRecording: Boolean) = TranscriptSessionRecord(
            startedAt = morning, endedAt = null, engine = TranscriptionEngineKind.WhisperKit, modelVariant = null, inputName = null,
            segments = listOf(line("Hello", morning + 62)), fromRecording = fromRecording,
        )
        val recorded = SavedLine.of(record(true), jerusalem, languageCode = "en").single()
        assertEquals("1:02", recorded.time)
        assertEquals("1 minute, 2 seconds. Hello", recorded.spoken)
        val star = StarredLine(UUID.randomUUID(), morning, line("Hello", morning + 62), fromRecording = true)
        val starred = SavedLine.of(star, jerusalem, languageCode = "en")
        assertEquals(recorded.time, starred.time)
        assertEquals(recorded.spoken, starred.spoken)
        val live = SavedLine.of(record(false), jerusalem, languageCode = "en").single()
        assertEquals("${live.time}. Hello", live.spoken)
    }

    @Test
    fun `lines across the night the clocks go back read 1 30 then 2 30, and a record with only an offset keeps its old reading`() {
        val before = 1_792_881_000.0
        val after = 1_792_888_200.0
        fun record(zone: String?) = TranscriptSessionRecord(
            startedAt = before,
            engine = TranscriptionEngineKind.WhisperKit,
            modelVariant = null,
            inputName = null,
            segments = listOf(line("before", before), line("after", after)),
            utcOffsetSeconds = 10_800,
            timeZoneId = zone,
        )
        val phone = ZoneId.of("UTC")
        val own = SavedLine.of(record("Asia/Jerusalem"), phone, languageCode = "en")
        assertTrue(own[1].time!!.contains("2:30"), own[1].time)
        assertFalse(own[1].time!!.contains("3:30"), own[1].time)
        val old = SavedLine.of(record(null), phone, languageCode = "en")
        assertTrue(old[1].time!!.contains("3:30"), old[1].time)
        val starred = StarredLine(UUID.randomUUID(), before, line("after", after), utcOffsetSeconds = 10_800, timeZoneId = "Asia/Jerusalem")
        assertTrue(SavedLine.of(starred, phone, languageCode = "en").time!!.contains("2:30"))
    }

    @Test
    fun `a long conversation's lines are prepared as they are shown, not all before the screen opens`() = Localization.withLanguage(UILanguage.English) {
        val record = TranscriptSessionRecord(
            startedAt = morning,
            engine = TranscriptionEngineKind.HomeServer,
            modelVariant = "home server",
            inputName = null,
            segments = (0 until 5_000).map { line("Take 2 pills at 10:30, then call 050-1234567 about line $it", morning + it * 3) },
        )
        val lines = SavedLine.of(record, jerusalem, languageCode = "he") as LinesPreparedWhenShown
        assertEquals(5_000, lines.size)
        assertEquals(0, lines.preparedCount)
        assertSame(lines[4_321], lines[4_321])
        assertEquals(1, lines.preparedCount)
        assertEquals(record.segments[4_321].id, lines[4_321].id)
    }

    @Test
    fun `opening prepares no line, and preparing ahead prepares every one until it is told to stop`() = Localization.withLanguage(UILanguage.English) {
        val record = TranscriptSessionRecord(
            startedAt = morning,
            engine = TranscriptionEngineKind.HomeServer,
            modelVariant = "home server",
            inputName = null,
            segments = (0 until 200).map { line("Take 2 pills at 10:30, line $it", morning + it * 3) },
        )
        val lines = SavedLine.of(record, jerusalem, languageCode = "he") as LinesPreparedWhenShown
        assertEquals(0, lines.preparedCount)
        val shown = lines[150]
        SavedLine.prepareAhead(lines) { true }
        assertEquals(200, lines.preparedCount)
        assertSame(shown, lines[150])

        val left = SavedLine.of(record, jerusalem, languageCode = "he") as LinesPreparedWhenShown
        var asked = 0
        SavedLine.prepareAhead(left) { asked++ < 20 }
        assertEquals(20, left.preparedCount)
    }

    @Test
    fun `a conversation read again replaces the one on screen with every line already prepared`() = runBlocking {
        val record = TranscriptSessionRecord(
            startedAt = morning,
            engine = TranscriptionEngineKind.HomeServer,
            modelVariant = "home server",
            inputName = null,
            segments = (0 until 200).map { line("Take 2 pills at 10:30, line $it", morning + it * 3) },
        )
        val rereads = HistoryRereads()
        var preparedWhenPublished: Int? = null
        val read = rereads.read<LinesPreparedWhenShown>(
            { reads ->
                readWithLinesPrepared({ it }) {
                    reads()
                    SavedLine.of(record, jerusalem, languageCode = "he") as LinesPreparedWhenShown
                }
            },
        ) { preparedWhenPublished = it.preparedCount }
        assertTrue(read)
        assertEquals(200, preparedWhenPublished)
        assertNull(readWithLinesPrepared<LinesPreparedWhenShown>({ it }) { null })
    }

    private fun lecture(title: String? = null, cutShort: Boolean = false) = TranscriptSessionRecord(
        startedAt = morning,
        engine = TranscriptionEngineKind.HomeServer,
        modelVariant = "home server",
        inputName = null,
        title = title,
        cutShort = cutShort,
        segments = (0 until 300).map { line(if (it % 3 == 0) "Take 2 pills at 10:30, line $it" else "שלום לכולם, היום נדבר על הרפואה", morning + it * 3) },
    )

    @Test
    fun `a conversation opens with its lines before its summary and numbers, which then count in a jump`() {
        val record = lecture(title = "Rounds", cutShort = true)
        val open = OpenConversation.of(record, "", marksUncertain = false, languageCode = "he", withExtras = false)
        assertEquals(300, open.lines.size)
        assertNull(open.extras)
        assertEquals(0, (open.lines as LinesPreparedWhenShown).preparedCount)
        assertEquals(3, open.headerItems)

        open.extras = ConversationExtras.of(record, "", "he")
        assertEquals(2, open.extras!!.rows)
        assertEquals(5, open.headerItems)
        assertEquals(150, open.indexOfLine(record.segments[150].id))
    }

    @Test
    fun `filled in afterwards, the summary and the numbers are the same as read with the conversation`() {
        val record = lecture()
        val together = OpenConversation.of(record, "", marksUncertain = false, languageCode = "he", withExtras = true).extras!!
        assertEquals(ConversationStats.compute(record), together.stats)
        assertEquals(NumbersMentioned.of(record, "he").listed, together.numbers!!.listed)
        assertEquals(NumbersMentioned.of(record, "he").moreText, together.numbers!!.moreText)

        val searched = ConversationExtras.of(record, "pills", "he")
        assertNull(searched.numbers)
        assertEquals(1, searched.rows)
    }

    @Test
    fun `opened from a search, a conversation names its first match at once and every match afterwards, the same as read together`() {
        val record = lecture()
        for (query in listOf("pills", "pills 10:30", "שלום הרפואה", "line 299", "nowhere", "pills nowhere", "")) {
            val together = OpenConversation.of(record, query, marksUncertain = false, languageCode = "he", withExtras = true)
            val first = OpenConversation.of(record, query, marksUncertain = false, languageCode = "he", withExtras = false)
            assertTrue(together.matchesAreAll, query)
            assertEquals(together.matches.take(1), first.matches, query)
            assertEquals(together.matches.isEmpty() || query.isBlank(), first.matchesAreAll, query)
            first.findAllMatches(TranscriptHistoryStore.matchingSegmentIDs(record, query))
            assertEquals(together.matches, first.matches, query)
            assertEquals(together.lines.size, first.lines.size)
            assertEquals(together.starred, first.starred)
        }
    }

    @Test
    fun `rows that arrive in a list nobody has touched show at its top, however late`() {
        assertEquals(ListPlace(0, 0), placeForExtras(2, untouched = true, focused = null, visible = listOf(RowOnScreen("when", 0, 0))))
        assertEquals(ListPlace(0, 0), placeForExtras(1, untouched = true, focused = null, visible = listOf(RowOnScreen("name", 0, 0), RowOnScreen("when", 1, 90))))
        assertNull(placeForExtras(0, untouched = true, focused = null, visible = listOf(RowOnScreen("when", 0, 0))))
    }

    @Test
    fun `rows that arrive in a touched list go in above the lines without moving what is on screen or under the screen reader`() {
        val name = RowOnScreen("name", 0, 0)
        val date = RowOnScreen("when", 1, 90)
        val line = RowOnScreen("a line", 40, -12)
        assertNull(placeForExtras(2, untouched = false, focused = null, visible = listOf(RowOnScreen("when", 0, 0))))
        assertEquals(ListPlace(3, -90), placeForExtras(2, untouched = false, focused = null, visible = listOf(name, date)))
        assertEquals(ListPlace(3, -90), placeForExtras(2, untouched = false, focused = "when", visible = listOf(name, date)))
        assertNull(placeForExtras(2, untouched = false, focused = "name", visible = listOf(name, date)))
        assertNull(placeForExtras(2, untouched = false, focused = "a line", visible = listOf(line)))
        assertNull(placeForExtras(2, untouched = false, focused = null, visible = listOf(name)))
        // The name taken away in the same reading: the date is one row higher in the new list.
        assertEquals(ListPlace(2, -90), placeForExtras(2, untouched = false, focused = null, visible = listOf(name, date), nameGone = true))
    }
}
