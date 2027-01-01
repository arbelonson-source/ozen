package com.arbelonson.ozen

import android.accessibilityservice.AccessibilityServiceInfo
import java.util.Locale
import org.junit.Assume.assumeTrue
import android.app.Activity
import android.app.Instrumentation
import android.content.ClipboardManager
import android.content.Intent
import android.net.Uri
import android.os.Looper
import android.view.accessibility.AccessibilityManager
import android.view.accessibility.AccessibilityNodeInfo
import androidx.activity.compose.setContent
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.PixelMap
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.ViewRootForTest
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Density
import androidx.compose.ui.test.onNodeWithTag
import com.arbelonson.ozen.core.DisplayPreferences
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasScrollToNodeAction
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsNotSelected
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.click
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.isDisplayed
import androidx.compose.ui.test.isNotEnabled
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithContentDescription
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performImeAction
import androidx.compose.ui.test.performTextClearance
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.CaptionLayout
import com.arbelonson.ozen.core.HistoryRetention
import com.arbelonson.ozen.core.ProblemAudioStore
import com.arbelonson.ozen.core.SavedSegment
import com.arbelonson.ozen.core.SessionJournal
import com.arbelonson.ozen.core.StarredLine
import com.arbelonson.ozen.core.TranscriptHistoryStore
import com.arbelonson.ozen.core.TranscriptSessionRecord
import com.arbelonson.ozen.core.TranscriptSessionSummary
import com.arbelonson.ozen.core.TranscriptionEngineKind
import com.arbelonson.ozen.core.WordFix
import com.arbelonson.ozen.core.WordFixResult
import com.arbelonson.ozen.core.WordFixes
import com.arbelonson.ozen.core.deleteConversations
import com.arbelonson.ozen.core.tr
import java.io.File
import java.io.IOException
import java.time.Instant
import java.time.MonthDay
import java.time.ZoneId
import java.time.ZonedDateTime
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import kotlin.math.abs
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.CompletableDeferred
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeFalse
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class HistoryScreenDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val app = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext as OzenApplication
    private val store = TranscriptHistoryStore(File(app.filesDir, CaptionSession.HISTORY_FOLDER))
    private val seeded = mutableListOf<UUID>()
    private val savingBefore = app.settings.current.value.saveHistory
    private val retentionBefore = app.settings.current.value.historyRetention
    private val displayBefore = app.settings.current.value.display

    @After
    fun restore() {
        seeded.forEach(store::delete)
        File(app.cacheDir, CaptionSession.SHARED_FOLDER).deleteRecursively()
        app.settings.change {
            it.saveHistory = savingBefore
            it.historyRetention = retentionBefore
            it.display = displayBefore
        }
    }

    private fun seed(vararg lines: Pair<String, String?>, startedAt: Double = System.currentTimeMillis() / 1_000.0 - 60): UUID {
        val record = TranscriptSessionRecord(
            startedAt = startedAt,
            endedAt = startedAt + 30,
            engine = TranscriptionEngineKind.HomeServer,
            modelVariant = "home server",
            inputName = null,
            segments = lines.mapIndexed { index, (text, speaker) ->
                SavedSegment(UUID.randomUUID(), text, speaker, null, startedAt + index, true)
            },
        )
        store.save(record)
        seeded += record.id
        return record.id
    }

    @Test
    fun searchingFindsTheConversationWhereTheWordsWereSaidAndShowsTheLineThatMatched() {
        seed("Search test opening line" to null, "The dentist moved it to Thursday" to null)
        seed("Search test other conversation" to null)
        compose.onNodeWithText("History").performClick()
        waitFor("Search test other conversation")
        compose.onNodeWithText("Search test other conversation", substring = true).assertExists()

        compose.onNodeWithText("Search what was said").performTextInput("dentist thursday")
        waitFor("The dentist moved it to Thursday")
        compose.onNodeWithText("Search test other conversation", substring = true).assertDoesNotExist()
        compose.onNodeWithText("Automatic deletion").assertDoesNotExist()

        compose.onNodeWithContentDescription("Clear").performClick()
        compose.onNodeWithText("Search what was said").performTextInput("zebra crossing")
        waitFor("Nothing found for “zebra crossing”.")
        compose.onNodeWithText("Delete all").assertIsNotEnabled()

        compose.onNodeWithContentDescription("Clear").performClick()
        waitFor("Search test other conversation")
        compose.onNodeWithText("Automatic deletion").assertExists()
    }

    @Test
    fun textResultsCanBeFilteredBySpeakerWithoutOfferingToDeleteOrShareEveryone() {
        seed("Friday opening" to "Dana Clinic", "Clinic visit on Friday" to null)
        seed("Monday opening" to "Noam Clinic", "Clinic visit on Monday" to null)
        compose.onNodeWithText("History").performClick()
        waitFor("Search what was said")
        val field = compose.onNodeWithText("Search what was said")
        field.performTextInput("Clinic visit")
        field.performImeAction()
        waitFor("Clinic visit on Monday")
        compose.onNodeWithText("Delete all").assertIsNotEnabled()
        val dana = compose.onNode(hasTestTag("speakerChip:Dana Clinic"))
        dana.performClick()
        dana.assertIsSelected()
        compose.onNodeWithText("Clinic visit on Monday", substring = true).assertDoesNotExist()
        compose.onNodeWithText("Clinic visit on Friday", substring = true).assertExists()
        val clear = compose.onNodeWithContentDescription("Clear")
        val bounds = clear.getUnclippedBoundsInRoot()
        assertTrue(bounds.bottom - bounds.top >= 48.dp && bounds.right - bounds.left >= 48.dp)
        clear.performClick()
        waitFor("Friday opening")
        compose.onNodeWithText("Delete all").assertIsNotEnabled()
        compose.onNodeWithText("Share all conversations").assertDoesNotExist()
        dana.performClick()
        compose.onNodeWithText("Delete all").assertIsEnabled()
        val monday = hasText("Monday opening", substring = true)
        compose.onNode(hasScrollToNodeAction()).performScrollToNode(monday)
        compose.onNode(monday).assertIsDisplayed()
    }

    @Test
    fun aHebrewMatchInAnEnglishConversationCarriesItsOwnVoiceInTheList() {
        assumeTrue(Locale.getDefault().language == "en")
        val started = System.currentTimeMillis() / 1_000.0 - 60
        val phrase = "התור שלנו ביום ראשון"
        val record = TranscriptSessionRecord(
            startedAt = started,
            endedAt = started + 30,
            engine = TranscriptionEngineKind.HomeServer,
            modelVariant = "home server",
            inputName = null,
            segments = listOf(
                SavedSegment(UUID.randomUUID(), "The clinic", null, null, started, true, languageCode = "en"),
                SavedSegment(UUID.randomUUID(), phrase, null, null, started + 5, true, languageCode = "he"),
            ),
            languageCode = "en",
        )
        store.save(record)
        seeded += record.id
        compose.onNodeWithText("History").performClick()
        waitFor("Search what was said")
        compose.onNodeWithText("Search what was said").performTextInput("ראשון")
        waitFor(phrase)
        val preview = compose.onNodeWithText(phrase, substring = true, useUnmergedTree = true).fetchSemanticsNode()
        val languages = preview.config[SemanticsProperties.Text].single().spanStyles.mapNotNull { it.item.localeList?.firstOrNull()?.language }
        assertTrue(languages.toString(), "he" in languages)
    }

    @Test
    fun aNameAboveTheListShowsOnlyThatPersonsConversationsAndStaysChosenWhileSearchingAndReading() {
        seed("Chip test soup recipe" to "Grandma Chip", "Chip test more soup" to null)
        seed("Chip test football scores" to "Uncle Chip")
        seed("Chip test nobody named" to null)
        compose.onNodeWithText("History").performClick()
        waitFor("Chip test nobody named")
        val grandma = compose.onNode(hasTestTag("speakerChip:Grandma Chip"))
        grandma.assertIsNotSelected()
        val bounds = grandma.getUnclippedBoundsInRoot()
        assertTrue(bounds.bottom - bounds.top >= 48.dp)

        grandma.performClick()
        grandma.assertIsSelected()
        compose.onNodeWithText("Chip test soup recipe", substring = true).assertExists()
        compose.onNodeWithText("Chip test football scores", substring = true).assertDoesNotExist()
        compose.onNodeWithText("Chip test nobody named", substring = true).assertDoesNotExist()

        compose.onNodeWithText("Search what was said").performTextInput("football")
        waitFor("Nothing found for “football”.")
        grandma.assertIsSelected()

        compose.onNodeWithContentDescription("Clear").performClick()
        // The keyboard can leave the matching conversation below the fold.
        val soup = hasText("Chip test soup recipe", substring = true)
        compose.waitUntil(5_000) { runCatching { compose.onNode(hasScrollToNodeAction()).performScrollToNode(soup) }.isSuccess }
        compose.onNode(soup).performClick()
        waitFor("Share")
        compose.onNodeWithText("Back").performClick()
        waitFor("Chip test soup recipe")
        compose.onNodeWithText("Chip test football scores", substring = true).assertDoesNotExist()

        grandma.performClick()
        waitFor("Chip test football scores")
        grandma.assertIsNotSelected()
    }

    @Test
    fun aChosenNameWhoseLastConversationWasDeletedLetsGoInsteadOfHidingEveryConversation() {
        seed("Chip gone soup recipe" to "Grandma Gone")
        seed("Chip gone other talk" to null)
        compose.onNodeWithText("History").performClick()
        waitFor("Chip gone other talk")
        compose.onNode(hasTestTag("speakerChip:Grandma Gone")).performClick()
        compose.onNodeWithText("Chip gone other talk", substring = true).assertDoesNotExist()

        compose.onNodeWithText("Chip gone soup recipe", substring = true).performClick()
        waitFor("Share")
        compose.onNodeWithText("Delete").performClick()
        compose.onNode(hasText("Delete") and hasAnyAncestor(isDialog())).performClick()
        waitFor("Chip gone other talk")
        compose.onNode(hasTestTag("speakerChip:Grandma Gone")).assertDoesNotExist()
        compose.onNodeWithText("No conversations with", substring = true).assertDoesNotExist()
    }

    @Test
    fun aSearchResultOpensAtTheFirstLineThatMatchedAndStepsToTheNext() {
        val lines = (1..60).map { "Filler line number $it" to null as String? }.toMutableList()
        lines[0] = "The very first line" to null
        lines[20] = "The dentist said Thursday" to null
        lines[50] = "Remind me about the dentist" to null
        seed(*lines.toTypedArray())
        compose.onNodeWithText("History").performClick()
        waitFor("Search what was said")
        compose.onNodeWithText("Search what was said").performTextInput("dentist")
        waitFor("The dentist said Thursday")
        compose.onNodeWithText("The dentist said Thursday", substring = true).performClick()

        compose.waitUntil(5_000) { shownLine("The dentist said Thursday") }
        assertFalse(shownLine("The very first line"))
        assertFalse(shownLine("Remind me about the dentist"))
        compose.onNodeWithContentDescription("The dentist said Thursday", substring = true)
            .assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "Contains what you searched for"))

        waitFor("Next match (1 of 2)")
        val next = compose.onNodeWithText("Next match (1 of 2)").assertIsDisplayed()
        assertTrue(next.getUnclippedBoundsInRoot().top <= compose.onNodeWithText("Share").getUnclippedBoundsInRoot().top)
        next.performClick()
        compose.waitUntil(5_000) { shownLine("Remind me about the dentist") }
        compose.onNodeWithText("Next match (2 of 2)").assertExists()
        val previous = compose.onNodeWithContentDescription("Previous match").assertIsDisplayed()
        previous.performClick()
        compose.waitUntil(5_000) { shownLine("The dentist said Thursday") }
        compose.onNodeWithText("Next match (1 of 2)").assertExists()
        previous.performClick()
        compose.waitUntil(5_000) { shownLine("Remind me about the dentist") }
        compose.onNodeWithText("Next match (2 of 2)").assertExists()

        turnThePhone()
        waitFor("Next match (")
        compose.onNodeWithText("Next match (2 of 2)").assertIsDisplayed()
        assertTrue(shownLine("Remind me about the dentist"))
    }

    @Test
    fun numbersMentionedGathersTheTimesAtTheTopAndATapLeadsToWhereItWasSaid() {
        val lines = (1..40).map { "Nice weather we are having" to null as String? }.toMutableList()
        lines[35] = "Come back at 10:30 on Sunday" to null
        seed(*lines.toTypedArray())
        compose.onNodeWithText("History").performClick()
        waitFor("Nice weather we are having")
        compose.onNodeWithText("Nice weather we are having", substring = true).performClick()

        openSection("Numbers mentioned")
        assertFalse(shownLine("Come back at 10:30 on Sunday"))
        val target = numberShortcut and hasText("Come back at 10:30", substring = true)
        compose.onNode(hasScrollToNodeAction()).performScrollToNode(target)
        val shortcut = compose.onNode(target)
        assertEquals("Jump to this line in the conversation", shortcut.fetchSemanticsNode().config[SemanticsActions.OnClick].label)
        shortcut.performClick()
        compose.waitUntil(5_000) { shownLine("Come back at 10:30 on Sunday") }
    }

    @Test
    fun aNumberRowIsReadAndLaidOutInTheLanguageItsLineWasHeardIn() {
        assumeTrue(Locale.getDefault().language == "en")
        val startedAt = System.currentTimeMillis() / 1_000.0 - 60
        val record = TranscriptSessionRecord(
            startedAt = startedAt,
            endedAt = startedAt + 30,
            engine = TranscriptionEngineKind.HomeServer,
            modelVariant = "home server",
            inputName = null,
            segments = listOf("Row language 11:15" to "en", "בשעה 10:30" to "he", "10:45" to "he").mapIndexed { index, (text, language) ->
                SavedSegment(UUID.randomUUID(), text, null, null, startedAt + index, true, languageCode = language)
            },
            languageCode = "en",
        )
        store.save(record)
        seeded += record.id
        compose.onNodeWithText("History").performClick()
        waitFor("Row language 11:15")
        compose.onNodeWithText("Row language 11:15", substring = true).performClick()
        waitFor("Numbers mentioned")

        fun row(words: String) = compose.onNode(hasText(words, substring = true) and hasAnyAncestor(hasClickAction()), useUnmergedTree = true).fetchSemanticsNode()
        fun languages(words: String) = row(words).config[SemanticsProperties.Text].single().spanStyles.mapNotNull { it.item.localeList?.firstOrNull()?.language }
        assertEquals(listOf("he"), languages("10:30"))
        assertEquals(listOf("he"), languages("10:45"))
        assertTrue(languages("11:15").isEmpty())
        assertTrue(row("10:30").boundsInRoot.left > row("11:15").boundsInRoot.left)
    }

    // A jump only scrolled: a line near the end hardly moved the list, it
    // was not marked, and the screen reader stayed on the button.
    @Test
    fun aJumpToANumberMentionedOrTheNextMatchSaysTheLineItLandedOnAndMarksIt() {
        val lines = (1..40).map { "Landing test nice weather" to null as String? }.toMutableList()
        lines[0] = "Landing test opening line" to null
        lines[30] = "Landing test the dentist at 10:30 on Sunday" to null
        lines[36] = "Landing test call the dentist back" to null
        seed(*lines.toTypedArray())
        app.settings.change { it.display = it.display.copy(theme = DisplayPreferences.Theme.Dark, markUncertainLines = false) }
        val announced = CopyOnWriteArrayList<String>()
        val announceBefore = ScreenReader.announce
        ScreenReader.announce = { _, text -> announced += text }
        try {
            compose.onNodeWithText("History").performClick()
            waitFor("Landing test opening line")
            compose.onNodeWithText("Landing test opening line", substring = true).performClick()
            waitFor("Numbers mentioned")
            compose.onNode(hasText("at 10:30 on Sunday", substring = true) and hasClickAction()).assertIsDisplayed().performClick()
            compose.waitUntil(5_000) { shownLine("Landing test the dentist at 10:30") }
            compose.waitUntil(5_000) { spoken("Landing test the dentist at 10:30") in announced }
            compose.waitUntil(5_000) { highlighted("Landing test the dentist at 10:30") }

            compose.onNodeWithText("Back").performClick()
            waitFor("Search what was said")
            compose.onNodeWithText("Search what was said").performTextInput("dentist")
            waitFor("Landing test the dentist at 10:30 on Sunday")
            compose.onNodeWithText("Landing test the dentist at 10:30 on Sunday", substring = true).performClick()
            waitFor("Next match (1 of 2)")
            compose.onNodeWithText("Next match (1 of 2)").performClick()
            compose.waitUntil(5_000) { shownLine("Landing test call the dentist back") }
            compose.waitUntil(5_000) { spoken("Landing test call the dentist back") in announced }
        } finally {
            ScreenReader.announce = announceBefore
        }
    }

    // TalkBack cuts off what it is saying for the next announcement, so
    // the line a jump landed on must not talk over a smoke alarm just said.
    @Test
    fun aJumpRightAfterASafetyAlertWaitsForTheAlertsHoldBeforeSayingTheLine() {
        val lines = (1..40).map { "Hold test nice weather" to null as String? }.toMutableList()
        lines[0] = "Hold test opening line" to null
        lines[30] = "Hold test the dentist at 10:30 on Sunday" to null
        seed(*lines.toTypedArray())
        val announced = CopyOnWriteArrayList<Pair<String, Long>>()
        val announceBefore = ScreenReader.announce
        ScreenReader.announce = { _, text -> announced += text to android.os.SystemClock.elapsedRealtime() }
        try {
            compose.onNodeWithText("History").performClick()
            waitFor("Hold test opening line")
            compose.onNodeWithText("Hold test opening line", substring = true).performClick()
            waitFor("Numbers mentioned")
            AnnouncementHold.holdFor(3_000)
            val holdEnds = AnnouncementHold.heldUntil
            compose.onNode(hasText("at 10:30 on Sunday", substring = true) and hasClickAction()).performClick()
            compose.waitUntil(8_000) { announced.any { it.first.contains("Hold test the dentist at 10:30") } }
            val saidAt = announced.first { it.first.contains("Hold test the dentist at 10:30") }.second
            assertTrue("said ${holdEnds - saidAt} ms before the safety alert's hold ended", saidAt >= holdEnds)
        } finally {
            ScreenReader.announce = announceBefore
            AnnouncementHold.heldUntil = 0L
        }
    }

    private fun spoken(text: String) =
        compose.onNodeWithContentDescription(text, substring = true).fetchSemanticsNode().config[SemanticsProperties.ContentDescription].single()

    // A saved line looks like plain text and a tap does nothing; only a hold opens its menu.
    @Test
    fun anOpenedConversationSaysALineCanBeHeldToStarCopyOrFixAWord() {
        seed("Hold hint test good morning" to null)
        compose.onNodeWithText("History").performClick()
        waitFor("Hold hint test good morning")
        compose.onNodeWithText("Hold hint test good morning", substring = true).performClick()
        waitFor("Press and hold a line to mark it as important, copy it or fix a word.")
    }

    // Save closed the dialog as if it had worked, and the line stayed as it was.
    @Test
    fun fixAWordKeepsSaveOffAndSaysSoWhenTheTypedWordIsNotInTheLine() {
        openFixAWord("Fixing test I spoke with Shera yesterday")
        fixField(0).performTextInput("zzzz")
        fixField(1).performTextInput("Avi")
        compose.onNode(hasText("Save") and hasAnyAncestor(isDialog())).assertIsNotEnabled()
        compose.onNodeWithText("This word is not in the line").assertExists()
        fixField(0).performTextClearance()
        fixField(0).performTextInput("Shera")
        compose.onNodeWithText("This word is not in the line").assertDoesNotExist()
        compose.onNode(hasText("Save") and hasAnyAncestor(isDialog())).assertIsEnabled()
    }

    // The first box read as "type what was heard", and the right word typed
    // there un-picked the tapped one with no word of why Save stayed off.
    @Test
    fun fixAWordNamesTheFirstBoxForTheWrongWordAndAsksForTheRightOneOnceAWordIsTapped() {
        openFixAWord("Nudge test I spoke with Shera yesterday")
        fixField(0).assert(hasText("Or type the wrong word"))
        compose.onNodeWithText("Now type how it should be written").assertDoesNotExist()
        compose.onNode(hasContentDescription("Shera") and hasAnyAncestor(isDialog())).performClick()
        compose.onNodeWithText("Now type how it should be written").assertExists()
        fixField(1).performTextInput("Shira")
        compose.onNodeWithText("Now type how it should be written").assertDoesNotExist()
    }

    // A conversation that couldn't be read just now said the line changed
    // or was gone, though the line was fine and trying again could help.
    @Test
    fun fixAWordSaysToTryAgainWhenTheConversationCannotBeReadJustNowAndSavesWhenTriedAgain() {
        openFixAWord("Unreadable test I spoke with Shera yesterday")
        val id = seeded.last()
        val file = File(app.filesDir, CaptionSession.HISTORY_FOLDER).listFiles()!!.single { it.name.equals("$id.json", ignoreCase = true) }
        compose.onNode(hasContentDescription("Shera") and hasAnyAncestor(isDialog())).performClick()
        fixField(1).performTextInput("Shira")
        assertTrue(file.setReadable(false, false))
        try {
            compose.onNode(hasText("Save") and hasAnyAncestor(isDialog())).performClick()
            waitFor("The conversation couldn’t be read just now, so the fix was not saved. Try again in a moment.")
        } finally {
            file.setReadable(true)
        }
        compose.onNodeWithText("The line changed or is gone, so the fix was not saved.").assertDoesNotExist()
        compose.onNode(hasText("Save") and hasAnyAncestor(isDialog())).performClick()
        compose.waitUntil(5_000) { compose.onAllNodesWithText("Tap the words that came out wrong").fetchSemanticsNodes().isEmpty() }
        assertEquals("Unreadable test I spoke with Shira yesterday", store.load(id)?.segments?.single()?.text)
    }

    private fun openFixAWord(line: String) {
        seed(line to null)
        compose.onNodeWithText("History").performClick()
        waitFor(line)
        compose.onNodeWithText(line, substring = true).performClick()
        compose.waitUntil(5_000) { shownLine(line) }
        val fix = compose.onNodeWithContentDescription(line, substring = true).fetchSemanticsNode().config[SemanticsActions.CustomActions].single { it.label == "Fix a word" }
        compose.runOnUiThread { fix.action() }
        waitFor("Tap the words that came out wrong")
    }

    private fun fixField(index: Int) = compose.onAllNodes(hasSetTextAction() and hasAnyAncestor(isDialog()))[index]

    // The conversation still being captioned is read again every twenty
    // seconds, and its newest line, saved while it is still being said, can
    // come back shorter. With its last word picked in Fix a word, the next
    // redraw threw and the app closed, and the captions and sound alerts
    // stopped with it. The dialog now keeps the words it opened with, and a
    // fix of a word the line no longer has is refused, not taken as done.
    @Test
    fun fixAWordKeepsItsWordsWhileTheNewestLineComesBackShorterAndSaysAFixOfAWordNoLongerThereWasNotSaved() {
        val conversation = NewestLineConversation("we will meet at the station at nine and then go home")
        compose.runOnUiThread {
            compose.activity.setContent {
                ConversationScreen(conversation, conversation.id, query = "", marksUncertain = false, emphasizeNumbers = false, captionSize = 18.0, onClose = {}, languageCode = "en")
            }
        }
        compose.waitUntil(5_000) { shownLine("then go home") }
        val fix = compose.onNodeWithContentDescription("then go home", substring = true).fetchSemanticsNode().config[SemanticsActions.CustomActions].single { it.label == "Fix a word" }
        compose.runOnUiThread { fix.action() }
        waitFor("Tap the words that came out wrong")
        val home = compose.onNode(hasContentDescription("home") and hasAnyAncestor(isDialog()))
        home.performClick()
        home.assertIsSelected()

        val loads = conversation.loads.get()
        conversation.text = "we will meet at the station"
        compose.mainClock.advanceTimeBy(21_000)
        compose.waitUntil(10_000) { conversation.loads.get() > loads }
        compose.waitUntil(5_000) { compose.onAllNodesWithContentDescription("then go home", substring = true).fetchSemanticsNodes().isEmpty() }

        home.assertIsSelected()
        fixField(1).performTextInput("Rome")
        compose.onNode(hasText("Save") and hasAnyAncestor(isDialog())).performClick()
        waitFor("The line changed or is gone, so the fix was not saved.")
        compose.onNodeWithText("Tap the words that came out wrong").assertExists()
        assertEquals(listOf("home"), conversation.tried.toList())
        assertTrue(conversation.kept.isEmpty())
    }

    private class NewestLineConversation(@Volatile var text: String) : SavedConversations {
        val id: UUID = UUID.randomUUID()
        private val line = UUID.randomUUID()
        private val startedAt = System.currentTimeMillis() / 1_000.0 - 60
        val loads = AtomicInteger()
        val tried = CopyOnWriteArrayList<String>()
        val kept = CopyOnWriteArrayList<String>()

        override fun load(id: UUID) = TranscriptSessionRecord(
            id = this.id,
            startedAt = startedAt,
            engine = TranscriptionEngineKind.HomeServer,
            modelVariant = "home server",
            inputName = null,
            segments = listOf(SavedSegment(line, text, null, null, startedAt, false)),
        ).also { loads.incrementAndGet() }

        override fun isCurrent(id: UUID) = true

        override fun fixLine(sessionID: UUID, segmentID: UUID, heard: String, written: String): WordFixResult {
            tried += heard
            val fixed = WordFixes.apply(listOf(WordFix(heard, written)), text)
            if (fixed == text) return WordFixResult.LineChanged
            text = fixed
            return WordFixResult.Saved
        }

        override fun saveWordFix(heard: String, written: String, everyTime: Boolean) {
            kept += heard
        }

        override fun wordFixes() = emptyList<WordFix>()
        override fun opened(id: UUID) {}
        override fun doneWith(id: UUID) {}
        override fun list() = emptyList<TranscriptSessionSummary>()
        override fun search(query: String) = emptyList<TranscriptSessionSummary>()
        override fun starredLines() = emptyList<StarredLine>()
        override fun sizeOnDisk() = 0L
        override val lastSaveFailure: String? = null
        override fun delete(id: UUID) {}
        override fun deleteAll() {}
        override fun rename(id: UUID, title: String) = false
        override fun toggleStar(sessionID: UUID, segmentID: UUID, to: Boolean?): Boolean? = null
        override fun switchSaving(on: Boolean) {}
        override suspend fun keepFor(retention: HistoryRetention) {}
    }

    // History saves a fix off the main thread. A fix held here stays under
    // way until the test lets it go, then answers as it was told to, or
    // fixes the line.
    private class FixingConversation(vararg said: String) : SavedConversations {
        val id: UUID = UUID.randomUUID()
        private val lines = said.map { UUID.randomUUID() }
        private val texts = ConcurrentHashMap(lines.zip(said).toMap())
        private val held = ConcurrentHashMap<UUID, Pair<CountDownLatch, WordFixResult?>>()
        private val startedAt = System.currentTimeMillis() / 1_000.0 - 60
        val tried = CopyOnWriteArrayList<String>()
        val answered = AtomicInteger()
        val gates = CopyOnWriteArrayList<CountDownLatch>()

        fun text(line: Int): String = texts.getValue(lines[line])

        fun hold(line: Int, answer: WordFixResult? = null): CountDownLatch =
            CountDownLatch(1).also {
                held[lines[line]] = it to answer
                gates += it
            }

        private val nextReading = AtomicReference<CountDownLatch?>()
        val readingsHeld = AtomicInteger()

        fun holdTheNextReading(): CountDownLatch = CountDownLatch(1).also {
            gates += it
            nextReading.set(it)
        }

        override fun load(id: UUID): TranscriptSessionRecord {
            nextReading.getAndSet(null)?.let {
                readingsHeld.incrementAndGet()
                it.await(20, TimeUnit.SECONDS)
            }
            return TranscriptSessionRecord(
                id = this.id,
                startedAt = startedAt,
                endedAt = startedAt + 30,
                engine = TranscriptionEngineKind.HomeServer,
                modelVariant = "home server",
                inputName = null,
                segments = lines.mapIndexed { index, line -> SavedSegment(line, texts.getValue(line), null, null, startedAt + index, true) },
            )
        }

        override fun isCurrent(id: UUID) = false

        override fun fixLine(sessionID: UUID, segmentID: UUID, heard: String, written: String): WordFixResult {
            tried += heard
            val (gate, answer) = held.remove(segmentID) ?: (null to null)
            try {
                gate?.await(20, TimeUnit.SECONDS)
                if (answer != null) return answer
                val text = texts.getValue(segmentID)
                val fixed = WordFixes.apply(listOf(WordFix(heard, written)), text)
                if (fixed == text) return WordFixResult.LineChanged
                texts[segmentID] = fixed
                return WordFixResult.Saved
            } finally {
                answered.incrementAndGet()
            }
        }

        override fun saveWordFix(heard: String, written: String, everyTime: Boolean) {}
        override fun wordFixes() = emptyList<WordFix>()
        override fun opened(id: UUID) {}
        override fun doneWith(id: UUID) {}
        override fun list() = emptyList<TranscriptSessionSummary>()
        override fun search(query: String) = emptyList<TranscriptSessionSummary>()
        override fun starredLines() = emptyList<StarredLine>()
        override fun sizeOnDisk() = 0L
        override val lastSaveFailure: String? = null
        override fun delete(id: UUID) {}
        override fun deleteAll() {}
        override fun rename(id: UUID, title: String) = false
        var starGate: CountDownLatch? = null
        val starsTried = AtomicInteger()

        override fun toggleStar(sessionID: UUID, segmentID: UUID, to: Boolean?): Boolean? {
            starsTried.incrementAndGet()
            starGate?.await(20, TimeUnit.SECONDS)
            return null
        }
        override fun switchSaving(on: Boolean) {}
        override suspend fun keepFor(retention: HistoryRetention) {}
    }

    // With [turning], the screen closed and shown again by [open] keeps what
    // it saved, as when the phone turns.
    private fun showFixing(conversation: FixingConversation, query: String = "", open: MutableState<Boolean> = mutableStateOf(true), turning: Boolean = false) {
        compose.runOnUiThread {
            compose.activity.setContent {
                val kept = rememberSaveableStateHolder()
                val screen: @Composable () -> Unit = {
                    ConversationScreen(conversation, conversation.id, query = query, marksUncertain = false, emphasizeNumbers = false, captionSize = 18.0, onClose = {}, languageCode = "en")
                }
                when {
                    !open.value -> {}
                    turning -> kept.SaveableStateProvider("screen", screen)
                    else -> screen()
                }
            }
        }
    }

    private fun turnTheScreen(open: MutableState<Boolean>) {
        compose.runOnUiThread { open.value = false }
        compose.waitForIdle()
        compose.runOnUiThread { open.value = true }
        compose.waitForIdle()
    }

    // The phone turned while a fix was still being saved: the fix went
    // through, but its answer came back to the screen that had gone, and
    // the dialog opened again on the new one as if nothing had been saved.
    @Test
    fun aFixSavedAsThePhoneTurnsClosesItsDialogOnTheNewScreen() {
        val conversation = FixingConversation("Turned fix test I spoke with Shera yesterday")
        val first = conversation.hold(0)
        val open = mutableStateOf(true)
        try {
            showFixing(conversation, open = open, turning = true)
            openFixFor("Shera yesterday")
            saveFix("Shera", "Shira")
            compose.waitUntil(5_000) { conversation.tried.toList() == listOf("Shera") }
            turnTheScreen(open)
            compose.waitUntil(5_000) { fixDialogOpen() }
            first.countDown()
            letTheAnswerArrive(conversation, 1)
            compose.waitUntil(5_000) { !fixDialogOpen() }
            compose.waitUntil(5_000) { shownLine("Turned fix test I spoke with Shira yesterday") }
        } finally {
            conversation.gates.forEach { it.countDown() }
        }
    }

    // The phone turned after the fix went through, while the screen was
    // still reading the conversation back: the answer had been taken, and
    // the dialog opened again on the new screen with the old words.
    @Test
    fun aPhoneTurnedWhileASavedFixIsReadBackStillClosesItsDialog() {
        val conversation = FixingConversation("Read back test I spoke with Shera yesterday")
        val first = conversation.hold(0)
        val open = mutableStateOf(true)
        try {
            showFixing(conversation, open = open, turning = true)
            openFixFor("Shera yesterday")
            saveFix("Shera", "Shira")
            compose.waitUntil(5_000) { conversation.tried.toList() == listOf("Shera") }
            conversation.holdTheNextReading()
            first.countDown()
            compose.waitUntil(5_000) { conversation.readingsHeld.get() == 1 }
            turnTheScreen(open)
            compose.waitUntil(5_000) { shownLine("Read back test I spoke with Shira yesterday") && !fixDialogOpen() }
        } finally {
            conversation.gates.forEach { it.countDown() }
        }
    }

    // A star refused after the phone turned came back to the screen that had
    // gone: the new one never said the star wasn't changed.
    @Test
    fun aStarRefusedAsThePhoneTurnsIsSaidOnTheNewScreen() {
        val conversation = FixingConversation("Turned star test the pharmacy closes at nine")
        val gate = CountDownLatch(1).also { conversation.starGate = it; conversation.gates += it }
        val open = mutableStateOf(true)
        try {
            showFixing(conversation, open = open, turning = true)
            compose.waitUntil(5_000) { shownLine("Turned star test the pharmacy closes at nine") }
            compose.onNodeWithContentDescription("Turned star test the pharmacy closes at nine", substring = true).performTouchInput { longClick() }
            compose.onNodeWithText("Mark as important").performClick()
            compose.waitUntil(5_000) { conversation.starsTried.get() == 1 }
            turnTheScreen(open)
            gate.countDown()
            waitFor("The star wasn’t changed")
            compose.onNode(hasText("Close") and hasAnyAncestor(isDialog())).performClick()
            compose.waitUntil(5_000) { compose.onAllNodes(isDialog()).fetchSemanticsNodes().isEmpty() }
        } finally {
            conversation.gates.forEach { it.countDown() }
        }
    }

    private fun openSection(title: String) {
        compose.waitUntil(5_000) { compose.onAllNodesWithText(title).fetchSemanticsNodes().isNotEmpty() }
        val heading = compose.onNodeWithText(title)
        if (heading.fetchSemanticsNode().config.getOrNull(SemanticsActions.Expand) != null) {
            heading.performSemanticsAction(SemanticsActions.Expand)
        }
    }

    private fun openNaming() = openConversationAction("Name this conversation")

    private fun openConversationAction(label: String) {
        val action = hasText(label)
        val more = hasText("More")
        compose.waitUntil(5_000) { compose.onAllNodes(action or more).fetchSemanticsNodes().isNotEmpty() }
        if (compose.onAllNodes(action).fetchSemanticsNodes().isEmpty()) compose.onNode(more).performScrollTo().performClick()
        compose.onNode(action).performScrollTo().performClick()
    }

    private fun openFixFor(line: String) {
        compose.waitUntil(5_000) { shownLine(line) }
        val fix = compose.onNodeWithContentDescription(line, substring = true).fetchSemanticsNode().config[SemanticsActions.CustomActions].single { it.label == "Fix a word" }
        compose.runOnUiThread { fix.action() }
        waitFor("Tap the words that came out wrong")
    }

    private fun saveFix(wrong: String, right: String) {
        compose.onNode(hasContentDescription(wrong) and hasAnyAncestor(isDialog())).performClick()
        fixField(1).performTextInput(right)
        compose.onNode(hasText("Save") and hasAnyAncestor(isDialog())).performClick()
    }

    private fun fixDialogOpen() = compose.onAllNodesWithText("Tap the words that came out wrong").fetchSemanticsNodes().isNotEmpty()

    private fun cancelFix() {
        compose.onNode(hasText("Cancel") and hasAnyAncestor(isDialog())).performClick()
        compose.waitUntil(5_000) { !fixDialogOpen() }
    }

    // What comes back on the main thread after a fix is answered, given time
    // to arrive: a fix answers on its own, not on a tap.
    private fun letTheAnswerArrive(conversation: FixingConversation, answers: Int) {
        compose.waitUntil(5_000) { conversation.answered.get() == answers }
        Thread.sleep(500)
        compose.waitForIdle()
    }

    // A fix still being saved when its dialog was closed answered whatever
    // dialog was open when it was done: another line's dialog, opened
    // meanwhile, showed the old fix's "try again" though nothing had been
    // tried in it yet.
    @Test
    fun aFixAnsweredAfterItsDialogClosedSaysNothingInAnotherLinesDialog() {
        val conversation = FixingConversation("Closed fix test I spoke with Shera yesterday", "Closed fix test we meet Dan at nine")
        val first = conversation.hold(0, WordFixResult.Unreadable)
        try {
            showFixing(conversation)
            openFixFor("Shera yesterday")
            saveFix("Shera", "Shira")
            compose.waitUntil(5_000) { conversation.tried.toList() == listOf("Shera") }
            cancelFix()
            openFixFor("Dan at nine")
            first.countDown()
            letTheAnswerArrive(conversation, 1)

            compose.onNodeWithText("The conversation couldn’t be read just now", substring = true).assertDoesNotExist()
            assertTrue(fixDialogOpen())
            saveFix("Dan", "Dana")
            compose.waitUntil(5_000) { !fixDialogOpen() }
            assertEquals("Closed fix test we meet Dana at nine", conversation.text(1))
            assertEquals("Closed fix test I spoke with Shera yesterday", conversation.text(0))
        } finally {
            conversation.gates.forEach { it.countDown() }
        }
    }

    // A fix that went through after its dialog was closed and the same
    // line's dialog opened again closed the new one before anything was
    // chosen in it.
    @Test
    fun aFixThatGoesThroughAfterItsDialogClosedLeavesTheLinesNewDialogOpen() {
        val conversation = FixingConversation("Reopened fix test I spoke with Shera yesterday")
        val first = conversation.hold(0)
        try {
            showFixing(conversation)
            openFixFor("Shera yesterday")
            saveFix("Shera", "Shira")
            compose.waitUntil(5_000) { conversation.tried.toList() == listOf("Shera") }
            cancelFix()
            openFixFor("Shera yesterday")
            first.countDown()
            letTheAnswerArrive(conversation, 1)
            compose.waitUntil(5_000) { compose.onAllNodesWithContentDescription("Reopened fix test I spoke with Shira yesterday", substring = true).fetchSemanticsNodes().isNotEmpty() }
            compose.waitForIdle()

            assertTrue(fixDialogOpen())
        } finally {
            conversation.gates.forEach { it.countDown() }
        }
    }

    // While a fix from a closed dialog was still being saved, Save in the
    // next dialog did nothing: that fix was never tried.
    @Test
    fun saveInTheNextDialogWorksWhileAFixFromAClosedOneIsStillBeingSaved() {
        val conversation = FixingConversation("Waiting fix test I spoke with Shera yesterday", "Waiting fix test we meet Dan at nine")
        val first = conversation.hold(0)
        try {
            showFixing(conversation)
            openFixFor("Shera yesterday")
            saveFix("Shera", "Shira")
            compose.waitUntil(5_000) { conversation.tried.toList() == listOf("Shera") }
            cancelFix()
            openFixFor("Dan at nine")
            saveFix("Dan", "Dana")

            compose.waitUntil(5_000) { conversation.text(1) == "Waiting fix test we meet Dana at nine" }
            compose.waitUntil(5_000) { !fixDialogOpen() }
            first.countDown()
            letTheAnswerArrive(conversation, 2)
            compose.waitUntil(5_000) { shownLine("Waiting fix test I spoke with Shira yesterday") }
        } finally {
            conversation.gates.forEach { it.countDown() }
        }
    }

    // The dialog going away while its fix was still being saved, as when the
    // phone turns, told TalkBack "Line fixed" before anything was known, and
    // here the fix was then refused.
    @Test
    fun aFixStillBeingSavedSaysLineFixedOnlyOnceItHasGoneThrough() {
        val conversation = FixingConversation("Pending fix test I spoke with Shera yesterday")
        val first = conversation.hold(0, WordFixResult.Unreadable)
        val open = mutableStateOf(true)
        val readerBefore = ScreenReader.isOn
        val announceBefore = ScreenReader.announce
        val announced = CopyOnWriteArrayList<String>()
        try {
            ScreenReader.isOn = { true }
            ScreenReader.announce = { _, text -> announced += text }
            showFixing(conversation, open = open)
            openFixFor("Shera yesterday")
            saveFix("Shera", "Shira")
            compose.waitUntil(5_000) { conversation.tried.toList() == listOf("Shera") }
            compose.runOnUiThread { open.value = false }
            compose.waitUntil(5_000) { !fixDialogOpen() }
            first.countDown()
            letTheAnswerArrive(conversation, 1)
            assertEquals("said $announced", 0, announced.count { it == "Line fixed" })

            compose.runOnUiThread { open.value = true }
            openFixFor("Shera yesterday")
            saveFix("Shera", "Shira")
            compose.waitUntil(5_000) { "Line fixed" in announced }
            compose.waitUntil(5_000) { !fixDialogOpen() }
            compose.waitForIdle()
            assertEquals("said $announced", 1, announced.count { it == "Line fixed" })
            assertEquals("Pending fix test I spoke with Shira yesterday", conversation.text(0))
        } finally {
            conversation.gates.forEach { it.countDown() }
            ScreenReader.isOn = readerBefore
            ScreenReader.announce = announceBefore
        }
    }

    // Opened from a search, a fix of the word searched for on the last
    // match left the button on a match that was no longer there: "Next
    // match (3 of 2)".
    @Test
    fun aFixOfTheWordSearchedForKeepsNextMatchWithinTheMatchesLeft() {
        val conversation = FixingConversation("Search fix test aval came early", "Search fix test then aval left", "Search fix test and aval called back")
        showFixing(conversation, query = "aval")
        waitFor("Next match (1 of 3)")
        compose.onNodeWithText("Next match (1 of 3)").performClick()
        compose.onNodeWithText("Next match (2 of 3)").performClick()
        waitFor("Next match (3 of 3)")

        openFixFor("aval called back")
        saveFix("aval", "Avi")
        compose.waitUntil(5_000) { !fixDialogOpen() }
        compose.waitUntil(5_000) { shownLine("Search fix test and Avi called back") }
        compose.waitForIdle()

        compose.onNodeWithText("Next match (3 of 2)").assertDoesNotExist()
        compose.onNodeWithText("Next match (1 of 2)").assertExists()
        // The corrected match is gone. The first tap visits the first
        // remaining line, even if it is already within the viewport.
        val readerBefore = ScreenReader.isOn
        val announceBefore = ScreenReader.announce
        val announced = CopyOnWriteArrayList<String>()
        try {
            ScreenReader.isOn = { true }
            ScreenReader.announce = { _, text -> announced += text }
            compose.onNodeWithText("Next match (1 of 2)").performClick()
            compose.waitUntil(5_000) { announced.any { "Search fix test" in it } }
            assertTrue(announced.toString(), announced.any { "aval came early" in it })
            compose.onNodeWithText("Next match (1 of 2)").performClick()
            compose.onNodeWithText("Next match (2 of 2)").assertExists()
        } finally {
            ScreenReader.isOn = readerBefore
            ScreenReader.announce = announceBefore
        }
    }

    @Test
    fun aNumberMentionedCopiesFromItsRowWhichSaysWhenItMayHaveBeenMisheard() {
        app.settings.change { it.display = it.display.copy(markUncertainLines = true) }
        val startedAt = System.currentTimeMillis() / 1_000.0 - 60
        val record = TranscriptSessionRecord(
            startedAt = startedAt,
            endedAt = startedAt + 30,
            engine = TranscriptionEngineKind.HomeServer,
            modelVariant = "home server",
            inputName = null,
            segments = listOf(
                SavedSegment(UUID.randomUUID(), "Numbers row test at 10:30 on Sunday", null, null, startedAt, true, confidence = 0.05f),
                SavedSegment(UUID.randomUUID(), "Numbers row test bring 3 forms", null, null, startedAt + 5, true),
            ),
        )
        store.save(record)
        seeded += record.id
        compose.onNodeWithText("History").performClick()
        waitFor("Numbers row test at 10:30")
        compose.onNodeWithText("Numbers row test at 10:30", substring = true).performClick()
        waitFor("Numbers mentioned")
        val row = { text: String -> compose.onNode(hasText(text, substring = true) and hasClickAction()) }
        val unsure = "May not have been heard correctly."
        row("at 10:30 on Sunday").assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, unsure))
        // Said once, as on the iPhone: the question mark's own label is not read too.
        row("at 10:30 on Sunday").assert(SemanticsMatcher.keyNotDefined(SemanticsProperties.ContentDescription))
        row("bring 3 forms").assert(SemanticsMatcher.keyNotDefined(SemanticsProperties.StateDescription))

        val copy = row("bring 3 forms").fetchSemanticsNode().config[SemanticsActions.CustomActions].single { it.label == "Copy" }
        compose.runOnUiThread { copy.action() }
        compose.waitUntil(5_000) { copied() == CaptionLayout.copiedText("Numbers row test bring 3 forms") }
        compose.runOnUiThread { assertSensitiveClipboard("Copy") }
        row("at 10:30 on Sunday").performTouchInput { longClick() }
        compose.onNodeWithText("Copy").performClick()
        compose.waitUntil(5_000) { copied() == CaptionLayout.copiedText("Numbers row test at 10:30 on Sunday") }
        compose.runOnUiThread { assertSensitiveClipboard("Copy") }
    }

    @Test
    fun aSavedConversationOpensWithASummaryOfWhoSaidHowMuchAndTheTurns() {
        seed(
            "Summary test weather is lovely" to "Dana",
            "Yes it is lovely" to "Yossi",
            "Nice weather we are having" to "Dana",
            "Nice weather we are having" to "Dana",
        )
        compose.onNodeWithText("History").performClick()
        waitFor("Summary test weather is lovely")
        compose.onNodeWithText("Summary test weather is lovely", substring = true).performClick()

        openSection("Summary")
        compose.onNodeWithText("2 speakers", substring = true).assertExists()
        compose.onNodeWithText("19 words", substring = true).assertExists()
        compose.onNodeWithText("15 words · 79%").assertExists()
        compose.onNodeWithText("4 words · 21%").assertExists()
        compose.onNodeWithText("Speaking pace").assertExists()
        compose.onNode(hasText("Speaker turns") and hasText("3")).assertExists()
        compose.onNode(hasText("Longest turn") and hasText("Dana · 10 words")).assertExists()
    }

    @Test
    fun shareOffersTheWholeConversationAsTextAndSaysWhichLinesMayBeMisheard() {
        val startedAt = System.currentTimeMillis() / 1_000.0 - 60
        val record = TranscriptSessionRecord(
            startedAt = startedAt,
            endedAt = startedAt + 30,
            engine = TranscriptionEngineKind.HomeServer,
            modelVariant = "home server",
            inputName = null,
            segments = listOf(
                SavedSegment(UUID.randomUUID(), "Pharmacy test it closes at nine", "Dana", null, startedAt, true),
                SavedSegment(UUID.randomUUID(), "Pharmacy test two pills after dinner", null, null, startedAt + 5, true, confidence = 0.05f),
            ),
        )
        store.save(record)
        seeded += record.id
        val started = CopyOnWriteArrayList<Intent>()
        val sheet = startsHeldBack(started)
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        instrumentation.addMonitor(sheet)
        try {
            app.settings.change { it.display = it.display.copy(markUncertainLines = true) }
            compose.onNodeWithText("History").performClick()
            waitFor("Pharmacy test it closes")
            compose.onNodeWithText("Pharmacy test it closes", substring = true).performClick()
            compose.waitUntil(5_000) { shownLine("Pharmacy test two pills") }
            compose.onNodeWithText("Share").performClick()
            compose.waitUntil(5_000) { started.isNotEmpty() }
            val chooser = started.single()
            assertEquals(Intent.ACTION_CHOOSER, chooser.action)
            @Suppress("DEPRECATION")
            val send = chooser.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)!!
            assertEquals(Intent.ACTION_SEND, send.action)
            assertEquals("text/plain", send.type)
            assertEquals("Conversation from Ozen", send.getStringExtra(Intent.EXTRA_SUBJECT))
            val marked = send.getStringExtra(Intent.EXTRA_TEXT)!!
            assertEquals(TranscriptHistoryStore.exportText(record, ::offsetHere, marksUncertain = true), marked)
            assertTrue(marked, marked.contains("Dana: Pharmacy test it closes at nine"))
            assertTrue(marked, marked.contains("May not have been heard correctly. Pharmacy test two pills after dinner"))

            started.clear()
            app.settings.change { it.display = it.display.copy(markUncertainLines = false) }
            compose.waitForIdle()
            compose.onNodeWithText("Share").performClick()
            compose.waitUntil(5_000) { started.isNotEmpty() }
            @Suppress("DEPRECATION")
            val plain = started.single().getParcelableExtra<Intent>(Intent.EXTRA_INTENT)!!.getStringExtra(Intent.EXTRA_TEXT)!!
            assertFalse(plain, plain.contains("May not have been heard correctly"))
            assertTrue(plain, plain.contains("Pharmacy test two pills after dinner"))
        } finally {
            instrumentation.removeMonitor(sheet)
        }
    }

    private fun longConversation(opening: String): TranscriptSessionRecord {
        val startedAt = System.currentTimeMillis() / 1_000.0 - 3_600
        val record = TranscriptSessionRecord(
            startedAt = startedAt,
            endedAt = startedAt + 3_000,
            engine = TranscriptionEngineKind.HomeServer,
            modelVariant = "home server",
            inputName = null,
            segments = (0 until 1_000).map {
                val text = if (it == 0) opening else "A long lecture about the history of medicine and the pharmacy"
                SavedSegment(UUID.randomUUID(), text, null, null, startedAt + it * 3, true)
            },
        )
        store.save(record)
        seeded += record.id
        return record
    }

    private fun startsHeldBack(started: MutableList<Intent>) = object : Instrumentation.ActivityMonitor() {
        override fun onStartActivity(intent: Intent): Instrumentation.ActivityResult {
            started += intent
            return Instrumentation.ActivityResult(Activity.RESULT_CANCELED, null)
        }
    }

    private fun openAndShare(opening: String, started: List<Intent>) {
        compose.onNodeWithText("History").performClick()
        waitFor(opening)
        compose.onNodeWithText(opening, substring = true).performClick()
        // A thousand lines read by an app only just started: up to 18 s seen on a two-core emulator.
        compose.waitUntil(30_000) { compose.onAllNodesWithText("Share").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("Share").performClick()
        compose.waitUntil(10_000) { started.isNotEmpty() }
    }

    @Test
    fun shareAllConversationsSendsEverySavedConversationAsOneTextFileOldestFirst() {
        val now = System.currentTimeMillis() / 1_000.0
        seed("Share all test newer conversation" to "Dana", startedAt = now - 60)
        seed("Share all test older conversation" to null, startedAt = now - 7_200)
        val scratch = File(File(app.filesDir, CaptionSession.HISTORY_FOLDER), "scratch.json")
        val started = CopyOnWriteArrayList<Intent>()
        val sheet = startsHeldBack(started)
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        instrumentation.addMonitor(sheet)
        try {
            scratch.writeText("{}")
            app.settings.change { it.display = it.display.copy(markUncertainLines = true) }
            compose.onNodeWithText("History").performClick()
            waitFor("Share all test newer conversation")
            compose.onNodeWithText("Share all conversations").performClick()
            compose.waitUntil(5_000) { started.isNotEmpty() }
            val chooser = started.single()
            assertEquals(Intent.ACTION_CHOOSER, chooser.action)
            @Suppress("DEPRECATION")
            val send = chooser.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)!!
            assertEquals(Intent.ACTION_SEND, send.action)
            assertEquals("text/plain", send.type)
            assertNull(send.getStringExtra(Intent.EXTRA_TEXT))
            @Suppress("DEPRECATION")
            val file = send.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)!!
            assertEquals("content", file.scheme)
            assertTrue(send.flags and Intent.FLAG_GRANT_READ_URI_PERMISSION != 0)
            val everyRecord = store.listSummaries().mapNotNull { store.load(it.id) }
            val expected = TranscriptHistoryStore.exportAllText(everyRecord, ::offsetHere, marksUncertain = true)!!
            val bytes = app.contentResolver.openInputStream(file)!!.use { it.readBytes() }
            assertEquals(expected, bytes.toString(Charsets.UTF_8))
            assertTrue(expected, expected.startsWith("All conversations from Ozen\n\n"))
            assertTrue(expected, expected.indexOf("Share all test older conversation") < expected.indexOf("Share all test newer conversation"))
            assertTrue(expected, expected.contains("Dana: Share all test newer conversation"))
        } finally {
            scratch.delete()
            instrumentation.removeMonitor(sheet)
        }
    }

    private fun seedDamagedConversation(contents: String = "{}"): File {
        val folder = File(app.filesDir, CaptionSession.HISTORY_FOLDER)
        folder.mkdirs()
        val id = UUID.randomUUID()
        seeded += id
        return File(folder, id.toString().uppercase() + ".json").apply { writeText(contents) }
    }

    @Test
    fun historyReportsWhenEveryConversationIsDamaged() {
        store.listSummaries().forEach { store.delete(it.id) }
        val damaged = seedDamagedConversation("{")
        val unsupported = seedDamagedConversation()
        compose.onNodeWithText("History").performClick()
        waitFor("2 conversations could not be read")
        compose.onNodeWithText("2 conversations could not be read").assertIsDisplayed()
        compose.onNodeWithText("Share all conversations").assertDoesNotExist()
        compose.onNodeWithText("Delete all").assertIsEnabled().performClick()
        compose.onNodeWithText("Delete all saved conversations?").assertExists()
        compose.onNode(hasText("newer version", substring = true) and hasText("can’t be undone", substring = true) and hasAnyAncestor(isDialog())).assertExists()
        compose.onNode(hasText("Cancel") and hasAnyAncestor(isDialog())).performClick()
        compose.waitForIdle()
        assertEquals("{", damaged.readText())
        assertEquals("{}", unsupported.readText())

        compose.onNodeWithText("Delete all").performClick()
        compose.onNode(hasText("Delete all") and hasAnyAncestor(isDialog())).performClick()
        waitFor(HistoryTexts.emptyMessage("", app.settings.current.value.saveHistory))
        assertFalse(damaged.exists())
        assertFalse(unsupported.exists())
        compose.onNodeWithText("Delete all").assertIsNotEnabled()
    }

    @Test
    fun partialShareLeavesADismissibleCountInHistory() {
        seed("Readable conversation" to null)
        seedDamagedConversation()
        val started = CopyOnWriteArrayList<Intent>()
        val sheet = startsHeldBack(started)
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        instrumentation.addMonitor(sheet)
        try {
            compose.onNodeWithText("History").performClick()
            waitFor("Readable conversation")
            val warning = "1 conversation could not be read"
            compose.onNodeWithText(warning).assertDoesNotExist()
            compose.onNodeWithText("Share all conversations").performClick()
            compose.waitUntil(5_000) { started.isNotEmpty() }
            assertEquals(Intent.ACTION_CHOOSER, started.single().action)
            compose.onNodeWithText(warning).assertIsDisplayed()
            compose.onNodeWithTag("dismiss-export-notice").performClick()
            compose.onNodeWithText(warning).assertDoesNotExist()
            compose.onNodeWithText("Share all conversations").assertIsDisplayed()
        } finally {
            instrumentation.removeMonitor(sheet)
        }
    }

    @Test
    fun shareAllConversationsIsNotOfferedWhenNothingIsSaved() {
        // History on the test phone is test data: the delete-all test empties it too.
        store.listSummaries().forEach { store.delete(it.id) }
        compose.onNodeWithText("History").performClick()
        waitFor("Delete all")
        compose.onNodeWithText("Share all conversations").assertDoesNotExist()
    }

    @Test
    fun aShareWhoseFileCannotBeWrittenSaysThePhoneIsFullInsteadOfClosingTheApp() {
        val shared = runBlocking(Dispatchers.Main) { shareOrSayFull(app) { throw IOException("No space left on device") } }
        assertFalse(shared)
    }

    @Test
    fun aConversationTooLongForAChatMessageIsSharedAsATextFile() {
        val record = longConversation("Long share test opening")
        val started = CopyOnWriteArrayList<Intent>()
        val sheet = startsHeldBack(started)
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        instrumentation.addMonitor(sheet)
        try {
            openAndShare("Long share test opening", started)
            @Suppress("DEPRECATION")
            val send = started.single().getParcelableExtra<Intent>(Intent.EXTRA_INTENT)!!
            assertEquals(Intent.ACTION_SEND, send.action)
            assertEquals("text/plain", send.type)
            assertEquals("Conversation from Ozen", send.getStringExtra(Intent.EXTRA_SUBJECT))
            assertNull(send.getStringExtra(Intent.EXTRA_TEXT))
            @Suppress("DEPRECATION")
            val file = send.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)!!
            assertEquals("content", file.scheme)
            assertTrue(send.flags and Intent.FLAG_GRANT_READ_URI_PERMISSION != 0)
            assertEquals(file, send.clipData!!.getItemAt(0).uri)
            val expected = TranscriptHistoryStore.exportText(record, ::offsetHere, marksUncertain = app.settings.current.value.display.markUncertainLines)
            assertTrue(expected.length > 60_000)
            assertEquals(expected, app.contentResolver.openInputStream(file)!!.use { it.readBytes().toString(Charsets.UTF_8) })
        } finally {
            instrumentation.removeMonitor(sheet)
        }
    }

    @Test
    fun starredLinesTooLongForAChatMessageAreSharedAsATextFile() {
        val startedAt = System.currentTimeMillis() / 1_000.0 - 3_600
        val record = TranscriptSessionRecord(
            startedAt = startedAt,
            endedAt = startedAt + 3_000,
            engine = TranscriptionEngineKind.HomeServer,
            modelVariant = "home server",
            inputName = null,
            segments = (0 until 600).map {
                SavedSegment(UUID.randomUUID(), "Starred share test line $it about the history of medicine and the pharmacy", null, null, startedAt + it * 3, true, isStarred = true)
            },
        )
        store.save(record)
        seeded += record.id
        val started = CopyOnWriteArrayList<Intent>()
        val sheet = startsHeldBack(started)
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        instrumentation.addMonitor(sheet)
        try {
            compose.onNodeWithText("History").performClick()
            waitFor("Starred share test line 0")
            val total = store.listSummaries().sumOf { it.starredCount }
            compose.onNode(hasText("Starred lines") and hasText("$total")).performClick()
            waitFor("Share")
            compose.onNodeWithText("Share").performClick()
            compose.waitUntil(5_000) { started.isNotEmpty() }
            @Suppress("DEPRECATION")
            val send = started.single().getParcelableExtra<Intent>(Intent.EXTRA_INTENT)!!
            assertEquals("Starred lines from Ozen", send.getStringExtra(Intent.EXTRA_SUBJECT))
            assertNull(send.getStringExtra(Intent.EXTRA_TEXT))
            @Suppress("DEPRECATION")
            val file = send.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)!!
            assertTrue(send.flags and Intent.FLAG_GRANT_READ_URI_PERMISSION != 0)
            val shared = app.contentResolver.openInputStream(file)!!.use { it.readBytes().toString(Charsets.UTF_8) }
            assertTrue(shared.length > 50_000)
            assertTrue(shared.contains("Starred share test line 599 about the history"))
        } finally {
            instrumentation.removeMonitor(sheet)
        }
    }

    @Test
    fun starredLinesSharedOnAFullPhoneSayItInsteadOfClosingTheApp() {
        val startedAt = System.currentTimeMillis() / 1_000.0 - 3_600
        val record = TranscriptSessionRecord(
            startedAt = startedAt,
            endedAt = startedAt + 3_000,
            engine = TranscriptionEngineKind.HomeServer,
            modelVariant = "home server",
            inputName = null,
            segments = (0 until 800).map {
                SavedSegment(UUID.randomUUID(), "Full phone starred line $it about the history of medicine and the pharmacy", null, null, startedAt + it * 3, true, isStarred = true)
            },
        )
        store.save(record)
        seeded += record.id
        assertTrue(TranscriptHistoryStore.exportStarredText(store.starredLines().filter { it.sessionID == record.id }, ::offsetHere).length > 60_000)
        val started = CopyOnWriteArrayList<Intent>()
        val sheet = startsHeldBack(started)
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        // A plain file where the shared folder goes makes the file write fail,
        // as a full phone does.
        val blocked = File(app.cacheDir, CaptionSession.SHARED_FOLDER)
        try {
            compose.onNodeWithText("History").performClick()
            waitFor("Full phone starred line 0")
            val total = store.listSummaries().sumOf { it.starredCount }
            compose.onNode(hasText("Starred lines") and hasText("$total")).performClick()
            waitFor("Share")
            blocked.deleteRecursively()
            assertTrue(blocked.createNewFile())
            instrumentation.addMonitor(sheet)
            compose.onNodeWithText("Share").performClick()
            val until = System.currentTimeMillis() + 2_000
            compose.waitUntil(5_000) { System.currentTimeMillis() > until }
            assertEquals(emptyList<Intent>(), started.toList())
            compose.onNodeWithText("Starred lines").assertIsDisplayed()
            compose.onNodeWithText("Share").assertIsDisplayed()
        } finally {
            instrumentation.removeMonitor(sheet)
            blocked.delete()
        }
    }

    @Test
    fun deletingAConversationAlsoDeletesTheCopyLastSharedAsAFile() {
        File(app.cacheDir, CaptionSession.SHARED_FOLDER).deleteRecursively()
        val record = longConversation("Shared then deleted opening")
        val started = CopyOnWriteArrayList<Intent>()
        val sheet = startsHeldBack(started)
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        instrumentation.addMonitor(sheet)
        try {
            openAndShare("Shared then deleted opening", started)
            assertEquals(1, sharedCopies().size)

            compose.onNodeWithText("Delete").performClick()
            compose.onNode(hasText("Delete") and hasAnyAncestor(isDialog())).performClick()
            compose.waitUntil(5_000) { store.load(record.id) == null }
            // The record goes first and the shared copy a moment later, in the
            // same background delete: the conversation closes once both are gone.
            compose.waitUntil(5_000) { compose.onAllNodesWithText("Conversation").fetchSemanticsNodes().isEmpty() }
            assertEquals(emptyList<File>(), sharedCopies())
        } finally {
            instrumentation.removeMonitor(sheet)
        }
    }

    @Test
    fun deleteAllAsksFirstThenDeletesEverySavedConversationAndTheCaptionLinesAMarkedProblemKept() {
        val journal = SessionJournal(File(app.filesDir, CaptionSession.JOURNAL_FILE))
        val said = "  line (final, sure 0.88, 09:15:00): Delete all test, a line kept with a marked problem"
        val note = "delete all test: not a caption line"
        journal.append(note, System.currentTimeMillis() / 1_000.0)
        journal.append(said, System.currentTimeMillis() / 1_000.0)
        seed("Delete all test first" to null)
        seed("Delete all test second" to null)
        compose.onNodeWithText("History").performClick()
        waitFor("Delete all test second")
        compose.onNodeWithText("Delete all").performClick()
        compose.onNodeWithText("Delete all saved conversations?").assertExists()
        compose.onNode(hasText("starred line or a name", substring = true) and hasText("can’t be undone", substring = true) and hasAnyAncestor(isDialog())).assertExists()
        compose.onNode(hasText("Cancel") and hasAnyAncestor(isDialog())).performClick()
        compose.waitForIdle()
        assertEquals(2, seeded.count { store.load(it) != null })
        assertTrue(journal.entries().any { it.text == said })

        compose.onNodeWithText("Delete all").performClick()
        compose.onNode(hasText("Delete all") and hasAnyAncestor(isDialog())).performClick()
        compose.waitUntil(5_000) { store.listSummaries().isEmpty() }
        compose.waitUntil(5_000) { journal.entries().none { it.text == said } }
        assertTrue("delete all took the rest of the journal with it", journal.entries().any { it.text == note })
        compose.waitUntil(5_000) { compose.onAllNodesWithText("Delete all test", substring = true).fetchSemanticsNodes().isEmpty() }
        compose.onNodeWithText("Delete all").assertIsNotEnabled()
    }

    @Test
    fun aBlockedJournalKeepsHistoryAvailableUntilDeleteAllCanRetry() {
        val work = File(app.cacheDir, "journal-retry-${UUID.randomUUID()}")
        val journal = File(work, "journal.log")
        val history = File(work, "history")
        assertTrue(journal.mkdirs())
        val session = compose.runOnIdle {
            CaptionSession(
                app, app.settings, app.homeServerCode, app.cloudKeys,
                historyFolder = history, journalFile = journal, problemAudioFolder = File(work, "clips"),
            )
        }
        try {
            val now = System.currentTimeMillis() / 1_000.0
            val record = TranscriptSessionRecord(
                startedAt = now, endedAt = now, engine = TranscriptionEngineKind.HomeServer, modelVariant = null, inputName = null,
                segments = listOf(SavedSegment(UUID.randomUUID(), "Before retry", null, null, now, true)),
            )
            TranscriptHistoryStore(history).save(record)
            assertTrue(runCatching { session.savedConversations.deleteAll() }.exceptionOrNull() is IOException)
            assertEquals(listOf(record.id), session.savedConversations.list().map { it.id })

            assertTrue(journal.delete())
            val readable = SessionJournal(journal)
            readable.append("  line (1): marked", now)
            session.savedConversations.deleteAll()
            assertTrue(session.savedConversations.list().isEmpty())
            assertFalse(readable.entries().any { it.text.contains("  line (1): marked") })
        } finally {
            compose.runOnIdle { session.close() }
            work.deleteRecursively()
        }
    }

    @Test
    fun deleteAllReportsABlockedProblemClipAndCanRetryWithoutSavedConversations() {
        fun confirmDeleteAll() {
            compose.onNodeWithText("Delete all").assertIsEnabled().performClick()
            compose.onNode(hasText("Delete all") and hasAnyAncestor(isDialog())).performClick()
        }

        val clips = File(app.filesDir, CaptionSession.PROBLEM_AUDIO_FOLDER)
        val blocked = File(clips, "problem-${UUID.randomUUID()}.wav")
        val marker = File(blocked, "hold")
        val createdFolder = clips.mkdir()
        assertTrue(blocked.mkdir())
        try {
            assertTrue(marker.createNewFile())
            seed("Blocked clip retry test" to null)
            compose.onNodeWithText("History").performClick()
            waitFor("Blocked clip retry test")
            confirmDeleteAll()
            waitFor("Deletion failed")
            compose.onNode(hasText("Deletion failed") and hasAnyAncestor(isDialog())).assertIsDisplayed()
            assertTrue(marker.isFile)
            assertTrue(store.listSummaries().isEmpty())
            compose.onNode(hasText("Close") and hasAnyAncestor(isDialog())).performClick()
            waitFor(HistoryTexts.emptyMessage("", app.settings.current.value.saveHistory))
            compose.onNodeWithText("Delete all").assertIsEnabled()

            assertTrue(marker.delete())
            assertTrue(blocked.delete())
            assertTrue(blocked.createNewFile())
            confirmDeleteAll()
            compose.waitUntil(5_000) { !blocked.exists() }
            compose.waitUntil(5_000) {
                compose.onAllNodes(hasText("Delete all") and isNotEnabled()).fetchSemanticsNodes().isNotEmpty()
            }
            compose.onNodeWithText("Deletion failed").assertDoesNotExist()
            compose.onNodeWithText("Close").performClick()
            compose.onNodeWithText("History").performClick()
            waitFor(HistoryTexts.emptyMessage("", app.settings.current.value.saveHistory))
            compose.onNodeWithText("Delete all").assertIsNotEnabled()
        } finally {
            marker.delete()
            blocked.delete()
            if (createdFolder) clips.delete()
        }
    }

    @Test
    fun aConversationIsDeletedFromTheListByHoldingItOrByTheScreenReaderAfterAskingFirst() {
        val kept = seed("Row delete test kept" to null)
        val held = seed("Row delete test held" to null)
        val read = seed("Row delete test read" to null)
        compose.onNodeWithText("History").performClick()
        waitFor("Row delete test held")
        compose.onNodeWithText("Row delete test held", substring = true).performTouchInput { longClick() }
        compose.onNodeWithText("Delete").performClick()
        compose.onNodeWithText("Delete this conversation?").assertExists()
        compose.onNode(hasText("Row delete test held", substring = true) and hasAnyAncestor(isDialog())).assertExists()
        compose.onNode(hasText("Settings → Diagnostics", substring = true) and hasAnyAncestor(isDialog())).assertExists()
        compose.onNode(hasText("Cancel") and hasAnyAncestor(isDialog())).performClick()
        compose.waitForIdle()
        assertNotNull(store.load(held))

        compose.onNodeWithText("Row delete test held", substring = true).performTouchInput { longClick() }
        compose.onNodeWithText("Delete").performClick()
        compose.onNode(hasText("Delete") and hasAnyAncestor(isDialog())).performClick()
        compose.waitUntil(5_000) { store.load(held) == null }
        compose.waitUntil(5_000) { compose.onAllNodesWithText("Row delete test held", substring = true).fetchSemanticsNodes().isEmpty() }
        assertNotNull(store.load(kept))
        assertNotNull(store.load(read))

        val row = compose.onNode(hasText("Row delete test read", substring = true) and SemanticsMatcher.keyIsDefined(SemanticsActions.CustomActions)).fetchSemanticsNode()
        val delete = row.config[SemanticsActions.CustomActions].single { it.label == "Delete" }
        compose.runOnUiThread { delete.action() }
        compose.onNode(hasText("Delete") and hasAnyAncestor(isDialog())).performClick()
        compose.waitUntil(5_000) { store.load(read) == null }
        assertNotNull(store.load(kept))
    }

    @Test
    fun aDeletedConversationTakesTheSoundMarkedInItAndHistorySaysWhenItCannot() {
        val clips = ProblemAudioStore(File(app.filesDir, CaptionSession.PROBLEM_AUDIO_FOLDER))
        fun clip(minutesAgo: Long, of: UUID?) = clips.save(FloatArray(160) { 0.1f }, 16_000, Instant.now().minusSeconds(60 * minutesAgo), of)!!
        val marked = clip(1, seed("Marked sound test deleted" to null))
        val refused = clip(2, seed("Marked sound test refused" to null))
        val other = clip(3, seed("Marked sound test other" to null))
        val older = clip(4, null)
        fun delete(line: String) {
            waitFor(line)
            compose.onNodeWithText(line, substring = true).performTouchInput { longClick() }
            compose.onNodeWithText("Delete").performClick()
            compose.onNode(hasText("sound clips and caption lines from problems marked in this conversation", substring = true) and hasAnyAncestor(isDialog())).assertExists()
            compose.onNode(hasText("Delete") and hasAnyAncestor(isDialog())).performClick()
            compose.waitUntil(5_000) { compose.onAllNodesWithText(line, substring = true).fetchSemanticsNodes().isEmpty() }
        }
        try {
            assertTrue(refused.parentFile!!.setWritable(false))
            compose.onNodeWithText("History").performClick()
            delete("Marked sound test deleted")
            compose.waitUntil(5_000) { !marked.exists() }
            compose.onNodeWithText("Deletion failed").assertDoesNotExist()

            delete("Marked sound test refused")
            waitFor("Deletion failed")
            assertEquals(listOf(other.name, older.name), clips.clips().map { it.name })

            val leftFolder = clips.directory.listFiles()!!.single { it.name.startsWith("deleted-") }
            assertTrue(leftFolder.setWritable(true))
            delete("Marked sound test other")
            compose.waitUntil(5_000) { !leftFolder.exists() && !other.exists() }
            compose.waitUntil(5_000) { compose.onAllNodesWithText("Deletion failed").fetchSemanticsNodes().isEmpty() }
            assertEquals(listOf(older.name), clips.clips().map { it.name })
        } finally {
            clips.directory.walk().filter { it.isDirectory }.forEach { it.setWritable(true) }
            for (file in listOf(marked, refused, other)) file.parentFile!!.deleteRecursively()
            older.delete()
        }
    }

    @Test
    fun aNameGivenToAConversationIsListedFoundBySearchAndCanBeTakenAway() {
        val id = seed("Naming test opening line" to null)
        seed("Naming test other conversation" to null)
        compose.onNodeWithText("History").performClick()
        waitFor("Naming test opening line")
        compose.onNodeWithText("Naming test opening line", substring = true).performClick()
        openNaming()
        compose.onNodeWithText("Cancel").performClick()
        compose.waitForIdle()
        assertNull(store.load(id)!!.title)

        openNaming()
        compose.onNode(hasSetTextAction() and hasAnyAncestor(isDialog())).performTextInput("  Dentist visit ")
        compose.onNodeWithText("Save").performClick()
        compose.waitUntil(5_000) { store.load(id)?.title == "Dentist visit" }
        waitFor("Dentist visit")

        compose.onNodeWithText("Back").performClick()
        waitFor("Dentist visit")
        compose.onNodeWithText("Search what was said").performTextInput("dentist visit")
        // Both rows disappear while the search is running.
        val result = hasText("Dentist visit", substring = true) and hasClickAction() and hasSetTextAction().not()
        compose.waitUntil(5_000) {
            compose.onAllNodes(result).fetchSemanticsNodes().size == 1 &&
                compose.onAllNodesWithText("Naming test other conversation", substring = true).fetchSemanticsNodes().isEmpty()
        }
        compose.onNode(result).assertIsDisplayed().performClick()

        openNaming()
        compose.onNode(hasSetTextAction() and hasAnyAncestor(isDialog())).assert(hasText("Dentist visit"))
        compose.onNode(hasSetTextAction() and hasAnyAncestor(isDialog())).performTextClearance()
        compose.onNodeWithText("Save").performClick()
        compose.waitUntil(5_000) { store.load(id)?.title == null }
        compose.waitUntil(5_000) { compose.onAllNodesWithText("Dentist visit", substring = true).fetchSemanticsNodes().isEmpty() }
    }

    @Test
    fun aNameHistoryCannotSaveSaysSoAndTheConversationKeepsNone() {
        val id = seed("Unsaved name test opening line" to null)
        compose.onNodeWithText("History").performClick()
        waitFor("Unsaved name test opening line")
        compose.onNodeWithText("Unsaved name test opening line", substring = true).performClick()
        historyRefusingWrites {
            openNaming()
            compose.onNode(hasSetTextAction() and hasAnyAncestor(isDialog())).performTextInput("Dentist visit")
            compose.onNodeWithText("Save").performClick()
            waitFor("The name wasn’t saved")
            compose.onNode(hasText("Saving to History isn’t working right now. Try again in a moment.") and hasAnyAncestor(isDialog())).assertIsDisplayed()
        }
        compose.onNode(hasText("Close") and hasAnyAncestor(isDialog())).performClick()
        compose.waitUntil(5_000) { compose.onAllNodes(isDialog()).fetchSemanticsNodes().isEmpty() }
        assertNull(store.load(id)!!.title)
        assertTrue(compose.onAllNodesWithText("Dentist visit", substring = true).fetchSemanticsNodes().isEmpty())
    }

    @Test
    fun turningThePhoneKeepsTheConversationsNameBeingTyped() {
        val id = seed("Turning test opening line" to null)
        compose.onNodeWithText("History").performClick()
        waitFor("Turning test opening line")
        compose.onNodeWithText("Turning test opening line", substring = true).performClick()
        openNaming()
        compose.onNode(hasSetTextAction() and hasAnyAncestor(isDialog())).performTextInput("Eye doctor")
        val first = compose.activity
        compose.activityRule.scenario.recreate()
        compose.waitUntil(5_000) { first.isDestroyed }
        compose.waitForIdle()
        compose.onNode(hasSetTextAction() and hasAnyAncestor(isDialog())).assert(hasText("Eye doctor"))
        compose.onNodeWithText("Save").performClick()
        compose.waitUntil(5_000) { store.load(id)?.title == "Eye doctor" }
    }

    private fun deletionWarning(): String =
        compose.onAllNodesWithText("will be deleted now", substring = true).fetchSemanticsNodes()
            .joinToString { node -> node.config.getOrNull(SemanticsProperties.Text)?.joinToString { it.text }.orEmpty() }
            .ifEmpty { "(no warning text)" }

    private fun waitForText(text: String) = compose.waitUntil(10_000) {
        compose.onAllNodesWithText(text).fetchSemanticsNodes().isNotEmpty()
    }

    private fun turnThePhone() {
        val first = compose.activity
        compose.activityRule.scenario.recreate()
        compose.waitUntil(5_000) { first.isDestroyed }
        compose.waitForIdle()
    }

    @Test
    fun turningThePhoneKeepsTheDeleteAllQuestionOpen() {
        seed("Turning delete all line" to null)
        compose.onNodeWithText("History").performClick()
        waitFor("Turning delete all line")
        compose.onNodeWithText("Delete all").performClick()
        compose.onNodeWithText("Delete all saved conversations?").assertExists()
        turnThePhone()
        waitForText("Delete all saved conversations?")
        compose.onNodeWithText("Delete all saved conversations?").assertIsDisplayed()
        compose.onNode(hasText("Cancel") and hasAnyAncestor(isDialog())).performClick()
    }

    @Test
    fun turningThePhoneKeepsTheDeleteOneQuestionOpen() {
        seed("Turning delete one line" to null)
        compose.onNodeWithText("History").performClick()
        waitFor("Turning delete one line")
        compose.onNodeWithText("Turning delete one line", substring = true).performTouchInput { longClick() }
        compose.onNodeWithText("Delete").performClick()
        compose.onNodeWithText("Delete this conversation?").assertExists()
        turnThePhone()
        waitForText("Delete this conversation?")
        compose.onNodeWithText("Delete this conversation?").assertIsDisplayed()
        waitFor("Turning delete one line")
        compose.onNode(hasText("Cancel") and hasAnyAncestor(isDialog())).performClick()
    }

    @Test
    fun turningThePhoneKeepsTheShorterKeepingTimeQuestionOpen() {
        app.settings.change { it.historyRetention = HistoryRetention.Forever }
        val old = seed("Turning retention old line" to null, startedAt = System.currentTimeMillis() / 1_000.0 - 40 * 86_400)
        compose.onNodeWithText("History").performClick()
        waitFor("Automatic deletion")
        compose.onNodeWithText("Automatic deletion").performClick()
        compose.onNodeWithText("After a month").performClick()
        compose.onNodeWithText("Delete and continue this way").assertExists()
        turnThePhone()
        waitForText("Delete and continue this way")
        compose.onNodeWithText("Delete and continue this way").assertIsDisplayed()
        compose.onNode(hasText("Cancel") and hasAnyAncestor(isDialog())).performClick()
        assertEquals(HistoryRetention.Forever, app.settings.current.value.historyRetention)
        assertNotNull(store.load(old))
    }

    @Test
    fun turningThePhoneKeepsTheShorterKeepingTimeQuestionTrueAboutWhatConfirmingDeletes() {
        app.settings.change { it.historyRetention = HistoryRetention.Forever }
        // The warning counts every saved conversation older than a month, and
        // confirming deletes them all. One left by an earlier test, or already
        // on the phone, made it say 3 instead of these 2 in a run of every
        // device test.
        store.deleteConversations(inactiveBefore = HistoryRetention.Month.cutoff(System.currentTimeMillis() / 1_000.0)!!)
        val longAgo = System.currentTimeMillis() / 1_000.0 - 40 * 86_400
        val oldOne = seed("Rotating retention old one" to null, startedAt = longAgo)
        val oldTwo = seed("Rotating retention old two" to null, startedAt = longAgo - 60)
        val recent = seed("Rotating retention recent line" to null)
        repeat(400) { n -> seed(*Array(20) { "Rotating retention filler $n line $it" to null }) }
        compose.onNodeWithText("History").performClick()
        waitForText("Delete all")
        compose.waitUntil(10_000) { compose.onAllNodesWithText("Rotating retention filler", substring = true).fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("Automatic deletion").performClick()
        compose.onNodeWithText("After a month").performClick()
        compose.waitUntil(10_000) { compose.onAllNodesWithText("will be deleted now", substring = true).fetchSemanticsNodes().isNotEmpty() }
        assertEquals("2 old conversations will be deleted now", deletionWarning())
        turnThePhone()
        var firstSeen = ""
        compose.waitUntil(10_000) {
            val buttons = compose.onAllNodesWithText("Delete and continue this way").fetchSemanticsNodes()
            if (buttons.isNotEmpty() && firstSeen.isEmpty()) firstSeen = deletionWarning()
            buttons.isNotEmpty()
        }
        assertEquals("2 old conversations will be deleted now", firstSeen)
        compose.onNodeWithText("Delete and continue this way").performClick()
        compose.waitUntil(10_000) { store.load(oldOne) == null && store.load(oldTwo) == null }
        assertNotNull(store.load(recent))
        assertEquals(HistoryRetention.Month, app.settings.current.value.historyRetention)
    }

    @Test
    fun savedLinesSayWhichWereStarredAndWhichMayBeMisheardWhileTheMarksAreOn() {
        val startedAt = System.currentTimeMillis() / 1_000.0 - 60
        val record = TranscriptSessionRecord(
            startedAt = startedAt,
            endedAt = startedAt + 30,
            engine = TranscriptionEngineKind.HomeServer,
            modelVariant = "home server",
            inputName = null,
            segments = listOf(
                SavedSegment(UUID.randomUUID(), "Marks test two pills after dinner", null, null, startedAt, true, confidence = 0.05f),
                SavedSegment(UUID.randomUUID(), "Marks test call the pharmacy", null, null, startedAt + 5, true, isStarred = true, confidence = 0.95f),
            ),
        )
        store.save(record)
        seeded += record.id
        app.settings.change { it.display = it.display.copy(markUncertainLines = true) }
        compose.onNodeWithText("History").performClick()
        waitFor("Marks test two pills")
        compose.onNodeWithText("Marks test two pills", substring = true).performClick()
        compose.waitUntil(5_000) { shownLine("May not have been heard correctly. Marks test two pills after dinner") }
        compose.onNodeWithContentDescription("Marked as important. Marks test call the pharmacy", substring = true).assertExists()

        compose.onNodeWithText("Back").performClick()
        app.settings.change { it.display = it.display.copy(markUncertainLines = false) }
        waitFor("Marks test two pills")
        compose.onNodeWithText("Marks test two pills", substring = true).performClick()
        compose.waitUntil(5_000) { shownLine("Marks test two pills after dinner") }
        assertTrue(compose.onAllNodesWithContentDescription("May not have been heard", substring = true).fetchSemanticsNodes().isEmpty())
        compose.onNodeWithContentDescription("Marked as important. Marks test call the pharmacy", substring = true).assertExists()
    }

    @Test
    fun aSavedLineSitsOnTheSideItsOwnWordsReadFromWhateverTheAppsLanguage() {
        val spokenBefore = app.settings.current.value.languageCode
        // Saved lines grow with the captions. At the smallest caption size
        // they are at the body size and fill only part of the row, so the
        // middle of the ink shows which side a line starts from; a line that
        // fills more of the row has its middle nearer the centre.
        app.settings.change {
            it.languageCode = "en"
            it.display = it.display.copy(fontSize = DisplayPreferences.minimumFontSize)
        }
        try {
            linesOnTheirOwnSides()
        } finally {
            app.settings.change { it.languageCode = spokenBefore }
        }
    }

    private fun linesOnTheirOwnSides() {
        val english = "Side test how did you sleep"
        val hebrew = "בדיקת צד שלום לכולם"
        val digits = "4417 2209"
        val startedAt = System.currentTimeMillis() / 1_000.0 - 60
        val record = TranscriptSessionRecord(
            startedAt = startedAt,
            endedAt = startedAt + 30,
            engine = TranscriptionEngineKind.HomeServer,
            modelVariant = "home server",
            inputName = null,
            segments = listOf(
                SavedSegment(UUID.randomUUID(), english, null, null, startedAt, true, isStarred = true),
                SavedSegment(UUID.randomUUID(), hebrew, null, null, startedAt + 5, true, isStarred = true),
                SavedSegment(UUID.randomUUID(), digits, null, null, startedAt + 10, true, isStarred = true),
            ),
        )
        store.save(record)
        seeded += record.id
        compose.onNodeWithText("History").performClick()
        waitFor(english)
        compose.onNodeWithText(english, substring = true).performClick()
        // The numbers section arrives asynchronously and moves the lines.
        // Measure their bounds only after it has taken its place.
        waitFor("Numbers mentioned")
        compose.waitForIdle()
        compose.waitUntil(5_000) { shownLine(digits) }
        assertSides(english, hebrew, digits)

        compose.onNodeWithText("Back").performClick()
        waitFor(english)
        val total = store.listSummaries().sumOf { it.starredCount }
        compose.onNode(hasText("Starred lines") and hasText("$total")).performClick()
        compose.waitUntil(5_000) { shownLine(digits) }
        assertSides(english, hebrew, digits)
    }

    // Captions turned up to 64 for weak eyes, a saved line was read back at
    // the phone's body size, a quarter of that. The iPhone draws it at seven
    // tenths of the caption size, never below the body size.
    @Test
    fun starringAnUncertainEnglishLineKeepsItsLargeWordsInPlace() =
        checkUncertainStar("Meet me at the entrance after the train arrives", "en")

    @Test
    fun starringAnUncertainHebrewLineKeepsItsLargeWordsInPlace() =
        checkUncertainStar("ניפגש ליד הכניסה אחרי שהרכבת תגיע", "he")

    @Test
    fun aSingleStarJumpKeepsItsFullLabelAndTargetAtLargeText() {
        val target = "Meet me by the fountain"
        val conversation = RacingConversation(*(List(16) { "Keep walking past the station" } + target).toTypedArray())
        conversation.star(16)
        showLargeConversation(conversation, "en")
        val jump = compose.onNode(hasText(SearchMatches.starredTitle(0, 1, jumped = false)) and hasClickAction())
        val bounds = jump.assertIsDisplayed().getUnclippedBoundsInRoot()
        assertTrue(bounds.right - bounds.left >= 48.dp)
        assertTrue(bounds.bottom - bounds.top >= 48.dp)
        assertFalse(shownLine(target))
        jump.performClick()
        compose.waitUntil(5_000) { shownLine(target) }
        compose.onNode(hasText(SearchMatches.starredTitle(0, 1, jumped = true)) and hasClickAction()).assertIsDisplayed()
    }

    private fun showLargeConversation(conversation: RacingConversation, language: String) {
        compose.runOnUiThread {
            compose.activity.setContent {
                CompositionLocalProvider(LocalDensity provides Density(LocalDensity.current.density, fontScale = 1.5f)) {
                    ConversationScreen(
                        conversation, conversation.id, query = "", marksUncertain = true, emphasizeNumbers = false,
                        captionSize = DisplayPreferences.maximumFontSize, onClose = {}, languageCode = language,
                    )
                }
            }
        }
        waitFor(tr("סיכום", "Summary"))
    }

    private fun checkUncertainStar(words: String, language: String) {
        showLargeConversation(RacingConversation(words, confidence = 0.05f), language)
        compose.onNode(hasScrollToNodeAction()).performScrollToNode(spokenLine(words))
        val text = compose.onNode(
            hasText(words, substring = true) and SemanticsMatcher.keyIsDefined(SemanticsActions.GetTextLayoutResult),
            useUnmergedTree = true,
        )
        fun wrapping(): Pair<Int, List<Int>> {
            val results = mutableListOf<TextLayoutResult>()
            text.performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(results) }
            val layout = results.single()
            assertTrue(layout.lineCount > 1)
            return layout.layoutInput.constraints.maxWidth to (0 until layout.lineCount).map(layout::getLineStart)
        }
        val before = text.getUnclippedBoundsInRoot()
        val breaks = wrapping()
        val mark = tr("סימון כחשובה", "Mark as important")
        val remove = tr("הסרת הסימון", "Remove the star")
        val unsure = compose.onNodeWithContentDescription(tr("ייתכן שלא נשמעה נכון. ", "May not have been heard correctly. ").trim(), useUnmergedTree = true)
        val star = compose.onNodeWithContentDescription(tr("מסומנת כחשובה. ", "Marked as important. ").trim(), useUnmergedTree = true)
        unsure.assertExists()
        star.assertDoesNotExist()
        for ((action, next) in listOf(mark to remove, remove to mark)) {
            val toggle = lineNode(words).fetchSemanticsNode().config[SemanticsActions.CustomActions].single { it.label == action }
            compose.runOnUiThread { toggle.action() }
            compose.waitUntil(5_000) { lineNode(words).fetchSemanticsNode().config[SemanticsActions.CustomActions].any { it.label == next } }
            val after = text.getUnclippedBoundsInRoot()
            assertEquals(before.left, after.left)
            assertEquals(before.right, after.right)
            assertEquals(before.top, after.top)
            assertEquals(before.bottom, after.bottom)
            assertEquals(breaks, wrapping())
            unsure.assertExists()
            if (action == mark) {
                assertTrue(star.getUnclippedBoundsInRoot().bottom < unsure.getUnclippedBoundsInRoot().top)
            } else {
                star.assertDoesNotExist()
            }
        }
    }

    @Test
    fun aSavedLineGrowsWithTheCaptionSizeInItsConversationAndInStarredLines() {
        val said = "Size test please bring the blue folder"
        val startedAt = System.currentTimeMillis() / 1_000.0 - 60
        val record = TranscriptSessionRecord(
            startedAt = startedAt,
            endedAt = startedAt + 30,
            engine = TranscriptionEngineKind.HomeServer,
            modelVariant = "home server",
            inputName = null,
            segments = listOf(SavedSegment(UUID.randomUUID(), said, null, null, startedAt, true, isStarred = true)),
        )
        store.save(record)
        seeded += record.id
        app.settings.change { it.display = it.display.copy(fontSize = DisplayPreferences.minimumFontSize) }
        compose.onNodeWithText("History").performClick()
        waitFor(said)
        compose.onNodeWithText(said, substring = true).performClick()
        compose.waitUntil(5_000) { shownLine(said) }
        assertGrowsWithTheCaptions(said)

        app.settings.change { it.display = it.display.copy(fontSize = DisplayPreferences.minimumFontSize) }
        compose.onNodeWithText("Back").performClick()
        waitFor(said)
        val total = store.listSummaries().sumOf { it.starredCount }
        compose.onNode(hasText("Starred lines") and hasText("$total")).performClick()
        compose.waitUntil(5_000) { shownLine(said) }
        assertGrowsWithTheCaptions(said)
    }

    private fun assertGrowsWithTheCaptions(said: String) {
        val small = savedLineHeight(said, DisplayPreferences.minimumFontSize)
        val large = savedLineHeight(said, DisplayPreferences.maximumFontSize)
        val body = 16.0
        val grown = with(compose.density) { (DisplayPreferences.savedLineSize(DisplayPreferences.maximumFontSize, body) - body).sp.toPx() }
        assertTrue("the line is $small px tall with captions at 20 and $large px at 64; it should grow by at least $grown px", large - small >= grown)
    }

    private fun savedLineHeight(said: String, captionSize: Double): Int {
        app.settings.change { it.display = it.display.copy(fontSize = captionSize) }
        compose.waitForIdle()
        return compose.onNodeWithContentDescription(said, substring = true).fetchSemanticsNode().size.height
    }

    @Test
    fun aStarredLineOpenedFromStarredLinesIsReadOutOnArrival() {
        val target = "Arrival speech test take the pills twice a day"
        val startedAt = System.currentTimeMillis() / 1_000.0 - 600
        val record = TranscriptSessionRecord(
            startedAt = startedAt,
            endedAt = startedAt + 120,
            engine = TranscriptionEngineKind.HomeServer,
            modelVariant = "home server",
            inputName = null,
            segments = (0 until 40).map {
                SavedSegment(UUID.randomUUID(), if (it == 30) target else "Arrival speech filler line $it", null, null, startedAt + it * 3, true, isStarred = it == 30)
            },
        )
        store.save(record)
        seeded += record.id
        val announced = CopyOnWriteArrayList<String>()
        val announceBefore = ScreenReader.announce
        ScreenReader.announce = { _, text -> announced += text }
        try {
            compose.onNodeWithText("History").performClick()
            waitFor("Arrival speech filler line 0")
            val total = store.listSummaries().sumOf { it.starredCount }
            compose.onNode(hasText("Starred lines") and hasText("$total")).performClick()
            waitFor("Share")
            compose.onNode(hasScrollToNodeAction()).performScrollToNode(hasContentDescription(target, substring = true))
            compose.onNodeWithContentDescription(target, substring = true).performClick()
            compose.waitUntil(5_000) { shownLine(target) }
            compose.waitUntil(5_000) { announced.any { target in it } }

            val reading = "Arrival speech filler line 14"
            compose.onNode(hasScrollToNodeAction()).performScrollToNode(spokenLine(reading))
            assertTrue(shownLine(reading))
            assertFalse(shownLine(target))
            turnThePhone()
            waitForText("Share")
            assertTrue("The conversation lost its reading position", shownLine(reading))
            assertEquals("The starred line was read again", 1, announced.count { target in it })
        } finally {
            ScreenReader.announce = announceBefore
        }
    }

    @Test
    fun aHebrewLineReadOutOnArrivalAndAfterAJumpCarriesItsLanguage() {
        assumeTrue(Locale.getDefault().language == "en")
        val target = "בדיקת שפה לקחת את התרופה בשעה 10:30"
        val startedAt = System.currentTimeMillis() / 1_000.0 - 600
        val record = TranscriptSessionRecord(
            startedAt = startedAt,
            endedAt = startedAt + 120,
            engine = TranscriptionEngineKind.HomeServer,
            modelVariant = "home server",
            inputName = null,
            segments = (0 until 40).map {
                SavedSegment(UUID.randomUUID(), if (it == 30) target else if (it == 0) "Language arrival opening line" else "Language arrival filler line", null, null, startedAt + it * 3, true, isStarred = it == 30)
            },
        )
        store.save(record)
        seeded += record.id
        val said = CopyOnWriteArrayList<androidx.compose.ui.text.AnnotatedString>()
        val speakBefore = ScreenReader.speak
        val announceBefore = ScreenReader.announce
        ScreenReader.speak = { _, line -> said += line }
        ScreenReader.announce = { _, text -> said += androidx.compose.ui.text.AnnotatedString(text) }
        fun voices() = said.filter { target in it.text }.map { line ->
            line.spanStyles.map { line.text.substring(it.start, it.end) to it.item.localeList?.firstOrNull()?.language?.replace("iw", "he") }
        }
        try {
            compose.onNodeWithText("History").performClick()
            waitFor("Language arrival opening line")
            val total = store.listSummaries().sumOf { it.starredCount }
            compose.onNode(hasText("Starred lines") and hasText("$total")).performClick()
            waitFor("Share")
            compose.onNode(hasScrollToNodeAction()).performScrollToNode(hasText(target, substring = true) or hasContentDescription(target, substring = true))
            compose.onNode((hasText(target, substring = true) or hasContentDescription(target, substring = true)) and hasClickAction()).performClick()
            compose.waitUntil(8_000) { voices().isNotEmpty() }
            assertEquals("on arrival", listOf(target to "he"), voices().first())

            said.clear()
            compose.onNode(hasScrollToNodeAction()).performScrollToNode(hasText("Numbers mentioned"))
            val numberRow = (hasText("לקחת את התרופה", substring = true) or hasContentDescription("לקחת את התרופה", substring = true)) and hasClickAction()
            compose.onNode(hasScrollToNodeAction()).performScrollToNode(numberRow)
            compose.onNode(numberRow).performClick()
            compose.waitUntil(8_000) { voices().isNotEmpty() }
            assertEquals("after a jump", listOf(target to "he"), voices().first())
        } finally {
            ScreenReader.speak = speakBefore
            ScreenReader.announce = announceBefore
        }
    }

    @Test
    fun aStarTakenOffFromStarredLinesIsSaidToTheScreenReader() {
        val target = "Star off test the key is under the mat"
        val startedAt = System.currentTimeMillis() / 1_000.0 - 600
        val record = TranscriptSessionRecord(
            startedAt = startedAt,
            endedAt = startedAt + 30,
            engine = TranscriptionEngineKind.HomeServer,
            modelVariant = "home server",
            inputName = null,
            segments = listOf(SavedSegment(UUID.randomUUID(), target, null, null, startedAt, true, isStarred = true)),
        )
        store.save(record)
        seeded += record.id
        val announced = CopyOnWriteArrayList<String>()
        val announceBefore = ScreenReader.announce
        val readerBefore = ScreenReader.isOn
        ScreenReader.isOn = { true }
        ScreenReader.announce = { _, text -> announced += text }
        try {
            compose.onNodeWithText("History").performClick()
            waitFor("Star off test the key is under the mat")
            val total = store.listSummaries().sumOf { it.starredCount }
            compose.onNode(hasText("Starred lines") and hasText("$total")).performClick()
            waitFor("Share")
            val line = compose.onNodeWithContentDescription(target, substring = true).fetchSemanticsNode()
            val remove = line.config[SemanticsActions.CustomActions].single { it.label == "Remove the star" }
            compose.runOnUiThread { remove.action() }
            compose.waitUntil(5_000) { store.load(record.id)!!.segments.none { it.isStarred } }
            compose.waitUntil(5_000) { "Star removed" in announced }
            compose.waitForIdle()
            assertEquals(announced.toString(), 1, announced.count { it == "Star removed" })
        } finally {
            ScreenReader.announce = announceBefore
            ScreenReader.isOn = readerBefore
        }
    }

    private fun assertSides(english: String, hebrew: String, digits: String) {
        val left = inkMiddle(english)
        val right = inkMiddle(hebrew)
        val spokenSide = inkMiddle(digits)
        assertTrue("English ink centred at $left of the line", left < 0.4f)
        assertTrue("Hebrew ink centred at $right of the line", right > 0.6f)
        assertTrue("digits said in English centred at $spokenSide of the line", spokenSide < 0.4f)
    }

    private fun inkMiddle(line: String): Float {
        // The time and the chevron above a starred line occupy both edges of
        // the card. Measure the words against the width of the whole row.
        val row = lineNode(line)
        val bounds = row.fetchSemanticsNode().boundsInRoot
        val caption = hasText(line) and hasAnyAncestor(numberShortcut).not()
        val words = compose.onNode(caption, useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
        val pixels = row.captureToImage().toPixelMap()
        val top = (words.top - bounds.top).toInt().coerceAtLeast(0)
        val bottom = (words.bottom - bounds.top).toInt().coerceAtMost(pixels.height)
        assertTrue("no text visible for $line", top < bottom)
        val background = pixels[0, (top + bottom) / 2]
        val inked = (0 until pixels.width).filter { x ->
            (top until bottom).any { y ->
                val pixel = pixels[x, y]
                maxOf(abs(pixel.red - background.red), abs(pixel.green - background.green), abs(pixel.blue - background.blue)) > 0.3f
            }
        }
        assertTrue("no ink drawn for $line", inked.isNotEmpty())
        return (inked.first() + inked.last()) / 2f / pixels.width
    }

    @Test
    fun aSavedLineIsStarredByHoldingItAndTheStarTakenAwayByTheScreenReaderAction() {
        val id = seed("Star test opening line" to null, "Star test the pharmacy closes at nine" to null)
        compose.onNodeWithText("History").performClick()
        waitFor("Star test opening line")
        compose.onNodeWithText("Star test opening line", substring = true).performClick()
        compose.waitUntil(5_000) { shownLine("Star test the pharmacy closes at nine") }
        compose.onNodeWithContentDescription("Star test the pharmacy closes at nine", substring = true).performTouchInput { longClick() }
        compose.onNodeWithText("Mark as important").performClick()
        compose.waitUntil(5_000) { store.load(id)!!.segments.map { it.isStarred } == listOf(false, true) }
        compose.waitUntil(5_000) { shownLine("Marked as important. Star test the pharmacy closes at nine") }

        val line = compose.onNodeWithContentDescription("Star test the pharmacy closes at nine", substring = true).fetchSemanticsNode()
        val remove = line.config[SemanticsActions.CustomActions].single { it.label == "Remove the star" }
        compose.runOnUiThread { remove.action() }
        compose.waitUntil(5_000) { store.load(id)!!.segments.none { it.isStarred } }
        compose.waitUntil(5_000) { compose.onAllNodesWithContentDescription("Marked as important", substring = true).fetchSemanticsNodes().isEmpty() }
    }

    private fun starredConversation(line: String, startedAt: Double): UUID {
        val record = TranscriptSessionRecord(
            startedAt = startedAt,
            endedAt = startedAt + 30,
            engine = TranscriptionEngineKind.HomeServer,
            modelVariant = "home server",
            inputName = null,
            segments = listOf(
                SavedSegment(UUID.randomUUID(), line.replace("Starred list test", "Opening line of"), null, null, startedAt, true),
                SavedSegment(UUID.randomUUID(), line, null, null, startedAt + 5, true, isStarred = true),
            ),
        )
        store.save(record)
        seeded += record.id
        return record.id
    }

    // As on the iPhone, a conversation's row shows how many of its lines are
    // starred, so the ones that matter stand out without opening each.
    @Test
    fun aConversationRowShowsHowManyOfItsLinesAreStarredAndAScreenReaderHearsIt() {
        starredConversation("Starred list test row count", System.currentTimeMillis() / 1_000.0 - 60)
        compose.onNodeWithText("History").performClick()
        waitFor("Opening line of row count")
        compose.onNode(hasClickAction() and hasText("Opening line of row count", substring = true) and hasContentDescription("1 starred line")).assertExists()
        compose.onNodeWithText("★ 1", useUnmergedTree = true).assertDoesNotExist()
        compose.onNodeWithContentDescription("1 starred line", useUnmergedTree = true).assertIsDisplayed()
    }

    @Test
    fun everyStarredLineIsGatheredNewestFirstSharedCopiedAndOpenedWhereItWasSaid() {
        val now = System.currentTimeMillis() / 1_000.0
        starredConversation("Starred list test call the pharmacy", now - 3 * 86_400)
        val pills = starredConversation("Starred list test two pills after dinner", now - 120)
        app.settings.change { it.display = it.display.copy(markUncertainLines = false) }
        compose.onNodeWithText("History").performClick()
        waitFor("Opening line of two pills")
        val total = store.listSummaries().sumOf { it.starredCount }
        compose.onNode(hasText("Starred lines") and hasText("$total")).performClick()
        compose.waitUntil(5_000) { shownLine("Starred list test two pills after dinner") }
        val newer = compose.onNodeWithContentDescription("Starred list test two pills after dinner", substring = true)
        val older = compose.onNodeWithContentDescription("Starred list test call the pharmacy", substring = true)
        assertTrue(newer.getUnclippedBoundsInRoot().top < older.getUnclippedBoundsInRoot().top)
        compose.onNodeWithText("Today at ${clockTime(now - 120)}").assertExists()

        val started = CopyOnWriteArrayList<Intent>()
        val sheet = startsHeldBack(started)
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        instrumentation.addMonitor(sheet)
        try {
            compose.onNodeWithText("Share").performClick()
            compose.waitUntil(5_000) { started.isNotEmpty() }
            @Suppress("DEPRECATION")
            val send = started.single().getParcelableExtra<Intent>(Intent.EXTRA_INTENT)!!
            assertEquals(Intent.ACTION_SEND, send.action)
            assertEquals("Starred lines from Ozen", send.getStringExtra(Intent.EXTRA_SUBJECT))
            assertEquals(TranscriptHistoryStore.exportStarredText(store.starredLines(), utcOffsetAt = ::offsetHere, marksUncertain = false), send.getStringExtra(Intent.EXTRA_TEXT))
        } finally {
            instrumentation.removeMonitor(sheet)
        }

        older.performTouchInput { longClick() }
        compose.onNodeWithText("Copy").performClick()
        compose.waitUntil(5_000) { copied() == CaptionLayout.copiedText("Starred list test call the pharmacy") }
        compose.runOnUiThread { assertSensitiveClipboard("Copy") }
        val copy = newer.fetchSemanticsNode().config[SemanticsActions.CustomActions].single { it.label == "Copy" }
        compose.runOnUiThread { copy.action() }
        compose.waitUntil(5_000) { copied() == CaptionLayout.copiedText("Starred list test two pills after dinner") }
        compose.runOnUiThread { assertSensitiveClipboard("Copy") }

        newer.performClick()
        compose.waitUntil(5_000) { shownLine("Marked as important. Starred list test two pills after dinner") }
        val line = compose.onNodeWithContentDescription("Starred list test two pills after dinner", substring = true).fetchSemanticsNode()
        val remove = line.config[SemanticsActions.CustomActions].single { it.label == "Remove the star" }
        compose.runOnUiThread { remove.action() }
        compose.waitUntil(5_000) { store.load(pills)!!.segments.none { it.isStarred } }
        compose.onNodeWithText("Back").performClick()
        compose.waitUntil(5_000) { shownLine("Starred list test call the pharmacy") }
        // The pharmacy line was on the list before, so it is there at once;
        // the list reads the stars again off the main thread, and on GitHub's
        // emulator the unstarred line was still on it when looked for then.
        compose.waitUntil(5_000) { compose.onAllNodesWithContentDescription("Starred list test two pills", substring = true).fetchSemanticsNodes().isEmpty() }
    }

    // A screen reader's action fired twice before the list was read back
    // took the star off and then put it back on.
    @Test
    fun aStarAskedOffTwiceFromStarredLinesStaysOff() {
        val id = starredConversation("Starred list test the bus at seven", System.currentTimeMillis() / 1_000.0 - 60)
        compose.onNodeWithText("History").performClick()
        waitFor("Opening line of the bus at seven")
        val total = store.listSummaries().sumOf { it.starredCount }
        compose.onNode(hasText("Starred lines") and hasText("$total")).performClick()
        compose.waitUntil(5_000) { shownLine("Starred list test the bus at seven") }
        val line = compose.onNodeWithContentDescription("Starred list test the bus at seven", substring = true).fetchSemanticsNode()
        val remove = line.config[SemanticsActions.CustomActions].single { it.label == "Remove the star" }
        compose.runOnUiThread {
            remove.action()
            remove.action()
        }
        compose.waitUntil(5_000) { compose.onAllNodesWithContentDescription("Starred list test the bus at seven", substring = true).fetchSemanticsNodes().isEmpty() }
        compose.waitUntil(5_000) { store.load(id)!!.segments.none { it.isStarred } }
        compose.waitForIdle()
        assertTrue(store.load(id)!!.segments.none { it.isStarred })
        assertTrue(compose.onAllNodesWithContentDescription("Starred list test the bus at seven", substring = true).fetchSemanticsNodes().isEmpty())
    }

    private fun historyRefusingWrites(during: () -> Unit) {
        val folder = File(app.filesDir, CaptionSession.HISTORY_FOLDER)
        assertTrue(folder.setWritable(false))
        try {
            during()
        } finally {
            folder.setWritable(true)
        }
    }

    @Test
    fun aStarHistoryCannotSaveSaysSoAndTheLineStaysWithoutIt() {
        val id = seed("Unsaved star test opening line" to null, "Unsaved star test the pharmacy closes at nine" to null)
        compose.onNodeWithText("History").performClick()
        waitFor("Unsaved star test opening line")
        compose.onNodeWithText("Unsaved star test opening line", substring = true).performClick()
        compose.waitUntil(5_000) { shownLine("Unsaved star test the pharmacy closes at nine") }
        historyRefusingWrites {
            compose.onNodeWithContentDescription("Unsaved star test the pharmacy closes at nine", substring = true).performTouchInput { longClick() }
            compose.onNodeWithText("Mark as important").performClick()
            waitFor("The star wasn’t changed")
            compose.onNode(hasText("Saving to History isn’t working right now. Try again in a moment.") and hasAnyAncestor(isDialog())).assertIsDisplayed()
        }
        compose.onNode(hasText("Close") and hasAnyAncestor(isDialog())).performClick()
        compose.waitUntil(5_000) { compose.onAllNodes(isDialog()).fetchSemanticsNodes().isEmpty() }
        assertTrue(store.load(id)!!.segments.none { it.isStarred })
        assertTrue(compose.onAllNodesWithContentDescription("Marked as important", substring = true).fetchSemanticsNodes().isEmpty())
    }

    // Read again after the refused star, a conversation whose file couldn't
    // be read just now came back as none: "Conversation not found" took the
    // place of the open conversation, and the star couldn't be tried again
    // without leaving it.
    @Test
    fun aConversationThatCannotBeReadJustNowStaysOnScreenAndItsStarCanBeTriedAgain() {
        val id = seed("Unreadable star test opening line" to null, "Unreadable star test the pharmacy closes at nine" to null)
        compose.onNodeWithText("History").performClick()
        waitFor("Unreadable star test opening line")
        compose.onNodeWithText("Unreadable star test opening line", substring = true).performClick()
        compose.waitUntil(5_000) { shownLine("Unreadable star test the pharmacy closes at nine") }
        val file = File(app.filesDir, CaptionSession.HISTORY_FOLDER).listFiles()!!.single { it.name.equals("$id.json", ignoreCase = true) }
        assertTrue(file.setReadable(false, false))
        try {
            compose.onNodeWithContentDescription("Unreadable star test the pharmacy closes at nine", substring = true).performTouchInput { longClick() }
            compose.onNodeWithText("Mark as important").performClick()
            waitFor("The star wasn’t changed")
            compose.onNode(hasText("Close") and hasAnyAncestor(isDialog())).performClick()
            compose.waitUntil(5_000) { compose.onAllNodes(isDialog()).fetchSemanticsNodes().isEmpty() }
            compose.onNodeWithText("Conversation not found").assertDoesNotExist()
            assertTrue(shownLine("Unreadable star test the pharmacy closes at nine"))
        } finally {
            file.setReadable(true)
        }
        compose.onNodeWithContentDescription("Unreadable star test the pharmacy closes at nine", substring = true).performTouchInput { longClick() }
        compose.onNodeWithText("Mark as important").performClick()
        compose.waitUntil(5_000) { store.load(id)!!.segments.map { it.isStarred } == listOf(false, true) }
        compose.waitUntil(5_000) { shownLine("Marked as important. Unreadable star test the pharmacy closes at nine") }
    }

    // A conversation whose file couldn't be read just now as it was opened
    // showed "Conversation not found", as if it had been deleted. One no
    // longer being captioned is never read again, so it stayed that way
    // until the person went back and opened it again.
    @Test
    fun aConversationThatCannotBeReadAsItOpensSaysSoAndShowsOnceItCanBeRead() {
        val id = seed("Unreadable open test first line" to null, "Unreadable open test the bus leaves at six" to null)
        compose.onNodeWithText("History").performClick()
        waitFor("Unreadable open test first line")
        val file = File(app.filesDir, CaptionSession.HISTORY_FOLDER).listFiles()!!.single { it.name.equals("$id.json", ignoreCase = true) }
        assertTrue(file.setReadable(false, false))
        try {
            compose.onNodeWithText("Unreadable open test first line", substring = true).performClick()
            waitFor("The conversation can’t be read just now")
            compose.onNodeWithText("Conversation not found").assertDoesNotExist()
        } finally {
            file.setReadable(true)
        }
        compose.mainClock.advanceTimeBy(3_500)
        compose.waitUntil(10_000) { shownLine("Unreadable open test the bus leaves at six") }
        compose.onNodeWithText("The conversation can’t be read just now", substring = true).assertDoesNotExist()
    }

    // History's reading of a conversation that can't be read just now, and
    // of one that is gone, counted; it is shown on its own, as when opened.
    private class UnreadableConversation(private val said: String) : SavedConversations {
        val id: UUID = UUID.randomUUID()
        private val line = UUID.randomUUID()
        private val startedAt = System.currentTimeMillis() / 1_000.0 - 60
        val loads = AtomicInteger()

        @Volatile var readable = false

        @Volatile var gone = false

        override fun load(id: UUID): TranscriptSessionRecord? {
            loads.incrementAndGet()
            if (gone) return null
            if (!readable) throw IOException("Permission denied")
            return TranscriptSessionRecord(
                id = this.id,
                startedAt = startedAt,
                endedAt = startedAt + 30,
                engine = TranscriptionEngineKind.HomeServer,
                modelVariant = "home server",
                inputName = null,
                segments = listOf(SavedSegment(line, said, null, null, startedAt, true)),
            )
        }

        override fun isCurrent(id: UUID) = false
        override fun fixLine(sessionID: UUID, segmentID: UUID, heard: String, written: String) = WordFixResult.Unreadable
        override fun saveWordFix(heard: String, written: String, everyTime: Boolean) {}
        override fun wordFixes() = emptyList<WordFix>()
        override fun opened(id: UUID) {}
        override fun doneWith(id: UUID) {}
        override fun list() = emptyList<TranscriptSessionSummary>()
        override fun search(query: String) = emptyList<TranscriptSessionSummary>()
        override fun starredLines() = emptyList<StarredLine>()
        override fun sizeOnDisk() = 0L
        override val lastSaveFailure: String? = null
        override fun delete(id: UUID) {}
        override fun deleteAll() {}
        override fun rename(id: UUID, title: String) = false
        override fun toggleStar(sessionID: UUID, segmentID: UUID, to: Boolean?): Boolean? = null
        override fun switchSaving(on: Boolean) {}
        override suspend fun keepFor(retention: HistoryRetention) {}
    }

    private fun showUnreadable(conversation: UnreadableConversation, open: MutableState<Boolean> = mutableStateOf(true)) {
        compose.runOnUiThread {
            compose.activity.setContent {
                if (open.value) {
                    ConversationScreen(conversation, conversation.id, query = "", marksUncertain = false, emphasizeNumbers = false, captionSize = 18.0, onClose = {}, languageCode = "en")
                }
            }
        }
    }

    // Time passing on the screen's clock, and its reads given time to come
    // back: a read the screen should not make shows up here as one more.
    private fun letTimePass(millis: Long) {
        compose.mainClock.advanceTimeBy(millis)
        Thread.sleep(500)
        compose.waitForIdle()
    }

    // Try again reads the conversation at once, not at the next read the
    // screen makes by itself a few seconds later; once shown, a conversation
    // no longer being captioned is not read again.
    @Test
    fun tryAgainReadsAConversationThatCannotBeReadAtOnceAndItIsReadByItselfOnlyUntilItShows() {
        val conversation = UnreadableConversation("Try again test the bus leaves at six")
        showUnreadable(conversation)
        waitFor("The conversation can’t be read just now")
        compose.onNodeWithText("Conversation not found").assertDoesNotExist()
        // Tapped right after a read the screen made by itself, so the next
        // one is a whole wait away and only Try again can read it sooner.
        val earlier = conversation.loads.get()
        compose.waitUntil(10_000) { conversation.loads.get() > earlier }
        val before = conversation.loads.get()
        val tapped = compose.mainClock.currentTime
        compose.onNode(hasText("Try again") and hasClickAction()).performClick()
        compose.waitUntil(5_000) { conversation.loads.get() > before }
        val waited = compose.mainClock.currentTime - tapped
        assertTrue("Try again read the conversation $waited ms after the tap", waited < 1_000)
        waitFor("The conversation can’t be read just now")

        conversation.readable = true
        compose.mainClock.advanceTimeBy(3_500)
        compose.waitUntil(10_000) { shownLine("Try again test the bus leaves at six") }
        val shown = conversation.loads.get()
        letTimePass(30_000)
        assertEquals(shown, conversation.loads.get())
    }

    // Reading again stops when the screen closes, and when the conversation
    // turns out to be gone, which still says "Conversation not found".
    @Test
    fun aConversationThatCannotBeReadIsNotReadAgainOnceClosedAndOneGoneMeanwhileIsNotFound() {
        val conversation = UnreadableConversation("Closed unreadable test the bus leaves at six")
        val open = mutableStateOf(true)
        showUnreadable(conversation, open)
        waitFor("The conversation can’t be read just now")
        compose.runOnUiThread { open.value = false }
        compose.waitForIdle()
        val closed = conversation.loads.get()
        letTimePass(10_000)
        assertEquals(closed, conversation.loads.get())

        compose.runOnUiThread { open.value = true }
        waitFor("The conversation can’t be read just now")
        conversation.gone = true
        compose.mainClock.advanceTimeBy(3_500)
        waitFor("Conversation not found")
        compose.onNodeWithText("The conversation can’t be read just now", substring = true).assertDoesNotExist()
        val found = conversation.loads.get()
        letTimePass(10_000)
        assertEquals(found, conversation.loads.get())
    }

    // The conversation still being captioned, read again every twenty
    // seconds. A read held here stays under way until the test lets it go,
    // then finds the file can't be read just now; a name given meanwhile is
    // saved and read back at once. Each check of whether it is still being
    // captioned, made after each reading, is counted.
    private class HeldReadConversation(private val said: String) : SavedConversations {
        val id: UUID = UUID.randomUUID()
        private val line = UUID.randomUUID()
        private val startedAt = System.currentTimeMillis() / 1_000.0 - 60
        private val held = AtomicReference<CountDownLatch?>()
        val holding = CountDownLatch(1)
        val checks = AtomicInteger()

        @Volatile private var title: String? = null

        fun holdNextRead(): CountDownLatch = CountDownLatch(1).also { held.set(it) }

        override fun load(id: UUID): TranscriptSessionRecord {
            held.getAndSet(null)?.let { gate ->
                holding.countDown()
                gate.await(20, TimeUnit.SECONDS)
                throw IOException("Permission denied")
            }
            return TranscriptSessionRecord(
                id = this.id,
                startedAt = startedAt,
                engine = TranscriptionEngineKind.HomeServer,
                modelVariant = "home server",
                inputName = null,
                segments = listOf(SavedSegment(line, said, null, null, startedAt, true)),
                title = title,
            )
        }

        override fun isCurrent(id: UUID): Boolean {
            checks.incrementAndGet()
            return true
        }

        override fun rename(id: UUID, title: String): Boolean {
            this.title = title.trim().ifEmpty { null }
            return true
        }

        override fun fixLine(sessionID: UUID, segmentID: UUID, heard: String, written: String) = WordFixResult.Unreadable
        override fun saveWordFix(heard: String, written: String, everyTime: Boolean) {}
        override fun wordFixes() = emptyList<WordFix>()
        override fun opened(id: UUID) {}
        override fun doneWith(id: UUID) {}
        override fun list() = emptyList<TranscriptSessionSummary>()
        override fun search(query: String) = emptyList<TranscriptSessionSummary>()
        override fun starredLines() = emptyList<StarredLine>()
        override fun sizeOnDisk() = 0L
        override val lastSaveFailure: String? = null
        override fun delete(id: UUID) {}
        override fun deleteAll() {}
        override fun toggleStar(sessionID: UUID, segmentID: UUID, to: Boolean?): Boolean? = null
        override fun switchSaving(on: Boolean) {}
        override suspend fun keepFor(retention: HistoryRetention) {}
    }

    // A name given while the conversation still being captioned was being
    // read again showed at once, then went away when that read found the
    // file couldn't be read just now: the screen went back to what it showed
    // before the name until the next read, twenty seconds later.
    @Test
    fun aNameGivenWhileTheConversationIsReadAgainStaysWhenThatReadCannotReadIt() {
        val conversation = HeldReadConversation("Held read test the bus leaves at six")
        compose.runOnUiThread {
            compose.activity.setContent {
                ConversationScreen(conversation, conversation.id, query = "", marksUncertain = false, emphasizeNumbers = false, captionSize = 18.0, onClose = {}, languageCode = "en")
            }
        }
        compose.waitUntil(5_000) { shownLine("Held read test the bus leaves at six") }
        val gate = conversation.holdNextRead()
        try {
            compose.mainClock.advanceTimeBy(21_000)
            compose.waitUntil(10_000) { conversation.holding.count == 0L }
            openNaming()
            compose.onNode(hasSetTextAction() and hasAnyAncestor(isDialog())).performTextInput("Bus times")
            compose.onNode(hasText("Save") and hasAnyAncestor(isDialog())).performClick()
            compose.waitUntil(5_000) { compose.onAllNodes(isDialog()).fetchSemanticsNodes().isEmpty() }
            waitFor("Bus times")

            val checked = conversation.checks.get()
            gate.countDown()
            compose.waitUntil(5_000) { conversation.checks.get() > checked }
            compose.waitForIdle()
            assertTrue("the name went away", compose.onAllNodesWithText("Bus times").fetchSemanticsNodes().isNotEmpty())
            assertTrue(shownLine("Held read test the bus leaves at six"))
        } finally {
            gate.countDown()
        }
    }

    // History's readings of one conversation, any of which the test can
    // hold: a held reading reads the conversation as it is when it begins,
    // then waits until the test lets it go, as a reading of the file made
    // just before a star, a name or a fix wrote it. A held fix waits before
    // it is saved. Stars, names and fixes are kept here; each reading that
    // comes back, and each check of whether it is still being captioned,
    // is counted.
    private class RacingConversation(
        vararg said: String,
        private val current: Boolean = false,
        private val confidence: Float? = null,
    ) : SavedConversations {
        class Hold {
            val begun = CountDownLatch(1)
            val gate = CountDownLatch(1)
        }

        val id: UUID = UUID.randomUUID()
        private val lines = said.map { UUID.randomUUID() }
        private val texts = ConcurrentHashMap(lines.zip(said).toMap())
        private val starred: MutableSet<UUID> = ConcurrentHashMap.newKeySet()
        private val startedAt = System.currentTimeMillis() / 1_000.0 - 60
        private val nextRead = AtomicReference<Hold?>()
        private val nextFix = AtomicReference<Hold?>()
        private val unreadable = AtomicInteger()
        private val holds = CopyOnWriteArrayList<Hold>()
        val reads = AtomicInteger()
        val checks = AtomicInteger()

        @Volatile private var title: String? = null

        fun holdNextRead() = Hold().also { nextRead.set(it); holds += it }

        fun holdNextFix() = Hold().also { nextFix.set(it); holds += it }

        fun cannotReadNext(times: Int) = unreadable.set(times)

        fun star(index: Int) {
            starred += lines[index]
        }

        fun letAllGo() = holds.forEach { it.gate.countDown() }

        private fun holdOn(hold: Hold?) {
            hold ?: return
            hold.begun.countDown()
            hold.gate.await(20, TimeUnit.SECONDS)
        }

        override fun load(id: UUID): TranscriptSessionRecord {
            try {
                if (unreadable.getAndUpdate { maxOf(0, it - 1) } > 0) throw IOException("Permission denied")
                val record = TranscriptSessionRecord(
                    id = this.id,
                    startedAt = startedAt,
                    endedAt = startedAt + 30,
                    engine = TranscriptionEngineKind.HomeServer,
                    modelVariant = "home server",
                    inputName = null,
                    segments = lines.mapIndexed { index, line ->
                        SavedSegment(line, texts.getValue(line), null, null, startedAt + index, true, isStarred = line in starred, confidence = confidence)
                    },
                    title = title,
                )
                holdOn(nextRead.getAndSet(null))
                return record
            } finally {
                reads.incrementAndGet()
            }
        }

        override fun isCurrent(id: UUID): Boolean {
            checks.incrementAndGet()
            return current
        }

        override fun toggleStar(sessionID: UUID, segmentID: UUID, to: Boolean?): Boolean {
            val now = to ?: (segmentID !in starred)
            if (now) starred += segmentID else starred -= segmentID
            return now
        }

        override fun rename(id: UUID, title: String): Boolean {
            this.title = title.trim().ifEmpty { null }
            return true
        }

        override fun fixLine(sessionID: UUID, segmentID: UUID, heard: String, written: String): WordFixResult {
            holdOn(nextFix.getAndSet(null))
            val text = texts.getValue(segmentID)
            val fixed = WordFixes.apply(listOf(WordFix(heard, written)), text)
            if (fixed == text) return WordFixResult.LineChanged
            texts[segmentID] = fixed
            return WordFixResult.Saved
        }

        override fun saveWordFix(heard: String, written: String, everyTime: Boolean) {}
        override fun wordFixes() = emptyList<WordFix>()
        override fun opened(id: UUID) {}
        override fun doneWith(id: UUID) {}
        override fun list() = emptyList<TranscriptSessionSummary>()
        override fun search(query: String) = emptyList<TranscriptSessionSummary>()
        override fun starredLines() = emptyList<StarredLine>()
        override fun sizeOnDisk() = 0L
        override val lastSaveFailure: String? = null
        override fun delete(id: UUID) {}
        override fun deleteAll() {}
        override fun switchSaving(on: Boolean) {}
        override suspend fun keepFor(retention: HistoryRetention) {}
    }

    @Test
    fun theLinesShowBeforeTheSummaryAndNumbersWhichThenGoInWithoutMovingThemAndJumpsStillLand() {
        val said = (0 until 60).map { if (it == 50) "Late rows test come at 10:30" else "Late rows test line $it." }
        val conversation = RacingConversation(*said.toTypedArray())
        conversation.rename(conversation.id, "Late rows rounds")
        conversation.star(20)
        conversation.star(40)
        val gate = CompletableDeferred<Unit>()
        compose.runOnUiThread {
            compose.activity.setContent {
                ConversationScreen(conversation, conversation.id, query = "", marksUncertain = false, emphasizeNumbers = false, captionSize = 18.0, onClose = {}, languageCode = "en") { record ->
                    gate.await()
                    ConversationExtras.of(record, "", "en")
                }
            }
        }
        compose.waitUntil(5_000) { shownLine("Late rows test line 0.") }
        compose.onNodeWithText("Numbers mentioned").assertDoesNotExist()
        compose.onNodeWithText("To starred lines (2)").performClick()
        compose.waitUntil(5_000) { shownLine("Late rows test line 20.") }
        compose.waitForIdle()
        val top = lineNode("Late rows test line 20.").getUnclippedBoundsInRoot().top

        gate.complete(Unit)
        compose.waitForIdle()
        assertEquals(top.value, lineNode("Late rows test line 20.").getUnclippedBoundsInRoot().top.value, 1f)

        compose.onNodeWithText("Next starred (1 of 2)").performClick()
        compose.waitUntil(5_000) { shownLine("Late rows test line 40.") }
        compose.waitForIdle()
        assertEquals(top.value, lineNode("Late rows test line 40.").getUnclippedBoundsInRoot().top.value, 1f)
    }

    // The screen leaves and comes back with its saved state, as when the phone turns.
    @Test
    fun aPlaceSavedBeforeTheSummaryArrivedComesBackOnTheSameLine() {
        val conversation = RacingConversation(*(0 until 60).map { "Saved place test line $it at 10:30." }.toTypedArray())
        conversation.star(20)
        val gate = CompletableDeferred<Unit>()
        val shown = mutableStateOf(true)
        compose.runOnUiThread {
            compose.activity.setContent {
                val kept = rememberSaveableStateHolder()
                if (shown.value) {
                    kept.SaveableStateProvider("conversation") {
                        ConversationScreen(conversation, conversation.id, query = "", marksUncertain = false, emphasizeNumbers = false, captionSize = 18.0, onClose = {}, languageCode = "en") { record ->
                            gate.await()
                            ConversationExtras.of(record, "", "en")
                        }
                    }
                }
            }
        }
        val line = "Saved place test line 20 at"
        fun leaveAndComeBack() {
            compose.runOnUiThread { shown.value = false }
            compose.waitForIdle()
            compose.runOnUiThread { shown.value = true }
            compose.waitUntil(5_000) { shownLine(line) }
            compose.waitForIdle()
        }
        compose.waitUntil(5_000) { shownLine("Saved place test line 0 at") }
        compose.onNodeWithText("To starred lines (1)").performClick()
        compose.waitUntil(5_000) { shownLine(line) }
        compose.waitForIdle()
        val top = lineNode(line).getUnclippedBoundsInRoot().top

        leaveAndComeBack()
        assertEquals(top.value, lineNode(line).getUnclippedBoundsInRoot().top.value, 1f)

        gate.complete(Unit)
        compose.waitForIdle()
        assertEquals(top.value, lineNode(line).getUnclippedBoundsInRoot().top.value, 1f)

        leaveAndComeBack()
        assertEquals(top.value, lineNode(line).getUnclippedBoundsInRoot().top.value, 1f)
    }

    // A long lecture under a name, whose summary and numbers wait for the test.
    private fun showHeldBack(opening: String): CompletableDeferred<Unit> {
        val conversation = RacingConversation(*(0 until 60).map { "$opening line $it at 10:30." }.toTypedArray())
        conversation.rename(conversation.id, "$opening rounds")
        val gate = CompletableDeferred<Unit>()
        compose.runOnUiThread {
            compose.activity.setContent {
                ConversationScreen(conversation, conversation.id, query = "", marksUncertain = false, emphasizeNumbers = false, captionSize = 18.0, onClose = {}, languageCode = "en") { record ->
                    gate.await()
                    ConversationExtras.of(record, "", "en")
                }
            }
        }
        compose.waitUntil(5_000) { shownLine("$opening line 0 at") }
        compose.waitForIdle()
        return gate
    }

    @Test
    fun aSummaryThatArrivesLateShowsAtTheTopOfAListNobodyHasTouched() {
        val gate = showHeldBack("Untouched rows test")
        Thread.sleep(1_500)
        compose.onNodeWithText("Summary").assertDoesNotExist()

        gate.complete(Unit)
        waitFor("Summary")
        compose.onNodeWithText("Summary").assertIsDisplayed()
        compose.onNodeWithText("Untouched rows test rounds").assertIsDisplayed()
    }

    @Test
    fun aSummaryThatArrivesAfterTheListWasTouchedDoesNotPushDownTheLinesUnderTheConversationsName() {
        val gate = showHeldBack("Name rows test")
        lineNode("Name rows test line 0 at").performTouchInput { click() }
        compose.waitForIdle()
        val top = lineNode("Name rows test line 0 at").getUnclippedBoundsInRoot().top

        gate.complete(Unit)
        waitFor("Numbers mentioned")
        compose.waitForIdle()
        assertEquals(top.value, lineNode("Name rows test line 0 at").getUnclippedBoundsInRoot().top.value, 1f)
    }

    @Test
    fun theScreenReaderStaysOnTheLineItWasOnAsTheSummaryArrives() = screenReaderStaysAsTheSummaryArrives("Reader line test") { "$it line 0 at" }

    @Test
    fun theScreenReaderStaysOnTheConversationsNameAsTheSummaryArrives() = screenReaderStaysAsTheSummaryArrives("Reader name test") { "$it rounds" }

    private fun screenReaderStaysAsTheSummaryArrives(opening: String, on: (String) -> String) {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val automation = instrumentation.uiAutomation
        val manager = app.getSystemService(AccessibilityManager::class.java)
        val flags = automation.serviceInfo.flags
        automation.serviceInfo = automation.serviceInfo.apply { this.flags = flags or AccessibilityServiceInfo.FLAG_REQUEST_TOUCH_EXPLORATION_MODE }
        try {
            compose.waitUntil(5_000) { manager.isTouchExplorationEnabled }
            val gate = showHeldBack(opening)
            val said = on(opening)
            val node = lineNode(said).fetchSemanticsNode()
            val provider = (node.root as ViewRootForTest).view.accessibilityNodeProvider
            compose.waitUntil(5_000) {
                compose.runOnUiThread { provider.performAction(node.id, AccessibilityNodeInfo.ACTION_ACCESSIBILITY_FOCUS, null) }
            }
            compose.waitForIdle()
            val top = lineNode(said).getUnclippedBoundsInRoot().top

            gate.complete(Unit)
            compose.waitUntil(5_000) { listOf("Summary", "Numbers mentioned").any { compose.onAllNodesWithText(it).fetchSemanticsNodes().isNotEmpty() } }
            compose.waitForIdle()
            val focused = compose.runOnUiThread { provider.findFocus(AccessibilityNodeInfo.FOCUS_ACCESSIBILITY) }
            val heard = "${focused?.contentDescription} ${focused?.text}"
            assertTrue("the screen reader is on: $heard", heard.contains(said))
            assertEquals(top.value, lineNode(said).getUnclippedBoundsInRoot().top.value, 1f)
        } finally {
            automation.serviceInfo = automation.serviceInfo.apply { this.flags = flags }
            compose.waitUntil(5_000) { !manager.isTouchExplorationEnabled }
        }
    }

    @Test
    fun atDoubleTextSizeConversationDetailsCanFoldAwayAndNumbersStillLeadToTheLine() {
        val first = "Good morning"
        val last = "The bus leaves at 10:30"
        val conversation = RacingConversation(first, "Meet me by the station", last)
        compose.runOnUiThread {
            compose.activity.setContent {
                CompositionLocalProvider(LocalDensity provides Density(LocalDensity.current.density, 2f)) {
                    ConversationScreen(conversation, conversation.id, query = "", marksUncertain = false, emphasizeNumbers = false, captionSize = 18.0, onClose = {}, languageCode = "en")
                }
            }
        }
        waitFor("Numbers mentioned")
        val summary = compose.onNodeWithText("Summary")
        val numbers = compose.onNodeWithText("Numbers mentioned")
        val list = compose.onNode(hasScrollToNodeAction())
        summary.assert(SemanticsMatcher.keyIsDefined(SemanticsActions.Expand))
        numbers.assert(SemanticsMatcher.keyIsDefined(SemanticsActions.Expand))
        compose.onNodeWithText("Speaker turns").assertDoesNotExist()
        compose.onNode(numberShortcut).assertDoesNotExist()
        summary.performSemanticsAction(SemanticsActions.Expand)
        list.performScrollToNode(hasText("Speaker turns"))
        compose.onNodeWithText("Speaker turns").assertIsDisplayed()
        list.performScrollToNode(hasText("Summary"))
        summary.performSemanticsAction(SemanticsActions.Collapse)
        list.performScrollToNode(hasText("Numbers mentioned"))
        numbers.performClick()
        list.performScrollToNode(numberShortcut)
        compose.onNode(numberShortcut).assertIsDisplayed().performClick()
        compose.waitUntil(5_000) { shownLine(last) && highlighted(last) }
    }

    private fun showRacing(conversation: RacingConversation) {
        compose.runOnUiThread {
            compose.activity.setContent {
                ConversationScreen(conversation, conversation.id, query = "", marksUncertain = false, emphasizeNumbers = false, captionSize = 18.0, onClose = {}, languageCode = "en")
            }
        }
    }

    // A reading let go, given time to come back to the screen.
    private fun letTheReadingBack(conversation: RacingConversation, hold: RacingConversation.Hold) {
        val read = conversation.reads.get()
        hold.gate.countDown()
        compose.waitUntil(5_000) { conversation.reads.get() > read }
        Thread.sleep(500)
        compose.waitForIdle()
    }

    private fun lineAction(line: String, action: String) {
        val node = compose.onNodeWithContentDescription(line, substring = true).fetchSemanticsNode()
        val wanted = node.config[SemanticsActions.CustomActions].single { it.label == action }
        compose.runOnUiThread { wanted.action() }
    }

    // The twenty-second reading of the conversation still being captioned
    // read its file just before a star was saved, and came back after the
    // star's own reading had shown it: the star went away until the next
    // reading, and a tap on the line then offered to star it again.
    @Test
    fun aStarStaysWhenAReadingMadeJustBeforeItComesBackAfterIt() {
        val conversation = RacingConversation("Racing star test the pharmacy closes at nine", current = true)
        showRacing(conversation)
        compose.waitUntil(5_000) { shownLine("Racing star test the pharmacy closes at nine") }
        val hold = conversation.holdNextRead()
        try {
            compose.mainClock.advanceTimeBy(21_000)
            compose.waitUntil(10_000) { hold.begun.count == 0L }
            lineAction("Racing star test the pharmacy closes at nine", "Mark as important")
            compose.waitUntil(5_000) { shownLine("Marked as important. Racing star test the pharmacy closes at nine") }

            val checked = conversation.checks.get()
            hold.gate.countDown()
            compose.waitUntil(5_000) { conversation.checks.get() > checked }
            compose.waitForIdle()
            assertTrue("the star went away", shownLine("Marked as important. Racing star test the pharmacy closes at nine"))
            val actions = compose.onNodeWithContentDescription("Racing star test the pharmacy closes at nine", substring = true).fetchSemanticsNode().config[SemanticsActions.CustomActions]
            assertTrue(actions.any { it.label == "Remove the star" })
        } finally {
            conversation.letAllGo()
        }
    }

    // The same with a name: the reading made just before it was saved came
    // back after the name's own reading and took the name away.
    @Test
    fun aNameStaysWhenAReadingMadeJustBeforeItComesBackAfterIt() {
        val conversation = RacingConversation("Racing name test the bus leaves at six", current = true)
        showRacing(conversation)
        compose.waitUntil(5_000) { shownLine("Racing name test the bus leaves at six") }
        val hold = conversation.holdNextRead()
        try {
            compose.mainClock.advanceTimeBy(21_000)
            compose.waitUntil(10_000) { hold.begun.count == 0L }
            openNaming()
            compose.onNode(hasSetTextAction() and hasAnyAncestor(isDialog())).performTextInput("Bus times")
            compose.onNode(hasText("Save") and hasAnyAncestor(isDialog())).performClick()
            compose.waitUntil(5_000) { compose.onAllNodes(isDialog()).fetchSemanticsNodes().isEmpty() }
            waitFor("Bus times")

            val checked = conversation.checks.get()
            hold.gate.countDown()
            compose.waitUntil(5_000) { conversation.checks.get() > checked }
            compose.waitForIdle()
            assertTrue("the name went away", compose.onAllNodesWithText("Bus times").fetchSemanticsNodes().isNotEmpty())
        } finally {
            conversation.letAllGo()
        }
    }

    // A fix from a dialog closed while it was being saved was read back
    // from the file just before a fix from the next dialog was saved, and
    // came back after that one's reading: the second fix seemed to vanish.
    @Test
    fun aFixStaysWhenTheReadingOfAnEarlierFixComesBackAfterIt() {
        val conversation = RacingConversation("Racing fix test I spoke with Shera yesterday", "Racing fix test we meet Dan at nine")
        showRacing(conversation)
        val fix = conversation.holdNextFix()
        try {
            openFixFor("Shera yesterday")
            saveFix("Shera", "Shira")
            compose.waitUntil(10_000) { fix.begun.count == 0L }
            cancelFix()
            openFixFor("Dan at nine")
            val reading = conversation.holdNextRead()
            fix.gate.countDown()
            compose.waitUntil(10_000) { reading.begun.count == 0L }
            saveFix("Dan", "Dana")
            compose.waitUntil(5_000) { !fixDialogOpen() }
            compose.waitUntil(5_000) { shownLine("Racing fix test we meet Dana at nine") }
            compose.waitUntil(5_000) { shownLine("Racing fix test I spoke with Shira yesterday") }

            letTheReadingBack(conversation, reading)
            assertTrue("the second fix went away", shownLine("Racing fix test we meet Dana at nine"))
            assertTrue(shownLine("Racing fix test I spoke with Shira yesterday"))
        } finally {
            conversation.letAllGo()
        }
    }

    // A fix saved while the conversation, no longer being captioned, could
    // not be read back just now kept its old words on the screen until it
    // was opened again. It is read again a few seconds later, and once it
    // shows, not again.
    @Test
    fun aFixWhoseReadingCannotReadTheConversationJustNowShowsOnceItIsReadAgain() {
        val conversation = RacingConversation("Unread fix test I spoke with Shera yesterday")
        showRacing(conversation)
        openFixFor("Shera yesterday")
        conversation.cannotReadNext(1)
        saveFix("Shera", "Shira")
        compose.waitUntil(5_000) { !fixDialogOpen() }
        compose.mainClock.advanceTimeBy(3_500)
        compose.waitUntil(10_000) { shownLine("Unread fix test I spoke with Shira yesterday") }
        val shown = conversation.reads.get()
        letTimePass(30_000)
        assertEquals(shown, conversation.reads.get())
    }

    // Each star tapped while the conversation, no longer being captioned,
    // could not be read back started its own reading every few seconds:
    // taps while it stayed unreadable left several readings of the file
    // going at once. The newest change's reading takes the place of the
    // one before it, and once one shows, none goes on.
    @Test
    fun starsTappedWhileTheConversationCannotBeReadAreReadAgainOneReadingAtATime() {
        val conversation = RacingConversation("Retry star test the pharmacy closes at nine", "Retry star test we meet Dan at nine")
        showRacing(conversation)
        compose.waitUntil(5_000) { shownLine("Retry star test we meet Dan at nine") }
        conversation.cannotReadNext(1_000)
        val opened = conversation.reads.get()
        lineAction("Retry star test the pharmacy closes at nine", "Mark as important")
        compose.waitUntil(5_000) { conversation.reads.get() == opened + 1 }
        lineAction("Retry star test we meet Dan at nine", "Mark as important")
        compose.waitUntil(5_000) { conversation.reads.get() == opened + 2 }

        letTimePass(3_500)
        assertEquals("readings a few seconds after the two stars", opened + 3, conversation.reads.get())

        conversation.cannotReadNext(0)
        letTimePass(3_000)
        compose.waitUntil(5_000) { shownLine("Marked as important. Retry star test we meet Dan at nine") }
        assertTrue(shownLine("Marked as important. Retry star test the pharmacy closes at nine"))
        assertEquals("readings once the file could be read", opened + 4, conversation.reads.get())
        letTimePass(30_000)
        assertEquals(opened + 4, conversation.reads.get())
    }

    @Test
    fun aStarStarredLinesCannotTakeOffSaysSoAndTheLineComesBack() {
        val id = starredConversation("Starred list test the dentist at four", System.currentTimeMillis() / 1_000.0 - 60)
        compose.onNodeWithText("History").performClick()
        waitFor("Opening line of the dentist at four")
        val total = store.listSummaries().sumOf { it.starredCount }
        compose.onNode(hasText("Starred lines") and hasText("$total")).performClick()
        compose.waitUntil(5_000) { shownLine("Starred list test the dentist at four") }
        historyRefusingWrites {
            val line = compose.onNodeWithContentDescription("Starred list test the dentist at four", substring = true).fetchSemanticsNode()
            val remove = line.config[SemanticsActions.CustomActions].single { it.label == "Remove the star" }
            compose.runOnUiThread { remove.action() }
            waitFor("The star wasn’t changed")
        }
        compose.waitUntil(5_000) { shownLine("Starred list test the dentist at four") }
        assertTrue(store.load(id)!!.segments.any { it.isStarred })
    }

    @Test
    fun aConversationOpenedAtAStarredLineMarksItForAMomentAndNextStarredGoesOnFromIt() {
        val startedAt = System.currentTimeMillis() / 1_000.0 - 300
        val texts = listOf("Arrival test the first star", "Arrival test the second star", "Arrival test the third star")
        val record = TranscriptSessionRecord(
            startedAt = startedAt,
            endedAt = startedAt + 60,
            engine = TranscriptionEngineKind.HomeServer,
            modelVariant = "home server",
            inputName = null,
            segments = texts.mapIndexed { index, text -> SavedSegment(UUID.randomUUID(), text, null, null, startedAt + index * 10, true, isStarred = true) },
        )
        store.save(record)
        seeded += record.id
        app.settings.change { it.display = it.display.copy(theme = DisplayPreferences.Theme.Dark, markUncertainLines = false) }
        compose.onNodeWithText("History").performClick()
        waitFor("Arrival test the first star")
        val total = store.listSummaries().sumOf { it.starredCount }
        compose.onNode(hasText("Starred lines") and hasText("$total")).performClick()
        compose.waitUntil(5_000) { shownLine("Arrival test the second star") }
        compose.onNodeWithContentDescription("Arrival test the second star", substring = true).performClick()
        compose.waitUntil(5_000) { compose.onAllNodesWithText("Next starred (2 of 3)").fetchSemanticsNodes().isNotEmpty() }
        compose.waitUntil(5_000) { highlighted("Arrival test the second star") }
        // A short screen scrolls the first star above the viewport on arrival.
        val neighbours = listOf(texts.first(), texts.last()).filter(::shownLine)
        assertTrue("a neighbouring line must be visible", neighbours.isNotEmpty())
        neighbours.forEach { assertFalse("another line was highlighted: $it", highlighted(it)) }
        compose.waitUntil(5_000) { !highlighted("Arrival test the second star") }

        compose.onNodeWithText("Next starred (2 of 3)").performClick()
        compose.onNodeWithText("Next starred (3 of 3)").assertExists()

        turnThePhone()
        waitForText("Share")
        compose.onNodeWithText("Next starred (3 of 3)").performClick()
        compose.onNodeWithText("Next starred (1 of 3)").assertExists()
    }

    // Check the ring against the adjacent fill, away from the words.
    private fun highlighted(text: String): Boolean {
        val image = lineNode(text).captureToImage().toPixelMap()
        val inset = with(compose.density) { 1.dp.roundToPx() }
        val middle = image.height / 2
        val edge = image[image.width - inset, middle]
        val fill = image[image.width - with(compose.density) { 5.dp.roundToPx() }, middle]
        return edge.red == edge.green && edge.green == edge.blue &&
            (edge.red == 0f || edge.red == 1f) && kotlin.math.abs(edge.red - fill.red) > 0.6f
    }

    @Test
    fun aSpeakerFilterRemovesAnniversaryRowsAboutOtherPeople() {
        val now = ZonedDateTime.now()
        assumeFalse(MonthDay.from(now) == MonthDay.of(2, 29))
        seed("Old lunch plan" to "Dana", startedAt = now.minusYears(1).toEpochSecond().toDouble())
        seed("New lunch plan" to "Noam")
        compose.onNodeWithText("History").performClick()
        waitFor("On this date in earlier years")
        compose.onNode(hasTestTag("speakerChip:Noam")).performClick()
        compose.onNodeWithText("On this date in earlier years").assertDoesNotExist()
        compose.onNodeWithText("Old lunch plan", substring = true).assertDoesNotExist()
        compose.onNodeWithText("New lunch plan", substring = true).assertExists()
    }

    @Test
    fun conversationsFromThisDateInEarlierYearsComeFirstNewestFirstThreeAtMost() {
        val now = ZonedDateTime.now()
        assumeFalse(MonthDay.from(now) == MonthDay.of(2, 29))
        fun ago(years: Long, days: Long = 0) = now.minusYears(years).minusDays(days).toEpochSecond().toDouble()
        seed("Anniversary test one year ago" to null, startedAt = ago(1))
        seed("Anniversary test two years ago" to null, startedAt = ago(2))
        seed("Anniversary test three years ago" to null, startedAt = ago(3))
        seed("Anniversary test four years ago" to null, startedAt = ago(4))
        seed("Anniversary test a year and a day ago" to null, startedAt = ago(1, days = 1))
        compose.onNodeWithText("History").performClick()
        waitFor("On this date in earlier years")
        val section = hasAnyAncestor(hasTestTag(ON_THIS_DATE))
        val tops = listOf("one year", "two years", "three years").map {
            compose.onNode(hasText("Anniversary test $it ago", substring = true) and section).getUnclippedBoundsInRoot().top
        }
        assertEquals(tops.sorted(), tops)
        compose.onNode(hasText("Anniversary test four years ago", substring = true) and section).assertDoesNotExist()
        compose.onNode(hasText("Anniversary test a year and a day ago", substring = true) and section).assertDoesNotExist()

        compose.onNode(hasText("Anniversary test two years ago", substring = true) and section).performClick()
        compose.waitUntil(5_000) { shownLine("Anniversary test two years ago") }
        compose.onNodeWithText("Back").performClick()
        waitFor("On this date in earlier years")
        compose.onNodeWithText("Search what was said").performTextInput("Anniversary")
        compose.waitUntil(5_000) { compose.onAllNodesWithText("On this date in earlier years").fetchSemanticsNodes().isEmpty() }
    }

    @Test
    fun withNoSearchTheButtonLeadsToEachStarredLineInTurn() {
        val startedAt = System.currentTimeMillis() / 1_000.0 - 600
        val texts = MutableList(120) { "Filler line about the weather" }
        texts[0] = "Starred steps test opening"
        texts[1] = "Come back at 10:30 on Sunday"
        texts[34] = "The line just before the first star"
        texts[35] = "First starred line about the pills"
        texts[69] = "The line just before the second star"
        texts[70] = "Second starred line about the pharmacy"
        val record = TranscriptSessionRecord(
            startedAt = startedAt,
            endedAt = startedAt + 300,
            engine = TranscriptionEngineKind.HomeServer,
            modelVariant = "home server",
            inputName = null,
            segments = texts.mapIndexed { index, text ->
                SavedSegment(UUID.randomUUID(), text, null, null, startedAt + index, true, isStarred = index == 35 || index == 70)
            },
        )
        store.save(record)
        seeded += record.id
        compose.onNodeWithText("History").performClick()
        waitFor("Starred steps test opening")
        compose.onNodeWithText("Starred steps test opening", substring = true).performClick()
        waitFor("Numbers mentioned")
        assertFalse(shownLine("First starred line about the pills"))

        compose.onNodeWithText("To starred lines (2)").assertIsDisplayed().performClick()
        compose.waitUntil(5_000) { shownLine("First starred line about the pills") }
        assertFalse(shownLine("The line just before the first star"))

        compose.onNodeWithText("Next starred (1 of 2)").performClick()
        compose.waitUntil(5_000) { shownLine("Second starred line about the pharmacy") }
        assertFalse(shownLine("The line just before the second star"))

        compose.onNodeWithText("Next starred (2 of 2)").performClick()
        compose.waitUntil(5_000) { shownLine("First starred line about the pills") }
        compose.onNodeWithText("Next starred (1 of 2)").assertExists()
        compose.onNodeWithContentDescription("Previous starred line").assertIsDisplayed().performClick()
        compose.waitUntil(5_000) { shownLine("Second starred line about the pharmacy") }
        compose.onNodeWithText("Next starred (2 of 2)").assertExists()
    }

    @Test
    fun aSavedLineIsCopiedFromItsMenuOrTheScreenReaderAction() {
        seed("Copy test opening line" to null, "תתקשרי למרפאה 050 123 4567" to null, "The address is 12 Herzl Street" to null)
        compose.onNodeWithText("History").performClick()
        waitFor("Copy test opening line")
        compose.onNodeWithText("Copy test opening line", substring = true).performClick()
        compose.waitUntil(5_000) { shownLine("תתקשרי למרפאה 050 123 4567") }
        lineNode("תתקשרי למרפאה 050 123 4567").performTouchInput { longClick() }
        compose.onNodeWithText("Copy").performClick()
        compose.waitUntil(5_000) { copied() == CaptionLayout.copiedText("תתקשרי למרפאה 050 123 4567") }
        compose.runOnUiThread { assertSensitiveClipboard("Copy") }

        val address = compose.onNodeWithContentDescription("The address is 12 Herzl Street", substring = true).fetchSemanticsNode()
        val copy = address.config[SemanticsActions.CustomActions].single { it.label == "Copy" }
        compose.runOnUiThread { copy.action() }
        compose.waitUntil(5_000) { copied() == CaptionLayout.copiedText("The address is 12 Herzl Street") }
        compose.runOnUiThread { assertSensitiveClipboard("Copy") }
    }

    @Test
    fun aPhoneNumberInASavedLineOpensTheDialerFromATapOrTheScreenReaderAction() {
        // A line of digits alone sits on the spoken language's side, and the
        // taps below land near the left edge, where an English line starts.
        val spokenBefore = app.settings.current.value.languageCode
        app.settings.change { it.languageCode = "en" }
        try {
            aSavedNumberOpensTheDialer()
        } finally {
            app.settings.change { it.languageCode = spokenBefore }
        }
    }

    private fun aSavedNumberOpensTheDialer() {
        seed("Phone test opening line" to null, "050 123 4567" to null)
        val started = CopyOnWriteArrayList<Intent>()
        val dialer = startsHeldBack(started)
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        instrumentation.addMonitor(dialer)
        try {
            compose.onNodeWithText("History").performClick()
            waitFor("Phone test opening line")
            compose.onNodeWithText("Phone test opening line", substring = true).performClick()
            compose.waitUntil(5_000) { shownLine("050 123 4567") }
            compose.onNodeWithContentDescription("050 123 4567", substring = true).performTouchInput { longClick(Offset(40f, centerY)) }
            waitFor("Mark as important")
            assertTrue(started.isEmpty())
            compose.onNodeWithText("Copy").performClick()
            compose.waitForIdle()
            assertTrue(started.isEmpty())

            compose.onNodeWithContentDescription("050 123 4567", substring = true).performTouchInput { click(Offset(40f, centerY)) }
            compose.waitUntil(5_000) { started.isNotEmpty() }
            assertEquals(Intent.ACTION_VIEW, started.single().action)
            assertEquals(Uri.parse("tel:0501234567"), started.single().data)

            started.clear()
            val line = compose.onNodeWithContentDescription("050 123 4567", substring = true).fetchSemanticsNode()
            val call = line.config[SemanticsActions.CustomActions].single { it.label == "Call 0 5 0, 1 2 3, 4 5 6 7" }
            compose.runOnUiThread { call.action() }
            compose.waitUntil(5_000) { started.isNotEmpty() }
            assertEquals(Uri.parse("tel:0501234567"), started.single().data)
        } finally {
            instrumentation.removeMonitor(dialer)
        }
    }

    private fun copied(): String? {
        var text: String? = null
        compose.runOnUiThread { text = app.getSystemService(ClipboardManager::class.java).primaryClip?.getItemAt(0)?.text?.toString() }
        return text
    }

    private fun sharedCopies() = File(app.cacheDir, CaptionSession.SHARED_FOLDER).listFiles()?.toList() ?: emptyList()

    private fun offsetHere(at: Double) = ZoneId.systemDefault().rules.getOffset(Instant.ofEpochMilli((at * 1_000).toLong())).totalSeconds

    // A starred line has the same spoken jump action as a number shortcut.
    private val numberShortcut = hasTestTag("history-number-shortcut")

    private fun spokenLine(text: String) =
        (hasContentDescription(text, substring = true) or hasText(text, substring = true)) and numberShortcut.not()

    private fun lineNode(text: String) =
        if (compose.onAllNodes(spokenLine(text)).fetchSemanticsNodes().size > 1) compose.onNode(spokenLine(text) and hasClickAction().not())
        else compose.onNode(spokenLine(text))

    private fun shownLine(text: String) =
        compose.onAllNodes(spokenLine(text)).fetchSemanticsNodes().isNotEmpty() && lineNode(text).isDisplayed()

    private fun waitFor(text: String) = compose.waitUntil(5_000) {
        compose.onAllNodesWithText(text, substring = true).fetchSemanticsNodes().isNotEmpty()
    }

    @Test
    fun backFromAConversationFarDownTheListFindsTheListWhereItWas() {
        val now = System.currentTimeMillis() / 1_000.0
        (1..30).forEach { seed("Row $it of the scroll test" to null, startedAt = now - it * 3_600.0) }
        compose.onNodeWithText("History").performClick()
        waitFor("Row 1 of the scroll test")
        compose.onNode(hasScrollToNodeAction()).performScrollToNode(hasText("Row 25 of the scroll test", substring = true))
        compose.onNodeWithText("Row 25 of the scroll test", substring = true).assertIsDisplayed().performClick()
        compose.onNodeWithText("Back").performClick()
        compose.onNodeWithText("Row 25 of the scroll test", substring = true).assertIsDisplayed()
    }

    @Test
    fun savedLinesAndTheSummaryGiveEachSpeakerTheColourTheyHadLive() {
        app.settings.change { it.display = it.display.copy(colorEachSpeaker = true, theme = DisplayPreferences.Theme.Dark) }
        seed("Colour test good morning" to "Dana", "Colour test how did you sleep" to "Avi", "Colour test fine thanks" to "Dana")
        compose.onNodeWithText("History").performClick()
        waitFor("Colour test good morning")
        compose.onNodeWithText("Colour test good morning", substring = true).performClick()
        compose.waitUntil(5_000) { shownLine("Colour test fine thanks") }
        // A saved line is one node to the screen reader, its name inside it
        // with no node of its own, so the name's colour is read from what
        // the line draws.
        val list = compose.onNode(hasScrollToNodeAction())
        for (name in listOf("Dana", "Avi")) {
            val expected = SpeakerColour.of(null, name, light = false)
            // The bar is part of its speaker's row to the screen reader, so
            // the row is scrolled to and the bar found in the unmerged tree.
            list.performScrollToNode(hasText(name) and hasText("%", substring = true))
            val bar = compose.onNodeWithTag("$SPEAKER_SHARE$name", useUnmergedTree = true).captureToImage().toPixelMap()
            assertTrue("$name's share of the talk not drawn in their colour", drawsIn(bar, expected))
            list.performScrollToNode(hasContentDescription("$name: Colour test", substring = true))
            val line = compose.onAllNodesWithContentDescription("$name: Colour test", substring = true)[0].captureToImage().toPixelMap()
            assertTrue("$name's lines not in their colour", drawsIn(line, expected))
        }
    }

    private fun drawsIn(pixels: PixelMap, colour: Color) = (0 until pixels.width).any { x -> (0 until pixels.height).any { y -> near(pixels[x, y], colour) } }

    private fun near(a: Color, b: Color) = abs(a.red - b.red) < 0.03f && abs(a.green - b.green) < 0.03f && abs(a.blue - b.blue) < 0.03f

    @Test
    fun backFromAStarredLineFarDownFindsTheStarredListWhereItWas() {
        val now = System.currentTimeMillis() / 1_000.0
        (1..30).forEach { starredConversation("Starred place test line $it of thirty", now - it * 3_600.0) }
        compose.onNodeWithText("History").performClick()
        waitFor("Starred lines")
        val total = store.listSummaries().sumOf { it.starredCount }
        compose.onNode(hasText("Starred lines") and hasText("$total")).performClick()
        compose.waitUntil(5_000) { shownLine("Starred place test line 1 of thirty") }
        compose.onNode(hasScrollToNodeAction()).performScrollToNode(hasContentDescription("Starred place test line 25 of thirty", substring = true))
        compose.onNodeWithContentDescription("Starred place test line 25 of thirty", substring = true).assertIsDisplayed().performClick()
        compose.waitUntil(5_000) { shownLine("Marked as important. Starred place test line 25 of thirty") }
        compose.onNodeWithText("Back").performClick()
        compose.onNodeWithContentDescription("Starred place test line 25 of thirty", substring = true).assertIsDisplayed()
    }

    @Test
    fun anOpenedConversationIsHeadedByItsDayAndTimeAndEndsWithWhatTranscribedIt() {
        val startedAt = System.currentTimeMillis() / 1_000.0 - 60
        seed("Heading test opening line" to null, "Heading test last line" to null, startedAt = startedAt)
        compose.onNodeWithText("History").performClick()
        waitFor("Heading test opening line")
        compose.onNodeWithText("Heading test opening line", substring = true).performClick()
        compose.waitUntil(5_000) { shownLine("Heading test last line") }
        compose.onNodeWithText("Today at ${clockTime(startedAt)}").assertIsDisplayed()
        compose.onNode(hasScrollToNodeAction()).performScrollToNode(hasText("Home computer"))
        compose.onNodeWithText("Home computer").assertIsDisplayed()
        val heading = compose.onNodeWithText("Today at ${clockTime(startedAt)}").getUnclippedBoundsInRoot()
        val first = compose.onNodeWithContentDescription("Heading test opening line", substring = true).getUnclippedBoundsInRoot()
        assertTrue("the heading is not above the lines", heading.bottom <= first.top)
    }

    @Test
    fun aSavedConversationIsListedUnderTodayAndReadsBackLineByLine() {
        seed("Device history opening line" to "Dana", "Device history second line" to "Dana")
        compose.onNodeWithText("History").performClick()
        waitFor("Today")
        compose.onNodeWithText("Today").assertExists()
        compose.onNodeWithText("Device history opening line", substring = true).performClick()
        compose.onNodeWithContentDescription("Dana: Device history opening line", substring = true).assertExists()
        compose.onNodeWithContentDescription("Device history second line", substring = true).assertExists()
        compose.onNodeWithText("Back").performClick()
        compose.onNodeWithText("Device history opening line", substring = true).assertExists()
        compose.onNodeWithText("Close").performClick()
        compose.onNodeWithText("Settings").assertExists()
    }

    @Test
    fun savingConversationsSwitchesOffAndOnAndTheFooterSaysWhichItIs() {
        app.settings.change { it.saveHistory = true }
        compose.onNodeWithText("History").performClick()
        waitFor("Conversations are saved on this phone")
        compose.onNodeWithText("Conversations are saved on this phone", substring = true).assertExists()
        compose.onNodeWithText("Save conversations").performClick()
        compose.waitForIdle()
        assertFalse(app.settings.current.value.saveHistory)
        compose.onNodeWithText("New conversations are not being saved.", substring = true).assertExists()
        compose.onNodeWithText("Save conversations").performClick()
        compose.waitForIdle()
        assertTrue(app.settings.current.value.saveHistory)
    }

    @Test
    fun aShorterKeepingTimeAsksBeforeDeletingOldConversations() {
        app.settings.change { it.historyRetention = HistoryRetention.Forever }
        val old = seed("Device history from long ago" to null, startedAt = System.currentTimeMillis() / 1_000.0 - 40 * 86_400)
        compose.onNodeWithText("History").performClick()
        waitFor("Automatic deletion")
        compose.onNodeWithText("Automatic deletion").performClick()
        compose.onNodeWithText("After a month").performClick()
        compose.onNodeWithText("old conversation", substring = true).assertExists()
        compose.onNodeWithText("Cancel").performClick()
        assertEquals(HistoryRetention.Forever, app.settings.current.value.historyRetention)
        assertNotNull(store.load(old))

        val shared = File(app.cacheDir, CaptionSession.SHARED_FOLDER).also { it.mkdirs() }.resolve("Conversation from Ozen.txt")
        shared.writeText("Device history from long ago")
        compose.onNodeWithText("Automatic deletion").performClick()
        compose.onNodeWithText("After a month").performClick()
        compose.onNodeWithText("Delete and continue this way").performClick()
        compose.waitUntil(5_000) { store.load(old) == null }
        compose.waitUntil(5_000) { !shared.exists() }
        assertEquals(HistoryRetention.Month, app.settings.current.value.historyRetention)
        compose.waitUntil(5_000) { compose.onAllNodesWithText("Device history from long ago", substring = true).fetchSemanticsNodes().isEmpty() }
    }

    @Test
    fun deletingAConversationAsksFirstThenRemovesItFromTheListAndThePhone() {
        val id = seed("Device history line to delete" to null)
        compose.onNodeWithText("History").performClick()
        waitFor("Device history line to delete")
        compose.onNodeWithText("Device history line to delete", substring = true).performClick()
        // The conversation is read off the main thread, which waitForIdle
        // doesn't wait for: its buttons appear once it has been read.
        openConversationAction("Delete")
        compose.onNodeWithText("Delete this conversation?").assertExists()
        compose.onNode(hasText("Settings → Diagnostics", substring = true) and hasAnyAncestor(isDialog())).assertExists()
        compose.onNodeWithText("Cancel").performClick()
        assertNotNull(store.load(id))

        openConversationAction("Delete")
        compose.onNode(hasText("Delete") and hasAnyAncestor(isDialog())).performClick()
        // The file is deleted off the main thread, the conversation closes a
        // moment after, and the list then reads the conversations again off
        // the main thread too: wait for that list, not for the file.
        compose.waitUntil(5_000) { store.load(id) == null }
        compose.waitUntil(5_000) {
            compose.onAllNodesWithText("History").fetchSemanticsNodes().isNotEmpty() &&
                compose.onAllNodesWithText("Device history line to delete", substring = true).fetchSemanticsNodes().isEmpty()
        }
        compose.waitForIdle()
        assertNull(store.load(id))
        compose.onNodeWithText("History").assertExists()
        compose.onNodeWithText("Device history line to delete", substring = true).assertDoesNotExist()
    }

    // History saved a star on the main thread: on a phone slow to write,
    // the screen froze until the conversation was written, and a write that
    // stuck could close the app as not responding. A star here says whether
    // it was saved on the main thread and how many were under way at once,
    // and a held one stays under way until the test lets it go.
    private class StarringConversation(vararg said: String, starredAtFirst: Boolean = false) : SavedConversations {
        val id: UUID = UUID.randomUUID()
        private val lines = said.map { UUID.randomUUID() }
        private val texts = lines.zip(said).toMap()
        private val starred: MutableSet<UUID> = ConcurrentHashMap.newKeySet<UUID>().also { if (starredAtFirst) it += lines }
        private val startedAt = System.currentTimeMillis() / 1_000.0 - 60
        private val nextHold = AtomicReference<CountDownLatch?>()
        private val underWay = AtomicInteger()
        val onMainThread = CopyOnWriteArrayList<Boolean>()
        val begun = AtomicInteger()
        val answered = AtomicInteger()
        val mostAtOnce = AtomicInteger()

        fun holdNextStar() = CountDownLatch(1).also(nextHold::set)

        private fun segment(line: UUID) = SavedSegment(line, texts.getValue(line), null, null, startedAt, true, isStarred = line in starred)

        override fun toggleStar(sessionID: UUID, segmentID: UUID, to: Boolean?): Boolean {
            onMainThread += Looper.myLooper() == Looper.getMainLooper()
            mostAtOnce.accumulateAndGet(underWay.incrementAndGet(), ::maxOf)
            begun.incrementAndGet()
            try {
                nextHold.getAndSet(null)?.await(20, TimeUnit.SECONDS)
                val now = to ?: (segmentID !in starred)
                if (now) starred += segmentID else starred -= segmentID
                return now
            } finally {
                underWay.decrementAndGet()
                answered.incrementAndGet()
            }
        }

        override fun load(id: UUID) = TranscriptSessionRecord(
            id = this.id,
            startedAt = startedAt,
            endedAt = startedAt + 30,
            engine = TranscriptionEngineKind.HomeServer,
            modelVariant = "home server",
            inputName = null,
            segments = lines.map(::segment),
        )

        override fun starredLines() = lines.filter { it in starred }.map { StarredLine(id, startedAt, segment(it), engine = TranscriptionEngineKind.HomeServer, model = "home server") }
        override fun isCurrent(id: UUID) = false
        override fun rename(id: UUID, title: String) = false
        override fun fixLine(sessionID: UUID, segmentID: UUID, heard: String, written: String) = WordFixResult.Unreadable
        override fun saveWordFix(heard: String, written: String, everyTime: Boolean) {}
        override fun wordFixes() = emptyList<WordFix>()
        override fun opened(id: UUID) {}
        override fun doneWith(id: UUID) {}
        override fun list() = emptyList<TranscriptSessionSummary>()
        override fun search(query: String) = emptyList<TranscriptSessionSummary>()
        override fun sizeOnDisk() = 0L
        override val lastSaveFailure: String? = null
        override fun delete(id: UUID) {}
        override fun deleteAll() {}
        override fun switchSaving(on: Boolean) {}
        override suspend fun keepFor(retention: HistoryRetention) {}
    }

    private fun showStarring(conversation: StarringConversation) {
        compose.runOnUiThread {
            compose.activity.setContent {
                ConversationScreen(conversation, conversation.id, query = "", marksUncertain = false, emphasizeNumbers = false, captionSize = 18.0, onClose = {}, languageCode = "en")
            }
        }
    }

    @Test
    fun aStarGivenInAConversationIsSavedOffTheMainThread() {
        val conversation = StarringConversation("Slow star test the pharmacy closes at nine")
        showStarring(conversation)
        compose.waitUntil(5_000) { shownLine("Slow star test the pharmacy closes at nine") }
        lineAction("Slow star test the pharmacy closes at nine", "Mark as important")
        compose.waitUntil(5_000) { conversation.answered.get() == 1 }

        assertEquals("the star was saved on the main thread", listOf(false), conversation.onMainThread.toList())
        compose.waitUntil(5_000) { shownLine("Marked as important. Slow star test the pharmacy closes at nine") }
    }

    // Saved on the main thread, two stars of one line asked at once were
    // saved one after the other. Each star the phone can't save is taken
    // back to what the line had before it, so the second must not begin
    // while the first may still be taken back.
    @Test
    fun twoStarsOfOneLineAskedAtOnceAreSavedOneAfterTheOther() {
        val conversation = StarringConversation("Twice star test the bus leaves at six")
        showStarring(conversation)
        compose.waitUntil(5_000) { shownLine("Twice star test the bus leaves at six") }
        val first = conversation.holdNextStar()
        try {
            val star = compose.onNodeWithContentDescription("Twice star test the bus leaves at six", substring = true).fetchSemanticsNode()
                .config[SemanticsActions.CustomActions].single { it.label == "Mark as important" }
            compose.runOnUiThread {
                star.action()
                star.action()
            }
            compose.waitUntil(5_000) { conversation.begun.get() == 1 }
            Thread.sleep(500)
            compose.waitForIdle()
            assertEquals("the second star began while the first was still being saved", 1, conversation.begun.get())
        } finally {
            first.countDown()
        }
        compose.waitUntil(5_000) { conversation.answered.get() == 2 }
        assertEquals(1, conversation.mostAtOnce.get())
    }

    @Test
    fun aStarTakenOffInStarredLinesIsSavedOffTheMainThread() {
        val conversation = StarringConversation("Slow unstar test the dentist at four", starredAtFirst = true)
        compose.runOnUiThread {
            compose.activity.setContent {
                StarredLinesScreen(conversation, marksUncertain = false, emphasizeNumbers = false, captionSize = 18.0, onClose = {}, languageCode = "en")
            }
        }
        compose.waitUntil(5_000) { shownLine("Slow unstar test the dentist at four") }
        lineAction("Slow unstar test the dentist at four", "Remove the star")
        compose.waitUntil(5_000) { conversation.answered.get() == 1 }

        assertEquals("the star was taken off on the main thread", listOf(false), conversation.onMainThread.toList())
        compose.waitUntil(5_000) { compose.onAllNodesWithContentDescription("Slow unstar test the dentist at four", substring = true).fetchSemanticsNodes().isEmpty() }
    }

    private fun answeredWithin(conversation: StarringConversation, count: Int): Int {
        val deadline = System.currentTimeMillis() + 5_000
        while (conversation.answered.get() < count && System.currentTimeMillis() < deadline) Thread.sleep(50)
        return conversation.answered.get()
    }

    // A star asked while another was being saved waited its turn in the
    // screen's own coroutine: leaving the conversation (turning the phone
    // makes it again) cancelled it, and the star was never given, with no
    // word said. The stars now wait their turn in the app.
    @Test
    fun aStarAskedWhileAnotherIsSavedIsStillGivenWhenTheConversationCloses() {
        val conversation = StarringConversation("Leaving star test the bus leaves at six", "Leaving star test the train leaves at seven")
        val open = mutableStateOf(true)
        compose.runOnUiThread {
            compose.activity.setContent {
                if (open.value) ConversationScreen(conversation, conversation.id, query = "", marksUncertain = false, emphasizeNumbers = false, captionSize = 18.0, onClose = {}, languageCode = "en")
            }
        }
        compose.waitUntil(5_000) { shownLine("Leaving star test the train leaves at seven") }
        val first = conversation.holdNextStar()
        try {
            lineAction("Leaving star test the bus leaves at six", "Mark as important")
            compose.waitUntil(5_000) { conversation.begun.get() == 1 }
            lineAction("Leaving star test the train leaves at seven", "Mark as important")
            compose.waitForIdle()
            compose.runOnUiThread { open.value = false }
            compose.waitForIdle()
        } finally {
            first.countDown()
        }
        assertEquals("the star asked while another was saved was never given", 2, answeredWithin(conversation, 2))
        assertEquals(2, conversation.starredLines().size)
    }

    // A star taken off in Starred lines and still being saved as the list
    // left the screen was read as still there when the list came back, and
    // stayed: the reading after the removal went with the old list.
    @Test
    fun aStarTakenOffInStarredLinesStaysOffWhenTheListComesBackBeforeItIsSaved() {
        val conversation = StarringConversation("Returning unstar test the dentist at four", starredAtFirst = true)
        val open = mutableStateOf(true)
        compose.runOnUiThread {
            compose.activity.setContent {
                if (open.value) StarredLinesScreen(conversation, marksUncertain = false, emphasizeNumbers = false, captionSize = 18.0, onClose = {}, languageCode = "en")
            }
        }
        compose.waitUntil(5_000) { shownLine("Returning unstar test the dentist at four") }
        val removal = conversation.holdNextStar()
        try {
            lineAction("Returning unstar test the dentist at four", "Remove the star")
            compose.waitUntil(5_000) { conversation.begun.get() == 1 }
            compose.runOnUiThread { open.value = false }
            compose.waitForIdle()
            compose.runOnUiThread { open.value = true }
            compose.waitForIdle()
        } finally {
            removal.countDown()
        }
        assertEquals(1, answeredWithin(conversation, 1))
        compose.waitUntil(5_000) { compose.onAllNodesWithText("No starred lines").fetchSemanticsNodes().isNotEmpty() }
        assertFalse("the line whose star came off was back in Starred lines", shownLine("Returning unstar test the dentist at four"))
    }
}
