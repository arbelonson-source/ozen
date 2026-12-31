package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.width
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusDirection
import androidx.compose.ui.focus.FocusManager
import androidx.compose.ui.input.InputMode
import androidx.compose.ui.input.InputModeManager
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalInputModeManager
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsFocused
import androidx.compose.ui.test.assertIsNotDisplayed
import androidx.compose.ui.test.assertIsNotFocused
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isFocused
import androidx.compose.ui.test.isHeading
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.ui.OzenTheme
import com.arbelonson.ozen.ui.OzenTopBar
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class SettingsSectionsDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private fun jumpTo(title: String) {
        compose.onNodeWithText("Settings sections").assertIsDisplayed().assertHeightIsAtLeast(48.dp).performClick()
        compose.onNode(hasText(title) and hasClickAction()).performScrollTo().performClick()
        compose.onNode(hasText(title) and isHeading()).assertIsDisplayed()
    }

    @Test
    fun theMenuJumpsToMaintenanceAndBackToDisplayWithoutScrollingThePageByHand() {
        // Compose dispatches test taps directly to the view. They can
        // leave Android in keyboard mode even for this touch-only jump.
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        fun inTouchMode() = compose.runOnUiThread { compose.activity.window.decorView.isInTouchMode }
        fun setTouchMode(enabled: Boolean) {
            instrumentation.setInTouchMode(enabled)
            compose.waitUntil(5_000) { inTouchMode() == enabled }
        }
        val before = inTouchMode()
        try {
            setTouchMode(true)
            compose.onNodeWithText("Settings").performClick()
            compose.onNodeWithContentDescription("Settings sections").performClick()
            compose.onNodeWithText("Diagnostics").assertIsNotDisplayed()
            jumpTo("Maintenance")
            compose.waitUntil(5_000) { compose.runOnUiThread { compose.activity.hasWindowFocus() } }
            compose.onNodeWithText("Diagnostics").assertIsDisplayed()
            compose.onNode(hasText("Diagnostics") and isFocused()).assertDoesNotExist()
            compose.onNodeWithText("Close").assertIsNotDisplayed()
            jumpTo("Display")
            compose.onNodeWithText("Close").assertIsDisplayed()
        } finally {
            setTouchMode(before)
        }
    }

    @Test
    fun largeTextInRtlKeepsTheSectionMenuAndTheFirstSettingInReach() {
        showNarrowSettings()
        jumpTo("Alerts")
        compose.onNodeWithText("Important words").assertIsDisplayed()
        jumpTo("Maintenance")
        compose.onNodeWithText("Diagnostics").assertIsDisplayed()
    }

    @Test
    fun keyboardJumpStartsAtTheFirstControlWithoutAddingAHeadingToTabOrder() {
        lateinit var input: InputModeManager
        lateinit var focus: FocusManager
        showNarrowSettings { mode, manager ->
            input = mode
            focus = manager
        }
        val previous = compose.runOnIdle { input.inputMode }
        try {
            compose.runOnIdle { input.requestInputMode(InputMode.Keyboard) }
            val menu = compose.onNodeWithText("Settings sections")
            menu.performSemanticsAction(SemanticsActions.RequestFocus)
            menu.assertIsFocused().performSemanticsAction(SemanticsActions.OnClick)
            val choice = hasText("Maintenance") and hasClickAction()
            val item = compose.onNode(choice)
            item.performScrollTo().performSemanticsAction(SemanticsActions.RequestFocus)
            item.assertIsFocused().performSemanticsAction(SemanticsActions.OnClick)
            compose.waitUntil(5_000) {
                compose.onAllNodes(choice).fetchSemanticsNodes().isEmpty() &&
                    compose.runOnUiThread { compose.activity.hasWindowFocus() }
            }
            val first = compose.onNodeWithText("Diagnostics")
            first.assertIsDisplayed().assertIsFocused()
            compose.runOnIdle { focus.moveFocus(FocusDirection.Previous) }
            compose.onNode(hasText("Maintenance") and isHeading() and isFocused()).assertDoesNotExist()
            first.assertIsNotFocused()
            compose.runOnIdle { focus.moveFocus(FocusDirection.Next) }
            first.assertIsFocused()
        } finally {
            compose.runOnIdle { input.requestInputMode(previous) }
        }
    }

    private fun showNarrowSettings(onReady: (InputModeManager, FocusManager) -> Unit = { _, _ -> }) {
        compose.runOnUiThread {
            val app = compose.activity.application as OzenApplication
            compose.activity.setContent {
                onReady(LocalInputModeManager.current, LocalFocusManager.current)
                CompositionLocalProvider(
                    LocalDensity provides Density(LocalDensity.current.density, fontScale = 2f),
                    LocalLayoutDirection provides LayoutDirection.Rtl,
                ) {
                    OzenTheme(dark = true) {
                        Box(Modifier.width(288.dp)) {
                            SettingsScreen(
                                app.engineSettings, app.settings, onClose = {}, onWords = {}, onWordFixes = {},
                                onImportantWords = {}, canSay = { false }, onSpeak = {}, diagnostics = app.captions,
                                speakers = app.captions, onCellularDownloads = {},
                            )
                        }
                    }
                }
            }
        }
        compose.waitForIdle()
        compose.onNodeWithContentDescription("Settings sections").performClick()
    }

    @Test
    fun historyKeepsItsTitleAndActionsOnOneLineWhenTheyFit() {
        showHistoryBar(1f)
        val title = compose.onNode(hasText("History") and isHeading()).fetchSemanticsNode().boundsInRoot
        val delete = compose.onNodeWithText("Delete all").fetchSemanticsNode().boundsInRoot
        val close = compose.onNodeWithText("Close").fetchSemanticsNode().boundsInRoot
        assertTrue(title.right <= delete.left && delete.right <= close.left)
        assertTrue(title.center.y in delete.top..delete.bottom && title.center.y in close.top..close.bottom)
    }

    @Test
    fun narrowHistoryAtDoubleSizeKeepsCloseReachableBelowTheTitle() {
        var closed = false
        showHistoryBar(2f) { closed = true }
        val title = compose.onNode(hasText("History") and isHeading()).fetchSemanticsNode().boundsInRoot
        val delete = compose.onNodeWithText("Delete all").assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        val button = compose.onNodeWithText("Close").assertIsDisplayed().assertHeightIsAtLeast(48.dp)
        val close = button.fetchSemanticsNode().boundsInRoot
        assertTrue(title.bottom <= delete.top && title.bottom <= close.top)
        assertTrue(delete.right <= close.left || delete.bottom <= close.top)
        button.performClick()
        compose.runOnIdle { assertTrue(closed) }
    }

    private fun showHistoryBar(scale: Float, onClose: () -> Unit = {}) {
        compose.runOnUiThread {
            compose.activity.setContent {
                CompositionLocalProvider(
                    LocalDensity provides Density(LocalDensity.current.density, fontScale = scale),
                    LocalLayoutDirection provides LayoutDirection.Ltr,
                ) {
                    Box(Modifier.width(320.dp)) {
                        OzenTopBar("History", onClose = onClose, closeLabel = "Close", actions = {
                            TextButton(onClick = {}) { Text("Delete all") }
                        })
                    }
                }
            }
        }
    }

    @Test
    fun aLargeGermanSettingsTitleKeepsTheWholeWordAboveClose() {
        var closed = false
        compose.runOnUiThread {
            compose.activity.setContent {
                CompositionLocalProvider(LocalDensity provides Density(LocalDensity.current.density, fontScale = 2f)) {
                    Box(Modifier.width(320.dp)) {
                        OzenTopBar("Einstellungen", onClose = { closed = true }, closeLabel = "Schließen")
                    }
                }
            }
        }
        val title = compose.onNode(hasText("Einstellungen") and isHeading())
        val layouts = mutableListOf<TextLayoutResult>()
        title.performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
        assertEquals(1, layouts.single().lineCount)
        val action = compose.onNodeWithText("Schließen").assertHeightIsAtLeast(48.dp)
        assertTrue(action.fetchSemanticsNode().boundsInRoot.top >= title.fetchSemanticsNode().boundsInRoot.bottom)
        action.performClick()
        compose.runOnIdle { assertTrue(closed) }
    }
}
