package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.OzenTheme
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class StarredCountMotionDeviceTest {
    @get:Rule val compose = createAndroidComposeRule<MainActivity>()
    private val previousMotion = ReducedMotion.isOn

    @After
    fun restore() {
        compose.mainClock.autoAdvance = true
        ReducedMotion.isOn = previousMotion
    }

    @Test fun onlyTheCurrentCountIsSpokenWhileTheNumberRolls() = changeCount(reduced = false)

    @Test fun reducedMotionReplacesTheNumberImmediately() = changeCount(reduced = true)

    private fun changeCount(reduced: Boolean) {
        val count = mutableIntStateOf(9)
        compose.runOnUiThread {
            ReducedMotion.isOn = { reduced }
            compose.activity.setContent {
                OzenTheme(dark = false) { StarredLinesRow(count.intValue, onOpen = {}) }
            }
        }
        val title = tr("שורות מסומנות", "Starred lines")
        val row = compose.onNode(hasClickAction() and hasText(title))
        fun countWords() = row.fetchSemanticsNode().config[SemanticsProperties.Text].map { it.text }.filter { it != title }
        fun visibleDigits(number: Int) = compose.onNode(
            hasText(number.toString()) and SemanticsMatcher.keyIsDefined(SemanticsActions.GetTextLayoutResult),
            useUnmergedTree = true,
        )
        assertEquals(listOf("9"), countWords())
        compose.mainClock.autoAdvance = false
        for (next in listOf(10, 9)) {
            val old = count.intValue
            compose.runOnUiThread { count.intValue = next }
            compose.mainClock.advanceTimeBy(48)
            assertEquals(listOf(next.toString()), countWords())
            if (reduced) visibleDigits(old).assertDoesNotExist() else visibleDigits(old).assertExists()
            compose.mainClock.advanceTimeBy(300)
            visibleDigits(old).assertDoesNotExist()
            visibleDigits(next).assertExists()
        }
    }
}
