package com.arbelonson.ozen.core

import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.test.runTest

class PipelineCaptionsChangedTest {
    @Test
    fun `each new or changed line, and clearing, calls the hook`() = runTest {
        val engine = FakeEngine()
        val pipeline = captionPipeline(audio = FakeAudioCapturer(), engineFactory = { engine }, embedder = FakeEmbedder(), now = { 1_001.0 })
        var calls = 0
        pipeline.onCaptionsChanged = { calls += 1 }
        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()
        engine.emit(TranscriptToken(utteranceID = id, text = "hello", isFinal = false, timestamp = 1_000.0))
        assertTrue(eventually { calls == 1 })
        engine.emit(TranscriptToken(utteranceID = id, text = "hello there", isFinal = true, timestamp = 1_001.0))
        assertTrue(eventually { calls == 2 })
        pipeline.clearTranscript()
        assertEquals(3, calls)
    }
}

class LockScreenCaptionsTest {
    private fun line(text: String, speaker: Int? = null, final: Boolean = true) =
        TranscriptSegment(id = UUID.randomUUID(), text = text, isCommitted = final, speakerClusterID = speaker, startTimestamp = 0.0, lastUpdateTimestamp = 0.0)

    private val names: (TranscriptSegment) -> String? = { segment -> segment.speakerClusterID?.let { "Speaker $it" } }

    // The marks are invisible and cost none of the line's drawn width.
    private fun plain(text: String) = text.replace(CaptionLayout.RIGHT_TO_LEFT_MARK, "")

    private val long = (1..40).joinToString(" ") { "word$it" }

    @Test
    fun `the newest lines with text, the one still being written included`() {
        val lines = LockScreenCaptions.lines(listOf(line("one"), line("two"), line("  "), line("three", final = false)), "he") { null }
        assertEquals(
            listOf(
                LockScreenCaptionLine(speaker = null, text = CaptionLayout.directed("two", "he"), isFinal = true),
                LockScreenCaptionLine(speaker = null, text = CaptionLayout.directed("three", "he"), isFinal = false),
            ),
            lines,
        )
        assertTrue(LockScreenCaptions.lines(emptyList(), "he") { null }.isEmpty())
    }

    @Test
    fun `a line from before a quiet stretch doesn't sit above the words just said`() {
        fun said(text: String, at: Double) =
            TranscriptSegment(id = UUID.randomUUID(), text = text, isCommitted = true, speakerClusterID = 1, startTimestamp = at, lastUpdateTimestamp = at + 3)
        val evening = said("אל תשכחי את הכדור בבוקר", 0.0)
        val morning = said("בוקר טוב", 8 * 3600.0)
        assertEquals(listOf(CaptionLayout.directed("בוקר טוב", "he")), LockScreenCaptions.lines(listOf(evening, morning), "he", name = names).map { it.text })

        val reply = said("בוקר אור", 8 * 3600.0 + 60)
        assertEquals(
            listOf(CaptionLayout.directed("בוקר טוב", "he"), CaptionLayout.directed("בוקר אור", "he")),
            LockScreenCaptions.lines(listOf(evening, morning, reply), "he", name = names).map { it.text },
        )
    }

    @Test
    fun `a line ending in a Latin brand name reads right to left, its own mark included`() {
        val lines = LockScreenCaptions.lines(listOf(line("תתקשר ב-WhatsApp")), "he") { null }
        assertEquals(listOf(LockScreenCaptionLine(speaker = null, text = CaptionLayout.directed("תתקשר ב-WhatsApp", "he"), isFinal = true)), lines)
        assertTrue(lines[0].text.startsWith(CaptionLayout.RIGHT_TO_LEFT_MARK))
    }

    @Test
    fun `the top line always says who is talking, and below it a name shows only where the speaker changes`() {
        assertEquals(listOf("Speaker 1", "Speaker 2"), LockScreenCaptions.lines(listOf(line("a", 1), line("b", 1), line("c", 2)), "he", name = names).map { it.speaker })
        assertEquals(listOf("Speaker 1", null), LockScreenCaptions.lines(listOf(line("a", 2), line("b", 1), line("c", 1)), "he", name = names).map { it.speaker })
        assertEquals(listOf("Speaker 1", null), LockScreenCaptions.lines(listOf(line("a", 1), line("b")), "he", name = names).map { it.speaker })
    }

    @Test
    fun `a line shown alone takes the name above only when it is the same speaker, never when nobody was recognised on it`() {
        val continuing = LockScreenCaptions.lines(listOf(line("a", 1), line("b", 1)), "he", name = names)
        assertEquals(listOf("Speaker 1", null), continuing.map { it.speaker })
        assertEquals(listOf(false, true), continuing.map { it.sameSpeakerAsAbove })
        assertEquals(listOf(false, false), LockScreenCaptions.lines(listOf(line("a", 1), line("b")), "he", name = names).map { it.sameSpeakerAsAbove })
        assertEquals(listOf(false, false), LockScreenCaptions.lines(listOf(line("a", 1), line("b", 2)), "he", name = names).map { it.sameSpeakerAsAbove })
    }

    @Test
    fun `asked for one line, the newest comes with its speaker's name even mid-run`() {
        val one = LockScreenCaptions.lines(listOf(line("a", 1), line("b", 1), line("  ")), "he", count = 1, name = names)
        assertEquals(listOf(LockScreenCaptionLine(speaker = "Speaker 1", text = CaptionLayout.directed("b", "he"), isFinal = true)), one)
    }

    @Test
    fun `long lines are cut to what fits, the newest line with more room than the one before, and a name takes its share`() {
        val lines = LockScreenCaptions.lines(listOf(line(long), line(long)), "he") { null }
        assertEquals(2, lines.size)
        assertTrue(plain(lines[0].text).length <= LockScreenTextSize.Regular.earlierLineMaximumCharacters)
        assertTrue(plain(lines[1].text).length <= LockScreenTextSize.Regular.newestLineMaximumCharacters)
        assertTrue(plain(lines[1].text).length > LockScreenTextSize.Regular.earlierLineMaximumCharacters)
        assertTrue(lines.all { it.text.endsWith("word40") })

        val named = LockScreenCaptions.lines(listOf(line(long, 1)), "he", name = names)
        assertEquals("Speaker 1", named[0].speaker)
        assertTrue(plain(named[0].text).length + "Speaker 1: ".length <= LockScreenTextSize.Regular.newestLineMaximumCharacters)

        val crowded = LockScreenCaptions.lines(listOf(line(long)), "he") { "n".repeat(90) }
        assertEquals(CaptionLayout.directed(LockScreenCaptions.tail(long, LockScreenCaptions.MINIMUM_CHARACTERS), "he"), crowded[0].text)
    }

    @Test
    fun `a short earlier line hands its unused room to the newest line instead of going to waste`() {
        val short = LockScreenCaptions.lines(listOf(line("hi"), line(long)), "he") { null }
        assertTrue(plain(short[1].text).length > LockScreenTextSize.Regular.newestLineMaximumCharacters)
        val full = LockScreenCaptions.lines(listOf(line(long), line(long)), "he") { null }
        assertTrue(plain(short[1].text).length > plain(full[1].text).length)
    }

    @Test
    fun `an earlier line longer than its room hands the newest none, and a name costs its own length and the colon after it`() {
        // With eight-letter words a word starts right next to both cuts
        // below, so one character more or less room shows or drops a word.
        val words = List(12) { "tomorrow" }.joinToString(" ")
        val budget = LockScreenTextSize.Regular.newestLineMaximumCharacters
        val full = LockScreenCaptions.lines(listOf(line(long), line(words)), "he") { null }
        assertEquals(CaptionLayout.directed(LockScreenCaptions.tail(words, budget), "he"), full[1].text)

        val rachel = LockScreenCaptions.lines(listOf(line(words)), "he") { "Rachel" }
        assertEquals(CaptionLayout.directed(LockScreenCaptions.tail(words, budget - "Rachel: ".length), "he"), rachel[0].text)

        val short = List(25) { "good" }.joinToString(" ")
        val unnamed = LockScreenCaptions.lines(listOf(line(long), line(short)), "he") { null }
        assertEquals(CaptionLayout.directed(LockScreenCaptions.tail(short, budget), "he"), unnamed[1].text)
    }

    @Test
    fun `the newest line never outgrows three rows, counting the name it shows or gets back when shown alone`() {
        for ((size, threeRows) in listOf(LockScreenTextSize.Regular to 3 * 30, LockScreenTextSize.Large to 3 * 23)) {
            val newSpeaker = LockScreenCaptions.lines(listOf(line("hi", 1), line(long, 2)), "he", textSize = size, name = names)
            assertEquals("Speaker 2", newSpeaker[1].speaker)
            assertTrue(plain(newSpeaker[1].text).length + "Speaker 2: ".length <= threeRows, "$size")
            assertTrue(newSpeaker[1].text.endsWith("word40"))

            val sameSpeaker = LockScreenCaptions.lines(listOf(line("hi", 1), line(long, 1)), "he", textSize = size, name = names)
            assertEquals(null, sameSpeaker[1].speaker)
            assertTrue(sameSpeaker[1].sameSpeakerAsAbove)
            assertTrue(plain(sameSpeaker[1].text).length + "Speaker 1: ".length <= threeRows, "$size")

            val unknown = LockScreenCaptions.lines(listOf(line("hi"), line(long)), "he", textSize = size) { null }
            assertTrue(plain(unknown[1].text).length <= threeRows, "$size")
        }
    }

    @Test
    fun `large lock screen text keeps fewer characters, and follows the caption size in the app`() {
        val lines = LockScreenCaptions.lines(listOf(line(long), line(long)), "he", textSize = LockScreenTextSize.Large) { null }
        assertTrue(plain(lines[0].text).length <= LockScreenTextSize.Large.earlierLineMaximumCharacters)
        assertTrue(plain(lines[1].text).length <= LockScreenTextSize.Large.newestLineMaximumCharacters)
        assertTrue(plain(lines[1].text).length > LockScreenTextSize.Regular.earlierLineMaximumCharacters)
        assertTrue(LockScreenTextSize.Large.newestLineMaximumCharacters < LockScreenTextSize.Regular.newestLineMaximumCharacters)

        assertEquals(LockScreenTextSize.Regular, LockScreenTextSize.of(AppSettings.default.display.fontSize))
        assertEquals(LockScreenTextSize.Large, LockScreenTextSize.of(LockScreenTextSize.LARGE_FROM_CAPTION_SIZE))
        assertEquals(LockScreenTextSize.Large, LockScreenTextSize.of(64.0))
    }

    @Test
    fun `quiet for a minute says how long ago, and for a quarter of an hour shows no lines`() {
        assertEquals(LockScreenCaptions.Quiet.Recent, LockScreenCaptions.quiet(newestLineAt = null, now = 1000.0))
        assertEquals(LockScreenCaptions.Quiet.Recent, LockScreenCaptions.quiet(newestLineAt = 1000.0, now = 1059.0))
        assertEquals(LockScreenCaptions.Quiet.MinutesAgo(1), LockScreenCaptions.quiet(newestLineAt = 1000.0, now = 1060.0))
        assertEquals(LockScreenCaptions.Quiet.MinutesAgo(14), LockScreenCaptions.quiet(newestLineAt = 1000.0, now = 1000.0 + 14 * 60 + 59))
        assertEquals(LockScreenCaptions.Quiet.Over, LockScreenCaptions.quiet(newestLineAt = 1000.0, now = 1000.0 + 15 * 60))
        // A clock that went back shows the lines rather than hiding them.
        assertEquals(LockScreenCaptions.Quiet.Recent, LockScreenCaptions.quiet(newestLineAt = 1000.0, now = 900.0))
        Localization.withLanguage(UILanguage.Hebrew) { assertEquals("נאמר לפני שתי דקות", LockScreenCaptions.ageNote(2)) }
        Localization.withLanguage(UILanguage.English) { assertEquals("said 2 minutes ago", LockScreenCaptions.ageNote(2)) }
    }

    @Test
    fun `a long line keeps its newest words, from a word boundary, marked as cut`() {
        val tail = LockScreenCaptions.tail((1..60).joinToString(" ") { "word$it" }, 40)
        assertTrue(tail.startsWith("…word"))
        assertTrue(tail.endsWith("word60"))
        assertTrue(tail.length <= 40)
        assertEquals("short", LockScreenCaptions.tail(" short ", 40))
    }

    @Test
    fun `a cut that lands mid-word skips to the next word, however long that word is`() {
        assertEquals("…of the plan tomorrow morning", LockScreenCaptions.tail("we need to talk about everyone's misunderstanding of the plan tomorrow morning", 45))
    }

    @Test
    fun `a cut that already lands on a word boundary keeps that word, even if it's short`() {
        val text = "we need to talk about the big report due on friday for the client meeting and also review notes from yesterday before lunch time today"
        assertTrue(LockScreenCaptions.tail(text, 45).startsWith("…notes"))
    }

    @Test
    fun `a cut never splits a character drawn from two UTF-16 units`() {
        assertEquals("…" + "👍".repeat(9), LockScreenCaptions.tail("👍".repeat(30), 10))
    }

    @Test
    fun `a line of only digits and punctuation reads left to right in a left-to-right language`() {
        val english = LockScreenCaptions.lines(listOf(line("10:30.")), "en") { null }
        assertEquals(listOf("10:30."), english.map { it.text })
        assertTrue(!english[0].text.contains(CaptionLayout.RIGHT_TO_LEFT_MARK))
        val hebrew = LockScreenCaptions.lines(listOf(line("10:30.")), "he") { null }
        assertTrue(hebrew[0].text.startsWith(CaptionLayout.RIGHT_TO_LEFT_MARK))
    }
}

class LockScreenContentTest {
    private fun said(text: String, at: Double) = LockScreenCaptionLine(speaker = null, text = text, isFinal = true, lastUpdate = at)

    private val asked = mutableListOf<Int>()

    private fun from(vararg lines: LockScreenCaptionLine): (Int) -> List<LockScreenCaptionLine> = { count ->
        asked += count
        lines.toList().takeLast(count)
    }

    @Test
    fun `while captions run, the newest two lines show as they are`() {
        val content = LockScreenCaptions.content(status = null, now = 1_010.0, textSize = LockScreenTextSize.Regular, lines = from(said("a", 1_000.0), said("b", 1_005.0)))
        assertEquals(listOf("a", "b"), content.lines.map { it.text })
        assertEquals(null, content.ageNote)
        assertEquals(listOf(2), asked)
    }

    @Test
    fun `under a status there is room for the newest line only`() {
        val content = LockScreenCaptions.content(status = "Captions starting…", now = 1_010.0, textSize = LockScreenTextSize.Regular, lines = from(said("a", 1_000.0), said("b", 1_005.0)))
        assertEquals(listOf("b"), content.lines.map { it.text })
        assertEquals("Captions starting…", content.status)
        assertEquals(listOf(1), asked)
    }

    @Test
    fun `a minute after the newest line it shows alone with how long ago it was said`() {
        Localization.withLanguage(UILanguage.English) {
            val content = LockScreenCaptions.content(status = null, now = 1_005.0 + 120, textSize = LockScreenTextSize.Regular, lines = from(said("a", 1_000.0), said("b", 1_005.0)))
            assertEquals(listOf("b"), content.lines.map { it.text })
            assertEquals("said 2 minutes ago", content.ageNote)
        }
    }

    @Test
    fun `under a status a line minutes old is left off rather than shown as just said`() {
        val content = LockScreenCaptions.content(status = "Captions stopped", now = 1_005.0 + 120, textSize = LockScreenTextSize.Regular, lines = from(said("a", 1_000.0), said("b", 1_005.0)))
        assertTrue(content.lines.isEmpty())
        assertEquals(null, content.ageNote)
    }

    @Test
    fun `a quarter of an hour after the newest line no lines show, status or not`() {
        for (status in listOf(null, "Captions paused for a call")) {
            val content = LockScreenCaptions.content(status = status, now = 1_005.0 + 15 * 60, textSize = LockScreenTextSize.Large, lines = from(said("a", 1_000.0), said("b", 1_005.0)))
            assertTrue(content.lines.isEmpty(), "$status")
            assertEquals(null, content.ageNote)
            assertEquals(LockScreenTextSize.Large, content.textSize)
        }
    }

    @Test
    fun `the age is the newest of the lines shown, not the first`() {
        val content = LockScreenCaptions.content(status = null, now = 1_050.0, textSize = LockScreenTextSize.Regular, lines = from(said("a", 900.0), said("b", 1_000.0)))
        assertEquals(listOf("a", "b"), content.lines.map { it.text })
        assertEquals(null, content.ageNote)
    }
}

class LockScreenUpdateThrottleTest {
    private val first = LockScreenCaptionContent(lines = listOf(LockScreenCaptionLine(speaker = null, text = "hello", isFinal = false)))
    private val second = LockScreenCaptionContent(lines = listOf(LockScreenCaptionLine(speaker = null, text = "hello there", isFinal = false)))

    @Test
    fun `the first change goes at once, a quick second one waits out the interval, an unchanged one isn't sent`() {
        val throttle = LockScreenUpdateThrottle(minimumInterval = 1.0)
        assertEquals(LockScreenUpdateThrottle.Decision.Send, throttle.decide(first, now = 100.0))
        throttle.sent(first, at = 100.0)
        assertEquals(LockScreenUpdateThrottle.Decision.NothingNew, throttle.decide(first, now = 100.2))
        assertEquals(LockScreenUpdateThrottle.Decision.Wait(0.75), throttle.decide(second, now = 100.25))
        assertEquals(LockScreenUpdateThrottle.Decision.Send, throttle.decide(second, now = 101.0))
        throttle.sent(second, at = 101.0)
        throttle.reset()
        assertEquals(LockScreenUpdateThrottle.Decision.Send, throttle.decide(second, now = 101.1))
        throttle.sent(second, at = 101.1)
        assertEquals(LockScreenUpdateThrottle.Decision.Send, throttle.decide(second.copy(status = "stopped"), now = 105.0))
    }

    @Test
    fun `a new status goes at once, even inside the interval`() {
        val throttle = LockScreenUpdateThrottle(minimumInterval = 15.0)
        throttle.sent(first, at = 100.0)
        assertEquals(LockScreenUpdateThrottle.Decision.Wait(14.0), throttle.decide(second, now = 101.0))
        val paused = first.copy(status = "paused")
        assertEquals(LockScreenUpdateThrottle.Decision.Send, throttle.decide(paused, now = 101.0))
        throttle.sent(paused, at = 101.0)
        assertEquals(LockScreenUpdateThrottle.Decision.Wait(14.0), throttle.decide(second.copy(status = "paused"), now = 102.0))
        assertEquals(LockScreenUpdateThrottle.Decision.Send, throttle.decide(first, now = 102.0))
    }

    @Test
    fun `how long new lines would wait is known from the status alone, and a new status or language is not made to wait`() {
        val throttle = LockScreenUpdateThrottle(minimumInterval = 1.0)
        val listening = LockScreenCaptionContent(lines = emptyList(), status = "Listening", language = UILanguage.English)
        assertNull(throttle.linesWait(listening, now = 100.0), "nothing was sent yet")
        throttle.sent(first.copy(status = "Listening", language = UILanguage.English), at = 100.0)
        assertEquals(0.75, throttle.linesWait(listening, now = 100.25))
        assertNull(throttle.linesWait(listening, now = 101.0), "the interval is over")
        assertNull(throttle.linesWait(listening.copy(status = "Paused"), now = 100.25), "a new status goes at once")
        assertNull(throttle.linesWait(listening.copy(language = UILanguage.Hebrew), now = 100.25), "a new language goes at once")
        assertNull(throttle.linesWait(listening, now = 50.0), "the clock went backwards")
        assertEquals(LockScreenUpdateThrottle.Decision.Wait(0.75), throttle.decide(second.copy(status = "Listening", language = UILanguage.English), now = 100.25))
    }

    @Test
    fun `a clock that went backwards sends rather than waiting for ever`() {
        val throttle = LockScreenUpdateThrottle(minimumInterval = 1.0)
        throttle.sent(first, at = 500.0)
        assertEquals(LockScreenUpdateThrottle.Decision.Send, throttle.decide(second, now = 10.0))
    }

    @Test
    fun `with the lines hidden new words cause no re-post but a new status does`() {
        val throttle = LockScreenUpdateThrottle(minimumInterval = 1.0)
        throttle.sent(first, at = 100.0, linesShown = false)
        assertEquals(LockScreenUpdateThrottle.Decision.NothingNew, throttle.decide(second, now = 105.0, linesShown = false))
        assertEquals(LockScreenUpdateThrottle.Decision.NothingNew, throttle.decide(second.copy(ageNote = "1 min"), now = 160.0, linesShown = false))
        assertEquals(LockScreenUpdateThrottle.Decision.Send, throttle.decide(second.copy(status = "paused"), now = 105.0, linesShown = false))
    }

    // Drawn with its lines and then out of sight (the app in front), the
    // notification is drawn again only for a new status, and once it can be
    // seen again only if the lines moved on meanwhile.
    @Test
    fun `lines drawn and then out of sight are not drawn again for new words, and catch up once seen`() {
        val throttle = LockScreenUpdateThrottle(minimumInterval = 1.0)
        throttle.sent(first, at = 100.0, linesShown = true)
        assertEquals(LockScreenUpdateThrottle.Decision.NothingNew, throttle.decide(second, now = 105.0, linesShown = false))
        assertEquals(LockScreenUpdateThrottle.Decision.NothingNew, throttle.decide(second.copy(ageNote = "1 min"), now = 160.0, linesShown = false))
        assertEquals(LockScreenUpdateThrottle.Decision.NothingNew, throttle.decide(first, now = 170.0, linesShown = true))
        assertEquals(LockScreenUpdateThrottle.Decision.Send, throttle.decide(second, now = 170.0, linesShown = true))
        val paused = second.copy(status = "paused")
        assertEquals(LockScreenUpdateThrottle.Decision.Send, throttle.decide(paused, now = 170.0, linesShown = false))
        throttle.sent(paused, at = 170.0, linesShown = true)
        assertEquals(LockScreenUpdateThrottle.Decision.NothingNew, throttle.decide(paused.copy(lines = first.lines), now = 175.0, linesShown = false))
        assertEquals(LockScreenUpdateThrottle.Decision.NothingNew, throttle.decide(paused, now = 175.0, linesShown = true))
        assertEquals(LockScreenUpdateThrottle.Decision.Wait(0.5), throttle.decide(paused.copy(lines = first.lines), now = 170.5, linesShown = true))
    }

    @Test
    fun `with the lines shown new words are sent once the interval is up`() {
        val throttle = LockScreenUpdateThrottle(minimumInterval = 1.0)
        throttle.sent(first, at = 100.0, linesShown = true)
        assertEquals(LockScreenUpdateThrottle.Decision.Send, throttle.decide(second, now = 105.0, linesShown = true))
        assertEquals(LockScreenUpdateThrottle.Decision.Send, throttle.decide(first.copy(ageNote = "1 min"), now = 105.0, linesShown = true))
    }
}
