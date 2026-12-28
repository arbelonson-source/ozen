package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.width
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.arbelonson.ozen.core.SoundAlertPreferences
import com.arbelonson.ozen.core.SoundEvent
import com.arbelonson.ozen.core.SoundEventCatalog
import com.arbelonson.ozen.core.SoundNearMisses
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.OzenTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class SoundAlertHierarchyDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    @Test
    fun faintSoundSwitchesNameTheirOwnSoundAndRespectTheAlertLevel() {
        val preferences = mutableStateOf(SoundAlertPreferences())
        val sounds = listOf("door_bell", "knock")
        compose.runOnUiThread {
            compose.activity.setContent {
                OzenTheme(dark = true, highContrast = true) {
                    SoundAlertsScreen(
                        preferences = preferences.value,
                        onChange = { preferences.value = it },
                        nearMiss = { if (it.identifier in sounds) SoundNearMisses.Entry(it.identifier, 0.47, 0.0) else null },
                        onFeel = { _, _ -> }, onSoundsOnly = {}, onClose = {},
                    )
                }
            }
        }
        val hint = tr("נשמע ב־%1%, קצת חלש מדי", "Heard at %1%, a bit too faint", listOf("47"))
        fun switchFor(id: String, reason: String = hint) = compose.onNode(
            hasText(reason) and hasContentDescription(SoundEventCatalog.event(id)!!.name, substring = true),
        )
        switchFor("door_bell").performScrollTo().assertIsOff().performClick()
        switchFor("door_bell").assertIsOn()
        switchFor("knock").assertIsOff()
        compose.runOnIdle {
            assertEquals(setOf("door_bell"), preferences.value.sensitiveIdentifiers)
            preferences.value = preferences.value.copy(minimumImportance = SoundEvent.Importance.Critical)
                .withSensitive("smoke_detector", true)
        }
        switchFor("door_bell").assertIsNotEnabled()
        val undo = tr("יש התראה גם על צליל חלש. הקישו כדי לבטל.", "Alerts on a faint sound too. Tap to undo.")
        val saved = switchFor("smoke_detector", undo)
        saved.performScrollTo().assertIsOn().performClick()
        saved.assertDoesNotExist()
        compose.runOnIdle {
            assertFalse(preferences.value.isMuted("smoke_detector"))
            assertEquals(setOf("door_bell"), preferences.value.sensitiveIdentifiers)
        }
    }

    private fun showNotice(title: String, width: Int, scale: Float): TextUnit {
        var titleSize = TextUnit.Unspecified
        compose.runOnUiThread {
            compose.activity.setContent {
                OzenTheme(dark = false) {
                    CompositionLocalProvider(
                        LocalDensity provides Density(LocalDensity.current.density, fontScale = scale),
                        LocalLayoutDirection provides LayoutDirection.Rtl,
                    ) {
                        titleSize = MaterialTheme.typography.titleMedium.fontSize
                        Column(Modifier.width(width.dp)) {
                            NoticeBanner(soundIcon("alarm"), NoticeTone.Emergency, title, "Attention!") {
                                BannerClose("Close", LocalContentColor.current) {}
                            }
                        }
                    }
                }
            }
        }
        compose.waitForIdle()
        return titleSize
    }

    @Test
    fun aLongAlarmNameGetsRoomBeforeItsLettersShrink() {
        val title = "Rauchmelder"
        val expectedSize = showNotice(title, width = 212, scale = 1.2f)
        val layouts = mutableListOf<TextLayoutResult>()
        compose.onNodeWithText(title, useUnmergedTree = true)
            .performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
        val layout = layouts.single()
        assertEquals(expectedSize, layout.layoutInput.style.fontSize)
        assertEquals(1, layout.lineCount)
    }

    @Test
    fun aShortLargeTextAlertLeavesRoomForCaptionsWhenItFitsBesideClose() {
        showNotice("Fire", width = 320, scale = 1.5f)
        val title = compose.onNodeWithText("Fire", useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
        val close = compose.onNodeWithContentDescription("Close").fetchSemanticsNode().boundsInRoot
        assertTrue("title $title and close $close", title.left >= close.right && title.top < close.center.y)
    }
}
