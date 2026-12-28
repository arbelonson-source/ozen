package com.arbelonson.ozen.core

import java.io.File
import java.util.UUID
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class HiddenVoiceRepeatTest {
    private val words = "Please meet me at the station"

    private fun line(text: String = words, updated: Double = 97.0) = TranscriptSegment(
        UUID.randomUUID(), text, isCommitted = true, startTimestamp = updated - 1.0, lastUpdateTimestamp = updated,
    )

    private fun repeats(shown: List<TranscriptSegment>, candidate: TranscriptSegment = line(updated = 100.0)) =
        HiddenVoiceRepeat.matches(candidate, shown, now = 100.0)

    @Test
    fun bothPhonesRecognizeTheSameReadbacksAndKeepDistinctReplies() {
        val file = File(System.getProperty("ozen.fixtures"), "logic/hidden-voice-repeat.json")
        val cases = Json.parseToJsonElement(file.readText()).jsonArray
        assertTrue(cases.size >= 20)
        for (item in cases) {
            val row = item.jsonObject
            val shown = line(row.getValue("shown").jsonPrimitive.content)
            val candidate = line(row.getValue("candidate").jsonPrimitive.content, updated = 100.0)
            assertEquals(row.getValue("expected").jsonPrimitive.boolean, repeats(listOf(shown), candidate), item.toString())
        }
    }

    @Test
    fun readerEvidenceAllowsOnlyExactRecentShortReadbacksContainingLetters() {
        fun short(shown: String, candidate: String = shown, updated: Double = 97.0) =
            HiddenVoiceRepeat.matches(line(candidate), listOf(line(shown, updated)), now = 100.0, allowShort = true)
        assertFalse(repeats(listOf(line("Yes")), line("Yes")))
        assertTrue(short("Yes!", "YES"))
        assertFalse(HiddenVoiceRepeat.isPossiblePrefix(line("Ye"), listOf(line("Yes!")), 100.0))
        assertTrue(HiddenVoiceRepeat.isPossiblePrefix(line("Ye"), listOf(line("Yes!")), 100.0, allowShort = true))
        assertFalse(HiddenVoiceRepeat.isPossiblePrefix(line("At 10"), listOf(line("At 10:30")), 100.0, allowShort = true))
        assertTrue(short("תּוֹדָה", "תודה"))
        assertTrue(short("At 10:30"))
        assertFalse(short("At 10:30", "At 10:35"))
        assertFalse(short("At 10:30", "At 10"))
        assertFalse(short("Thank you", "Thank"))
        assertFalse(short("Yes", "No"))
        assertFalse(short("Yes", updated = 79.99))
        assertFalse(short("10:30"))
        assertFalse(short("!%"))
    }

    @Test
    fun aWholeNumberRequiresReaderEvidenceAndAnExactCompleteMatch() {
        val shown = listOf(line("42"))
        assertFalse(repeats(shown, line("42")))
        assertTrue(HiddenVoiceRepeat.matches(line("42"), shown, 100.0, allowShort = true))
        assertTrue(HiddenVoiceRepeat.matches(line("٤٢"), listOf(line("٤٢")), 100.0, allowShort = true))
        assertFalse(HiddenVoiceRepeat.isPossiblePrefix(line("4"), shown, 100.0, allowShort = true))
        for (other in listOf("-42", "42%", "42.5", "4 2", "43", "042", "*42#")) {
            assertFalse(HiddenVoiceRepeat.matches(line(other), shown, 100.0, allowShort = true))
        }
    }

    @Test
    fun onlyProvisionalChecksAcceptAnUnfinishedWordFromAnEligibleCaption() {
        val train = line("The train leaves at 10:30.")
        fun prefix(text: String, shown: TranscriptSegment = train) = HiddenVoiceRepeat.isPossiblePrefix(
            line(text, updated = 100.0).copy(isProvisionalCommit = true), listOf(shown), now = 100.0,
        )
        assertTrue(prefix("The"))
        assertTrue(prefix("THE train lea"))
        assertTrue(prefix(train.text))
        assertTrue(prefix("בּוֹקֶר טו", line("בוקר טוב אנחנו יוצאים עכשיו")))
        assertTrue(prefix("请把这个包裹", line("请把这个包裹放在门口旁边。")))
        assertFalse(repeats(listOf(train), line("THE train lea")))
        assertFalse(prefix("The train leaves at 10"))
        assertFalse(prefix("The train leaves at 10:35"))
        assertFalse(prefix("The bus leaves"))
        assertFalse(prefix("The train leaves at 10:30 sharp"))
        assertFalse(prefix("..."))
        assertFalse(prefix("The", train.copy(isCommitted = false)))
        assertFalse(prefix("The", train.copy(lastUpdateTimestamp = 79.99)))
        assertFalse(prefix("The", line("The train")))
    }

    @Test
    fun onlyRecentPublicLinesCountEvenWhenTheSameWordsWereSaidEarlier() {
        assertFalse(repeats(emptyList()))
        val other = List(4) { line("Another line number $it") }
        assertFalse(repeats(listOf(line()) + other))
        assertTrue(repeats(listOf(line()) + other.take(3)))
        assertTrue(repeats(listOf(line(updated = 80.0))))
        assertTrue(repeats(listOf(line(updated = 100.0))))
        assertFalse(repeats(listOf(line(updated = 79.99))))
        assertFalse(repeats(listOf(line(updated = 100.01))))
        assertFalse(repeats(listOf(line(updated = Double.NaN))))
    }

    @Test
    fun anUpdateCannotBeItsOwnReadbackAndUncommittedWordsAreNotEvidence() {
        val shown = line()
        assertFalse(repeats(listOf(shown), shown.copy(lastUpdateTimestamp = 100.0)))
        assertFalse(repeats(listOf(shown.copy(isCommitted = false))))
        assertTrue(repeats(listOf(shown.copy(isProvisionalCommit = true))))
        assertTrue(repeats(listOf(shown), line().copy(isCommitted = false)))
    }
}
