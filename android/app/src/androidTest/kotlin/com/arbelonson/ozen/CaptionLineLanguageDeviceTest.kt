package com.arbelonson.ozen

import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.PipelinePhase
import com.arbelonson.ozen.core.TranscriptSegment
import com.arbelonson.ozen.core.UILanguage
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

    private val app = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext as OzenApplication
    private val spokenBefore = app.settings.current.value.spokenLanguage

    @After
    fun clear() {
        compose.runOnUiThread {
            app.settings.change { it.spokenLanguage = spokenBefore }
            CaptionState.clear()
        }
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

    private fun showHeardIn(language: String, text: String) {
        val line = TranscriptSegment(id = UUID.randomUUID(), text = text, isCommitted = true, startTimestamp = 0.0, lastUpdateTimestamp = 0.0, languageCode = language)
        compose.runOnUiThread {
            CaptionState.show(PipelinePhase.Paused, engine = null, interruptedBySystem = false, scheduledRetry = null, segments = listOf(line), languageCode = "en")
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

    @Test
    fun aLineIsReadInTheLanguageItWasHeardInAfterTheSettingChanged() {
        assumeTrue(Locale.getDefault().language == "en")
        compose.runOnUiThread { app.settings.change { it.spokenLanguage = UILanguage.English } }
        showHeardIn("he", "10:30")
        assertEquals(listOf("he"), spokenLanguages("10:30"))
    }
}
