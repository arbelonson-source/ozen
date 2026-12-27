package com.arbelonson.ozen

import android.os.SystemClock
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.requiredWidth
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasAnyDescendant
import androidx.compose.ui.test.hasScrollAction
import androidx.compose.ui.test.hasScrollToIndexAction
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isToggleable
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performScrollToIndex
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import com.arbelonson.ozen.core.KeywordAlert
import com.arbelonson.ozen.core.KeywordHit
import com.arbelonson.ozen.core.KeywordMatch
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.core.WordFix
import com.arbelonson.ozen.ui.OzenTheme
import java.util.UUID
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

class WordEditorsLayoutDeviceTest {
    @get:Rule val compose = createAndroidComposeRule<MainActivity>()

    private val previousLanguage = Localization.language

    @After
    fun restoreLanguage() {
        Localization.language = previousLanguage
    }

    private fun show(scale: Float = 2f, screen: @Composable () -> Unit) {
        compose.runOnUiThread {
            Localization.language = UILanguage.English
            compose.activity.setContent {
                CompositionLocalProvider(
                    LocalDensity provides Density(LocalDensity.current.density, scale),
                    LocalLayoutDirection provides LayoutDirection.Rtl,
                ) {
                    OzenTheme(dark = true) {
                        Box(Modifier.requiredWidth(320.dp)) { screen() }
                    }
                }
            }
        }
    }

    @Test
    fun aNameKeepsItsLabelAndTheFullLineAtLargeText() {
        show { WordsScreen(listOf("Dana"), emptyList(), {}, emptyList(), {}, {}) }
        val field = compose.onNode(hasSetTextAction() and hasText("Name or word"))
        field.performTextInput("דניאל")
        val box = field.getUnclippedBoundsInRoot()
        val add = compose.onNodeWithText("Add").getUnclippedBoundsInRoot()
        assertTrue("Name $box squeezed beside Add $add", box.right - box.left >= 270.dp && add.top >= box.bottom + 4.dp)
    }

    @Test
    fun aSingleTapCanMoveANameToTheFront() {
        var names by mutableStateOf(listOf("Dana", "Noa", "Amir"))
        show(scale = 1f) { WordsScreen(names, emptyList(), { edit -> names = edit(names) }, emptyList(), {}, {}) }
        compose.onNodeWithText("Noa").performScrollTo().performClick()
        compose.onNodeWithText("Move up").performClick()
        compose.runOnIdle { assertEquals(listOf("Noa", "Dana", "Amir"), names) }
    }

    @Test
    fun movingTheBottomNameDownKeepsItAndItsNeighborVisible() {
        var names by mutableStateOf((1..20).map { "Name $it" })
        show(scale = 1f) { WordsScreen(names, emptyList(), { edit -> names = edit(names) }, emptyList(), {}, {}) }
        val list = compose.onNode(hasScrollToIndexAction()).performScrollTo()
        compose.onNodeWithText("Name 6").performScrollTo().performClick()
        compose.onNodeWithText("Move down").performClick()
        compose.runOnIdle { assertEquals("Name 6", names[6]) }
        compose.onNodeWithText("Name 7").assertIsDisplayed()
        val moved = compose.onNodeWithText("Name 6").assertIsDisplayed().getUnclippedBoundsInRoot()
        val bounds = list.getUnclippedBoundsInRoot()
        assertTrue("Moved row $moved clipped by list $bounds", moved.bottom <= bounds.bottom + 1.dp)
    }

    @Test
    fun movingANameDownRevealsItOnAShortSettingsPage() {
        var names by mutableStateOf((1..20).map { "Name $it" })
        show(scale = 1f) {
            Box(Modifier.height(240.dp)) {
                WordsScreen(names, emptyList(), { edit -> names = edit(names) }, emptyList(), {}, {})
            }
        }
        val page = compose.onNode(hasScrollAction() and hasAnyDescendant(hasScrollToIndexAction()))
        val edge = page.getUnclippedBoundsInRoot().bottom
        val name = compose.onNodeWithText("Name 4")
        val distance = with(compose.density) { (name.getUnclippedBoundsInRoot().bottom - edge).toPx() }
        page.performSemanticsAction(SemanticsActions.ScrollBy) { it(0f, distance) }
        assertTrue("Destination already visible", compose.onNodeWithText("Name 5").getUnclippedBoundsInRoot().bottom > edge + 40.dp)
        name.assertIsDisplayed().performClick()
        compose.onNodeWithText("Move down").performClick()
        compose.runOnIdle { assertEquals("Name 4", names[4]) }
        assertTrue("Name below page", name.assertIsDisplayed().getUnclippedBoundsInRoot().bottom <= edge + 1.dp)
    }

    @Test
    fun theButtonToRestoreAnAlertFitsUnderTheField() {
        var alerts by mutableStateOf(listOf(KeywordAlert(phrase = "Dana", isEnabled = false)))
        show {
            ImportantWordsScreen(alerts, emptyList(), "en", UILanguage.English, emptyList(), { edit -> alerts = edit(alerts) }, {})
        }
        val field = compose.onNode(hasSetTextAction())
        field.performTextInput("Dana")
        val button = compose.onNodeWithContentDescription("Turn on")
        val box = field.getUnclippedBoundsInRoot()
        val action = button.getUnclippedBoundsInRoot()
        assertTrue("Field $box crowded by Turn on $action", action.top >= box.bottom + 4.dp)
        button.performScrollTo().performClick()
        compose.onNode(hasText("Dana") and isToggleable()).assertIsOn()
    }

    @Test
    fun theTimeMovesBelowALongAlertInsteadOfSplittingItsName() {
        val name = "Christopherson"
        val hit = KeywordHit(segmentID = UUID.randomUUID(), match = KeywordMatch(UUID.randomUUID(), name, name, 0), timestamp = 1_800_000_000.0)
        show { ImportantWordsScreen(emptyList(), emptyList(), "en", UILanguage.English, listOf(hit), {}, {}) }
        val word = compose.onNodeWithText(name, useUnmergedTree = true).getUnclippedBoundsInRoot()
        val time = compose.onNodeWithText(clockTime(hit.timestamp), useUnmergedTree = true).getUnclippedBoundsInRoot()
        assertTrue("Word $word crowded beside time $time", time.top >= word.bottom - 1.dp)
    }

    @Test
    fun addingAFixRevealsItEvenAfterBrowsingOlderFixes() {
        var fixes by mutableStateOf((1..40).map { WordFix("word$it", "Word number $it") })
        show(scale = 1f) {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                WordFixesSection(fixes) { edit -> fixes = edit(fixes) }
            }
        }
        compose.onNode(hasScrollToIndexAction()).performScrollToIndex(25)
        compose.onNodeWithContentDescription("Heard word26, written Word number 26").assertExists()
        compose.onNode(hasSetTextAction() and hasText("Heard")).performTextInput("leroy")
        compose.onNode(hasSetTextAction() and hasText("Written")).performTextInput("Le Roy")
        keyboardAway()
        compose.onNodeWithText("Add fix").performScrollTo().assertIsDisplayed().assertIsEnabled().performClick()
        compose.runOnIdle { assertEquals(WordFix("leroy", "Le Roy"), fixes.first()) }
        compose.onNodeWithContentDescription("Heard leroy, written Le Roy").assertExists()
    }

    private fun keyboardAway() {
        val window = compose.activity.window
        val ime = WindowInsetsCompat.Type.ime()
        var awaySince = SystemClock.uptimeMillis()
        compose.waitUntil(10_000) {
            val visible = compose.runOnUiThread {
                val view = window.decorView
                val visible = (ViewCompat.getRootWindowInsets(view)?.getInsets(ime)?.bottom ?: 0) > 0
                if (visible) WindowCompat.getInsetsController(window, view).hide(ime)
                visible
            }
            val now = SystemClock.uptimeMillis()
            if (visible) awaySince = now
            now - awaySince >= 1_000
        }
        compose.waitForIdle()
    }
}
