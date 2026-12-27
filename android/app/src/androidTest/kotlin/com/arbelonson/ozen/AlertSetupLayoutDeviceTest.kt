package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertTextEquals
import androidx.compose.ui.test.assertWidthIsAtLeast
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasStateDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isHeading
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.arbelonson.ozen.core.AppSettings
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.ui.OzenTheme
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test

class AlertSetupLayoutDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private var originalLanguage = Localization.language

    @After
    fun restoreLanguage() {
        Localization.language = originalLanguage
    }

    private fun smallPhone(content: @Composable () -> Unit) {
        compose.runOnUiThread {
            originalLanguage = Localization.language
            Localization.language = UILanguage.Hebrew
            compose.activity.setContent {
                CompositionLocalProvider(
                    LocalDensity provides Density(LocalDensity.current.density, fontScale = 2f),
                    LocalLayoutDirection provides LayoutDirection.Rtl,
                ) {
                    OzenTheme(dark = true, highContrast = true) {
                        Box(Modifier.size(320.dp, 540.dp)) { content() }
                    }
                }
            }
        }
    }

    @Test
    fun nightStepsAreHeadingsWithWideInstructionsAndSeparateActions() {
        val soundsOn = mutableStateOf(false)
        smallPhone { NightAlertsScreen(soundsOn.value, onSounds = { soundsOn.value = true }, onClose = {}) }
        val step = compose.onNode(hasText("צלילים בבית") and isHeading())
        step.assertTextEquals("צלילים בבית").assert(hasStateDescription("דורש בדיקה") and !hasClickAction())
        compose.onNodeWithText(NightAlerts.soundsText(false)).assert(!isHeading() and !hasClickAction())
            .performScrollTo().assertWidthIsAtLeast(240.dp)
        val button = compose.onNodeWithText("פתחו את ״צלילים בבית״")
        button.performScrollTo().assertIsDisplayed().assertWidthIsAtLeast(240.dp).assertHeightIsAtLeast(48.dp).performClick()
        step.assertTextEquals("צלילים בבית").assert(hasStateDescription("הושלם"))
        compose.onNodeWithText(NightAlerts.soundsText(true)).assert(!isHeading() and !hasClickAction())
        button.assertDoesNotExist()
    }

    @Test
    fun theTwoEmergencyButtonsSayWhichSettingNeedsAttention() {
        val through = AlertNotifier.alarmsOverrideDoNotDisturb
        val warning = AlertNotifier.emergencyWarning
        try {
            AlertNotifier.alarmsOverrideDoNotDisturb = { false }
            AlertNotifier.emergencyWarning = { _, _, _ -> EmergencyChannelNotice.Warning.NoBuzz }
            smallPhone { NightAlertsScreen(true, onSounds = {}, onClose = {}) }
            for (title in listOf("צלילים דחופים ב״נא לא להפריע״", "התראות חירום לא ירטטו")) {
                compose.onNode(hasContentDescription(title, substring = true) and hasClickAction())
                    .assert(hasText("פתחו את הגדרות החירום")).performScrollTo().assertIsDisplayed()
            }
        } finally {
            AlertNotifier.alarmsOverrideDoNotDisturb = through
            AlertNotifier.emergencyWarning = warning
        }
    }

    @Test
    fun theNameFieldUsesThePageWidthAndDoneSavesTheTrimmedName() {
        val actions = mutableListOf<String>()
        smallPhone {
            NameAlertScreen(AppSettings.default, onAddName = { actions.add(it) }, onAddAlert = {}, onClose = { actions.add("closed") })
        }
        compose.onNode(hasSetTextAction()).performScrollTo().assertWidthIsAtLeast(280.dp).performTextInput("  דנה  ")
        compose.onNodeWithText("סיום").performScrollTo().assertIsDisplayed().assertHeightIsAtLeast(48.dp).performClick()
        compose.runOnIdle { assertEquals(listOf("דנה", "closed"), actions) }
    }
}
