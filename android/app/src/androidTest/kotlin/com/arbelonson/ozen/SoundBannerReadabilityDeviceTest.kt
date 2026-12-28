package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.assertHasClickAction
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.arbelonson.ozen.core.SoundAlert
import com.arbelonson.ozen.core.SoundEventCatalog
import com.arbelonson.ozen.ui.OzenTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class SoundBannerReadabilityDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    @Test
    fun liveAndMissedSoundsDismissIndependentlyWithTalkBack() {
        val alarm = SoundAlert(event = SoundEventCatalog.event("smoke_detector")!!, confidence = 1.0, timestamp = 0.0)
        val bell = SoundAlert(event = SoundEventCatalog.event("door_bell")!!, confidence = 1.0, timestamp = 0.0)
        val dismissed = mutableListOf<String>()
        compose.runOnUiThread {
            compose.activity.setContent {
                OzenTheme(dark = true, highContrast = true) {
                    CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Rtl) {
                        Column {
                            SoundAlertBanner(alarm) { dismissed += "alarm" }
                            MissedSoundBanner(MissedSound(bell, "14:05")) { dismissed += "bell" }
                        }
                    }
                }
            }
        }
        compose.onNodeWithTag(MISSED_SOUND).assertHasClickAction().performSemanticsAction(SemanticsActions.Dismiss)
        compose.runOnIdle { assertEquals(listOf("bell"), dismissed) }
        compose.onNodeWithText(alarm.event.name).assertHasClickAction().performSemanticsAction(SemanticsActions.Dismiss)
        compose.runOnIdle { assertEquals(listOf("bell", "alarm"), dismissed) }
    }

    @Test
    fun aWarningWithoutACloseButtonUsesTheSpaceForItsWords() {
        val title = "Sound alerts unavailable"
        compose.runOnUiThread {
            compose.activity.setContent {
                OzenTheme(dark = false) {
                    CompositionLocalProvider(LocalDensity provides Density(LocalDensity.current.density, fontScale = 1.2f)) {
                        Column(Modifier.width(280.dp)) {
                            NoticeBanner(soundIcon("alarm"), NoticeTone.Emergency, title, "Try again", Modifier.testTag("warning"))
                        }
                    }
                }
            }
        }
        val layouts = mutableListOf<TextLayoutResult>()
        compose.onNodeWithText(title, useUnmergedTree = true)
            .performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
        val room = layouts.single().layoutInput.constraints.maxWidth
        val width = compose.onNodeWithTag("warning").fetchSemanticsNode().size.width
        assertTrue("only $room of $width px for the warning", room >= width * 0.66f)
    }
}
