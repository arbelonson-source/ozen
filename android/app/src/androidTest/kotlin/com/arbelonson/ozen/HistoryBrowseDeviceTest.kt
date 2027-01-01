package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsNotSelected
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasScrollToIndexAction
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performImeAction
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performScrollToIndex
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTextReplacement
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import com.arbelonson.ozen.core.HistoryRetention
import com.arbelonson.ozen.core.TranscriptHistoryStore
import com.arbelonson.ozen.core.TranscriptSessionSummary
import com.arbelonson.ozen.core.TranscriptionEngineKind
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.OzenTheme
import java.util.UUID
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

class HistoryBrowseDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    @Test
    fun searchLensFollowsReadingDirectionWithoutResizingAndRestsInTheSamePlaceWithoutMotion() {
        val travel = mutableFloatStateOf(0f)
        val direction = mutableStateOf(LayoutDirection.Rtl)
        val still = mutableStateOf(false)
        compose.runOnUiThread {
            compose.activity.setContent {
                CompositionLocalProvider(LocalLayoutDirection provides direction.value) {
                    Box(Modifier.testTag("lens")) {
                        HistorySearchIllustration(if (still.value) null else travel)
                    }
                }
            }
        }
        val art = compose.onNodeWithTag("lens")
        val size = art.fetchSemanticsNode().size
        fun lensCenter(): Float {
            val pixels = art.captureToImage().toPixelMap()
            assertEquals(size, art.fetchSemanticsNode().size)
            val yellow = (0 until pixels.width).filter { x ->
                val color = pixels[x, pixels.height / 2]
                color.red > 0.9f && color.green > 0.7f && color.blue < 0.4f
            }
            assertTrue(yellow.isNotEmpty())
            return (yellow.first() + yellow.last()) / (2f * pixels.width)
        }
        val start = lensCenter()
        compose.runOnIdle { travel.floatValue = 1f }
        val end = lensCenter()
        assertTrue(start - end > 0.18f)
        compose.runOnIdle { still.value = true }
        assertEquals(end, lensCenter(), 0.01f)
        compose.runOnIdle { direction.value = LayoutDirection.Ltr }
        assertEquals(1f - end, lensCenter(), 0.03f)
    }

    @Test
    fun restoringHistoryKeepsTheFirstVisibleResultWhenSearchMovesAboveTheList() {
        val now = System.currentTimeMillis() / 1_000.0
        val rows = (1..30).map {
            TranscriptSessionSummary(
                id = UUID.randomUUID(), startedAt = now, endedAt = null, segmentCount = 2,
                preview = "Clinic visit $it.", engine = TranscriptionEngineKind.HomeServer,
            )
        }
        val scale = mutableStateOf<Float?>(1.3f)
        compose.runOnUiThread {
            val app = compose.activity.application as OzenApplication
            val conversations = object : SavedConversations by app.captions.savedConversations {
                override suspend fun historyForDisplay(query: String): TranscriptHistoryStore.Listing {
                    val previews = if (query.isEmpty()) rows.map { it.copy(preview = "Opening words") }
                    else rows.filter { it.preview.contains(query) }
                    return TranscriptHistoryStore.Listing(previews, null, 0)
                }

                override val lastSaveFailure: String? = null
                override fun sizeOnDisk() = 0L
            }
            compose.activity.setContent {
                val saved = rememberSaveableStateHolder()
                val height = LocalWindowInfo.current.containerSize.height
                val fontScale = scale.value
                if (height > 0 && fontScale != null) saved.SaveableStateProvider("history") {
                    CompositionLocalProvider(LocalDensity provides Density(height / 800f, fontScale)) {
                        OzenTheme(dark = true) {
                            HistoryScreen(conversations, true, HistoryRetention.Forever, false, false, 30.0, onClose = {}, languageCode = "en")
                        }
                    }
                }
            }
        }
        val inList = hasAnyAncestor(hasScrollToIndexAction())
        val results = compose.onAllNodesWithText("Clinic visit ", substring = true)
        fun firstVisibleResult(): String {
            val first = results.fetchSemanticsNodes().filter { it.boundsInRoot.height > 0f }.minBy { it.boundsInRoot.top }
            return first.config[SemanticsProperties.Text].first { "Clinic visit " in it.text }.text
        }
        compose.waitUntil(5_000) { compose.onAllNodes(hasSetTextAction()).fetchSemanticsNodes().isNotEmpty() }
        compose.onNode(hasSetTextAction()).assert(inList).performTextReplacement("Clinic")
        compose.waitUntil(5_000) { results.fetchSemanticsNodes().isNotEmpty() }
        compose.onNode(hasScrollToIndexAction()).performScrollToIndex(8)
        val before = firstVisibleResult()
        assertTrue(before.contains("Clinic visit 7."))

        compose.runOnIdle { scale.value = null }
        compose.onNode(hasScrollToIndexAction()).assertDoesNotExist()
        compose.runOnIdle { scale.value = 1f }
        compose.waitUntil(5_000) { results.fetchSemanticsNodes().isNotEmpty() }
        compose.onNode(hasSetTextAction()).assertIsDisplayed().assert(inList.not()).assert(hasText("Clinic"))
        assertEquals(before, firstVisibleResult())

        compose.runOnIdle { scale.value = null }
        compose.onNode(hasScrollToIndexAction()).assertDoesNotExist()
        compose.runOnIdle { scale.value = 1.3f }
        compose.waitUntil(5_000) { results.fetchSemanticsNodes().isNotEmpty() }
        assertEquals(before, firstVisibleResult())
    }

    @Test
    fun failedScheduledDeletionShowsWhileCompactSettingsStayCollapsed() {
        val row = TranscriptSessionSummary(
            id = UUID.randomUUID(), startedAt = System.currentTimeMillis() / 1_000.0, endedAt = null, segmentCount = 1,
            preview = "Clinic", engine = TranscriptionEngineKind.HomeServer,
        )
        val failed = kotlinx.coroutines.flow.MutableStateFlow(true)
        val retention = mutableStateOf(HistoryRetention.Month)
        compose.runOnUiThread {
            val app = compose.activity.application as OzenApplication
            val conversations = object : SavedConversations by app.captions.savedConversations {
                override suspend fun historyForDisplay(query: String) =
                    TranscriptHistoryStore.Listing(listOf(row), emptyList(), 0, expiryFailed = failed)

                override val lastSaveFailure: String? = null
                override fun sizeOnDisk() = 0L
            }
            compose.activity.setContent {
                val height = LocalWindowInfo.current.containerSize.height
                if (height > 0) CompositionLocalProvider(LocalDensity provides Density(height / 800f, 1.3f)) {
                    OzenTheme(dark = true) {
                        HistoryScreen(conversations, true, retention.value, false, false, 30.0, onClose = {}, languageCode = "en")
                    }
                }
            }
        }
        val title = tr("המחיקה נכשלה", "Deletion failed")
        val message = tr(
            "מה שלא נמחק עדיין שמור בטלפון. אפשר לנסות שוב.",
            "What wasn’t deleted is still saved on the phone. You can try again.",
        )
        val settings = tr("שמירת שיחות", "Saving conversations")
        val control = tr("מחיקה אוטומטית", "Automatic deletion")
        compose.waitUntil(5_000) { compose.onAllNodesWithText(title).fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText(title).assertIsDisplayed()
        compose.onNodeWithText(message).assertIsDisplayed()
        compose.onNodeWithText(settings).assertIsDisplayed()
        compose.onNodeWithText(control).assertDoesNotExist()
        compose.onNode(isDialog()).assertDoesNotExist()

        compose.runOnIdle { failed.value = false }
        compose.onNodeWithText(title).assertDoesNotExist()
        compose.runOnIdle { failed.value = true }
        compose.onNodeWithText(title).assertIsDisplayed()
        // Never deletes nothing by age, but cleanup still unfinished is retried and stays reported.
        compose.runOnIdle { retention.value = HistoryRetention.Forever }
        compose.onNodeWithText(title).assertIsDisplayed()
        compose.onNodeWithText(message).assertIsDisplayed()
        compose.runOnIdle { failed.value = false }
        compose.onNodeWithText(title).assertDoesNotExist()
        compose.onNodeWithText(message).assertDoesNotExist()
        compose.onNodeWithText(settings).assertIsDisplayed()
    }

    @Test
    fun showAllConversationsResetsTheSpeakerAndTheWordsTogether() {
        val now = System.currentTimeMillis() / 1_000.0
        fun session(speaker: String, text: String) = TranscriptSessionSummary(
            id = UUID.randomUUID(), startedAt = now, endedAt = null, segmentCount = 1,
            preview = text, engine = TranscriptionEngineKind.HomeServer, speakerNames = listOf(speaker),
        )
        val rows = listOf(session("Noa", "Library"), session("Dana", "Clinic"))
        compose.runOnUiThread {
            val app = compose.activity.application as OzenApplication
            val conversations = object : SavedConversations by app.captions.savedConversations {
                override suspend fun historyForDisplay(query: String) =
                    TranscriptHistoryStore.Listing(rows.filter { it.preview.contains(query) }, null, 0)

                override fun sizeOnDisk() = 0L
            }
            compose.activity.setContent {
                OzenTheme(dark = true) {
                    HistoryScreen(conversations, true, HistoryRetention.Forever, false, false, 30.0, onClose = {}, languageCode = "en")
                }
            }
        }
        val noa = "speakerChip:Noa"
        compose.waitUntil(5_000) { compose.onAllNodesWithTag(noa).fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithTag(noa).performClick().assertIsSelected()
        compose.onNode(hasSetTextAction()).performTextInput("Clinic")
        compose.onNode(hasSetTextAction()).performImeAction()
        val showAll = tr("הצגת כל השיחות", "Show all conversations")
        val deleteAll = tr("מחיקת הכול", "Delete all")
        compose.waitUntil(5_000) { compose.onAllNodesWithText(showAll).fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText(deleteAll).assertIsNotEnabled()
        compose.onNodeWithText(showAll).performScrollTo().performClick()
        compose.waitUntil(5_000) {
            compose.onAllNodesWithText(showAll).fetchSemanticsNodes().isEmpty() &&
                compose.onAllNodesWithTag(noa).fetchSemanticsNodes().isNotEmpty()
        }
        compose.onNodeWithTag(noa).assertIsNotSelected()
        compose.onNodeWithTag("speakerChip:Dana").assertIsNotSelected()
        compose.onNodeWithContentDescription(tr("ניקוי", "Clear")).assertDoesNotExist()
        compose.onNodeWithText(showAll).assertDoesNotExist()
        compose.onNodeWithText(deleteAll).assertIsEnabled()
    }
}
