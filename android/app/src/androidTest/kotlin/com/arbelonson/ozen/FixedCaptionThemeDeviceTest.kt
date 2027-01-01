package com.arbelonson.ozen

import android.content.res.Configuration
import android.os.ParcelFileDescriptor
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.AppLanguage
import com.arbelonson.ozen.core.DisplayPreferences
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.PipelinePhase
import com.arbelonson.ozen.core.SettingsStore
import com.arbelonson.ozen.core.TranscriptSegment
import com.arbelonson.ozen.core.tr
import java.io.File
import java.util.UUID
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class FixedCaptionThemeDeviceTest {
    @get:Rule val compose = createAndroidComposeRule<MainActivity>()

    @Test
    fun oceanSurvivesNightModeAndReopeningSettings() =
        verifyTheme(DisplayPreferences.Theme.Ocean, Color(0xFF071C2C))

    @Test
    fun paperSurvivesNightModeAndReopeningSettings() =
        verifyTheme(DisplayPreferences.Theme.Paper, Color(0xFFFFF8EB))

    private fun verifyTheme(theme: DisplayPreferences.Theme, background: Color) {
        val app = compose.activity.application as OzenApplication
        val before = app.settings.current.value
        val nightBefore = nightCommand().substringAfter("Night mode: ", "").trim()
        check(nightBefore.isNotEmpty()) { "Could not read the phone’s night mode" }
        try {
            for (language in listOf(AppLanguage.English, AppLanguage.Hebrew)) {
                app.settings.change {
                    it.appLanguage = language
                    it.display = DisplayPreferences.default.copy(theme = DisplayPreferences.Theme.MatchPhone, autoHideControls = false)
                }
                compose.activityRule.scenario.recreate()
                compose.waitUntil(10_000) { Localization.language == language.chosen }
                checkSettings(theme, background, select = true)
                assertTrue(app.settings.waitForWrites())
                assertEquals(theme, SettingsStore(File(app.filesDir, "ozen-settings.json")).load().display.theme)

                val text = tr("רכבת בשעה 18:30", "Train at 18:30")
                val line = TranscriptSegment(
                    UUID.randomUUID(), text, isCommitted = true, startTimestamp = 0.0, lastUpdateTimestamp = 0.0,
                    languageCode = Localization.language.languageCode,
                )
                compose.runOnUiThread {
                    CaptionState.show(PipelinePhase.Listening, engine = null, interruptedBySystem = false, scheduledRetry = null, segments = listOf(line))
                }
                val caption = compose.onNodeWithText(tr("רכבת", "Train"), substring = true)
                caption.assertBackground(background)
                val dark = nightMask() != Configuration.UI_MODE_NIGHT_YES
                nightCommand(if (dark) "yes" else "no")
                val expected = if (dark) Configuration.UI_MODE_NIGHT_YES else Configuration.UI_MODE_NIGHT_NO
                compose.waitUntil(10_000) { nightMask() == expected }
                caption.assertBackground(background)
                checkSettings(theme, background, select = false)
            }
        } finally {
            nightCommand(nightBefore)
            app.settings.change {
                it.display = before.display
                it.appLanguage = before.appLanguage
            }
            StartCaptionsRequest.applyAppLanguage(app.settings)
            compose.runOnUiThread { CaptionState.clear() }
        }
    }

    private fun checkSettings(theme: DisplayPreferences.Theme, background: Color, select: Boolean) {
        compose.onNodeWithText(tr("הגדרות", "Settings")).performClick()
        compose.onNodeWithTag("colorsRow").performScrollTo().performClick()
        val tile = compose.onNode(hasText(CaptionTheme.name(theme)) and hasClickAction(), useUnmergedTree = true).performScrollTo()
        if (select) tile.performClick()
        tile.assertIsSelected().assertBackground(if (CaptionTheme.of(theme, true).isLight) Color(0xFFF2F2F2) else Color(0xFF282828), tile = true)
        compose.onNodeWithTag("closeColors").performClick()
        val sample = tr("שלום סבתא, נגיע בשש עם שלושה ילדים.", "Hello, Grandma, we’ll arrive at six with three kids.")
        compose.onNodeWithText(sample).performScrollTo().assertBackground(background)
        compose.onNodeWithText(tr("סגירה", "Close")).performScrollTo().performClick()
        compose.waitForIdle()
    }

    private fun SemanticsNodeInteraction.assertBackground(expected: Color, tile: Boolean = false) {
        val pixels = assertIsDisplayed().captureToImage().toPixelMap()
        val height = if (tile) pixels.height / 2 else pixels.height
        var samples = 0
        var matches = 0
        for (y in 0 until height step 4) {
            for (x in 0 until pixels.width step 4) {
                samples++
                if (pixels[x, y].toArgb() == expected.toArgb()) matches++
            }
        }
        assertTrue("${Localization.language} expected $expected in the background, found $matches of $samples pixels", matches * 2 > samples)
    }

    private fun nightMask() = compose.activity.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK

    private fun nightCommand(mode: String = ""): String {
        val automation = InstrumentationRegistry.getInstrumentation().uiAutomation
        return ParcelFileDescriptor.AutoCloseInputStream(automation.executeShellCommand("cmd uimode night $mode"))
            .bufferedReader().use { it.readText() }
    }
}
