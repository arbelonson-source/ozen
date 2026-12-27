package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.OzenTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ConversationActionsDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val labels: List<String>
        get() = listOf(
            tr("שיתוף ככתוביות (SRT)", "Share as subtitles (.srt)"),
            tr("מתן שם לשיחה", "Name this conversation"),
            tr("מחיקה", "Delete"),
        )

    private fun show(compact: Boolean, invoked: MutableList<Int>) {
        compose.runOnUiThread {
            compose.activity.setContent {
                CompositionLocalProvider(LocalDensity provides Density(LocalDensity.current.density, fontScale = if (compact) 2f else 1f)) {
                    OzenTheme(dark = false) {
                        Box(Modifier.width(288.dp)) {
                            FlowRow {
                                ConversationActions(
                                    compact = compact,
                                    onSubtitles = { invoked += 0 },
                                    onName = { invoked += 1 },
                                    onDelete = { invoked += 2 },
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    @Test
    fun largeTextMenuKeepsEveryActionReachableAndClosesAfterEachChoice() {
        val invoked = mutableListOf<Int>()
        show(compact = true, invoked)
        for ((index, label) in labels.withIndex()) {
            compose.onNodeWithText(label).assertDoesNotExist()
            compose.onNodeWithText(tr("עוד", "More")).assertHeightIsAtLeast(48.dp).performClick()
            compose.onNodeWithText(label).performScrollTo().assertIsDisplayed().performClick()
            compose.runOnIdle { assertEquals((0..index).toList(), invoked) }
            compose.onNodeWithText(label).assertDoesNotExist()
        }
    }

    @Test
    fun widerLayoutStillOffersDirectActions() {
        val invoked = mutableListOf<Int>()
        show(compact = false, invoked)
        compose.onNodeWithText(tr("עוד", "More")).assertDoesNotExist()
        labels.forEach { compose.onNodeWithText(it).assertIsDisplayed().performClick() }
        compose.runOnIdle { assertEquals(listOf(0, 1, 2), invoked) }
    }
}
