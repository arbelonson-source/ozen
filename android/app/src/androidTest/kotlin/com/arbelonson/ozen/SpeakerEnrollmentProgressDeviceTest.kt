package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.ui.OzenTheme
import org.junit.After
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class SpeakerEnrollmentProgressDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()
    private var previousLanguage: UILanguage? = null

    @After
    fun restoreState() {
        compose.runOnUiThread {
            SpeakerRecordings.progress.value = null
            previousLanguage?.let { Localization.language = it }
        }
    }

    @Test
    fun elapsedTimeAndInputLevelStayDistinctUntilSavingAtLargeText() {
        compose.runOnUiThread {
            val speakers = (compose.activity.application as OzenApplication).captions
            previousLanguage = Localization.language
            Localization.language = UILanguage.English
            SpeakerRecordings.progress.value = 0.05
            compose.activity.setContent {
                CompositionLocalProvider(LocalDensity provides Density(LocalDensity.current.density, fontScale = 2f)) {
                    OzenTheme(dark = false) {
                        Box(Modifier.width(320.dp)) { SpeakerEnrollmentScreen(speakers, onClose = {}) }
                    }
                }
            }
        }
        compose.onNodeWithText("Recording… 1/30 seconds")
            .assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "1 second of 30 seconds"))
        compose.onNodeWithContentDescription("Input level").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("Stop without saving").performScrollTo().assertIsDisplayed().assertHeightIsAtLeast(48.dp)

        compose.runOnIdle { SpeakerRecordings.progress.value = 0.999 }
        compose.onNodeWithText("Recording… 29/30 seconds")
            .assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "29 seconds of 30 seconds"))
        compose.onNodeWithText("99%").assertDoesNotExist()
        compose.onNodeWithText("Stop without saving").assertExists()

        compose.runOnIdle { SpeakerRecordings.progress.value = 1.0 }
        compose.onNodeWithText("Saving the voiceprint…").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("100%").assertDoesNotExist()
        compose.onNodeWithContentDescription("Input level").assertDoesNotExist()
        compose.onNodeWithText("Stop without saving").assertDoesNotExist()
    }
}
