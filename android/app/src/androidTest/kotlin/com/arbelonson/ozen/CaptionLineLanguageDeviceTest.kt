package com.arbelonson.ozen

import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.arbelonson.ozen.core.PipelinePhase
import com.arbelonson.ozen.core.TranscriptSegment
import java.util.Locale
import java.util.UUID
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class CaptionLineLanguageDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    @After
    fun clear() {
        compose.runOnUiThread { CaptionState.clear() }
    }

    private fun show(vararg texts: String) {
        val lines = texts.mapIndexed { at, text ->
            TranscriptSegment(id = UUID.randomUUID(), text = text, isCommitted = true, startTimestamp = at.toDouble(), lastUpdateTimestamp = at.toDouble())
        }
        compose.runOnUiThread {
            CaptionState.show(PipelinePhase.Paused, engine = null, interruptedBySystem = false, scheduledRetry = null, segments = lines)
        }
        compose.waitForIdle()
    }

    private fun spokenLanguages(words: String): List<String> {
        val node = compose.onAllNodes(hasText(words, substring = true)).fetchSemanticsNodes().first()
        val spoken = node.config[SemanticsProperties.Text].single()
        return spoken.spanStyles.mapNotNull { span -> span.item.localeList?.firstOrNull()?.language }
    }

    @Test
    fun aHebrewLineOnAnEnglishPhoneIsHandedToTheScreenReaderInHebrew() {
        assumeTrue(Locale.getDefault().language == "en")
        show("שלום מה נשמע")
        assertEquals(listOf("he"), spokenLanguages("שלום"))
    }

    @Test
    fun anEnglishLineOnAnEnglishPhoneNeedsNoOtherVoice() {
        assumeTrue(Locale.getDefault().language == "en")
        show("see you at ten")
        assertTrue(spokenLanguages("see you").isEmpty())
    }
}
