package com.arbelonson.ozen

import android.app.Activity
import android.app.Instrumentation
import android.content.Intent
import android.os.Bundle
import android.os.Debug
import android.util.Log
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasScrollToNodeAction
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeUp
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextClearance
import androidx.compose.ui.test.performTextInput
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.LongLecture
import com.arbelonson.ozen.core.TranscriptHistoryStore
import java.io.File
import java.util.concurrent.CopyOnWriteArrayList
import org.junit.After
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class LongLectureDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val app = instrumentation.targetContext.applicationContext as OzenApplication
    private val store = TranscriptHistoryStore(File(app.filesDir, CaptionSession.HISTORY_FOLDER))
    private val savingBefore = app.settings.current.value.saveHistory
    private val seeded = mutableListOf<java.util.UUID>()
    private val steps = LinkedHashMap<String, Long>()

    @After
    fun restore() {
        seeded.forEach(store::delete)
        File(app.cacheDir, CaptionSession.SHARED_FOLDER).deleteRecursively()
        app.settings.change { it.saveHistory = savingBefore }
    }

    private fun took(step: String, work: () -> Unit) {
        val before = System.nanoTime()
        work()
        val millis = (System.nanoTime() - before) / 1_000_000
        steps[step] = millis
        instrumentation.sendStatus(2, Bundle().apply { putString("longlecture", "$step: $millis ms") })
        Log.i("OzenLongLecture", "$step: $millis ms")
    }

    private fun searchField() = compose.onNode(hasSetTextAction())

    private fun waitForSearchField() = compose.waitUntil(30_000) { compose.onAllNodes(hasSetTextAction()).fetchSemanticsNodes().isNotEmpty() }

    private fun waitFor(text: String, timeout: Long = 90_000) = compose.waitUntil(timeout) {
        compose.onAllNodesWithText(text, substring = true).fetchSemanticsNodes().isNotEmpty()
    }

    private fun line(text: String) = (hasContentDescription(text, substring = true) or hasText(text, substring = true)) and hasClickAction().not()

    private fun waitForLine(text: String, timeout: Long = 90_000) = compose.waitUntil(timeout) {
        compose.onAllNodes(line(text)).fetchSemanticsNodes().isNotEmpty()
    }

    private var pssBefore = 0L

    private fun memory(step: String) {
        repeat(2) { Runtime.getRuntime().gc() }
        val info = Debug.MemoryInfo().also(Debug::getMemoryInfo)
        val heap = (Runtime.getRuntime().totalMemory() - Runtime.getRuntime().freeMemory()) / 1_048_576
        steps["$step java heap MB"] = heap
        // An earlier test can leave a speech model loaded, so count only what the lecture adds.
        if (step == "before") pssBefore = info.totalPss / 1_024L
        steps["$step added PSS MB"] = info.totalPss / 1_024L - pssBefore
        instrumentation.sendStatus(2, Bundle().apply { putString("longlecture", "$step: java heap $heap MB, total PSS ${info.totalPss / 1_024} MB") })
    }

    private companion object {
        val BUDGETS = mapOf(
            "History list shows the lecture" to 10_000L,
            "open: first line shown" to 15_000L,
            "open: summary and numbers shown" to 15_000L,
            "share as .srt" to 10_000L,
            "scroll to the end: jump to the last line" to 5_000L,
            "scroll to the end: flicking" to 90_000L,
            "flicks to the end" to 300L,
            "search quokka" to 10_000L,
            "open from the search: line shown" to 20_000L,
            "search zeppelin" to 10_000L,
            "open java heap MB" to 64L,
            "end java heap MB" to 64L,
            "after java heap MB" to 64L,
            "open added PSS MB" to 150L,
            "end added PSS MB" to 150L,
            "after added PSS MB" to 150L,
        )
    }

    @Test
    fun aThreeHourLectureOpensScrollsSearchesAndSharesWithinTheBudgets() {
        val assets = instrumentation.context.assets
        val lecture = LongLecture.parse(assets.open("logic/long-lecture.json").bufferedReader().use { it.readText() })
        val now = System.currentTimeMillis() / 1_000.0
        val made = lecture.record()
        val shift = now - 4 * 3_600 - made.startedAt
        val record = made.copy(
            startedAt = made.startedAt + shift,
            endedAt = made.endedAt?.plus(shift),
            segments = made.segments.map { it.copy(startTimestamp = it.startTimestamp + shift) },
            title = "Lecture seven fourteen",
        )
        app.settings.change { it.saveHistory = true }
        store.save(record)
        seeded += record.id
        val started = CopyOnWriteArrayList<Intent>()
        val sheet = object : Instrumentation.ActivityMonitor() {
            override fun onStartActivity(intent: Intent): Instrumentation.ActivityResult {
                started += intent
                return Instrumentation.ActivityResult(Activity.RESULT_CANCELED, null)
            }
        }
        instrumentation.addMonitor(sheet)
        try {
            fun probe(text: String): String {
                val words = text.trimEnd('.', '?').split(' ')
                val start = words.indices.firstOrNull { index -> (index until minOf(index + 3, words.size)).all { words[it].none(Char::isDigit) } && index + 3 <= words.size } ?: 0
                return words.drop(start).take(3).joinToString(" ")
            }
            val first = probe(record.segments.first().text)
            val last = probe(record.segments.last().text)
            memory("before")
            took("History list shows the lecture") {
                compose.onNodeWithText("History").performClick()
                waitFor("Lecture seven fourteen")
            }
            took("open: first line shown") {
                compose.onNodeWithText("Lecture seven fourteen", substring = true).performClick()
                waitForLine(first)
            }
            took("open: summary and numbers shown") { waitFor("Numbers mentioned") }
            memory("open")
            took("share as .srt") {
                compose.onNodeWithText("Share as subtitles (.srt)").performClick()
                compose.waitUntil(60_000) { started.isNotEmpty() }
            }
            val list = compose.onNode(hasScrollToNodeAction())
            took("scroll to the end: jump to the last line") {
                val items = list.fetchSemanticsNode().config.getOrNull(SemanticsProperties.CollectionInfo)?.rowCount ?: (record.segments.size + 5)
                list.performSemanticsAction(SemanticsActions.ScrollToIndex) { it(items - 1) }
                waitForLine(last)
            }
            list.performSemanticsAction(SemanticsActions.ScrollToIndex) { it(0) }
            compose.waitForIdle()
            var flicks = 0
            took("scroll to the end: flicking") {
                while (compose.onAllNodes(line(last)).fetchSemanticsNodes().isEmpty() && flicks < 400) {
                    list.performTouchInput { swipeUp(startY = height * 0.9f, endY = height * 0.1f, durationMillis = 100) }
                    flicks++
                }
            }
            steps["flicks to the end"] = flicks.toLong()
            instrumentation.sendStatus(2, Bundle().apply { putString("longlecture", "flicks to the end: $flicks") })
            memory("end")
            compose.onNodeWithText("Back").performClick()
            waitForSearchField()
            for (word in listOf(lecture.nearEndWord, lecture.absentWord)) {
                took("search $word") {
                    searchField().performTextInput(word)
                    if (word == lecture.absentWord) waitFor("Nothing found")
                    else compose.waitUntil(90_000) { compose.onAllNodes(hasText(word, substring = true) and hasSetTextAction().not()).fetchSemanticsNodes().isNotEmpty() }
                }
                if (word == lecture.nearEndWord) {
                    took("open from the search: line shown") {
                        compose.onNodeWithText("Lecture seven fourteen", substring = true).performClick()
                        waitFor("Share as subtitles")
                        waitForLine(word)
                    }
                    compose.onNodeWithText("Back").performClick()
                    waitForSearchField()
                }
                searchField().performTextClearance()
            }
            memory("after")
            val tooSlow = BUDGETS.filter { (step, budget) -> (steps[step] ?: Long.MAX_VALUE) > budget }
            assertTrue("Over budget (step, budget, took): " + tooSlow.map { Triple(it.key, it.value, steps[it.key]) }, tooSlow.isEmpty())
        } finally {
            instrumentation.removeMonitor(sheet)
        }
    }
}
