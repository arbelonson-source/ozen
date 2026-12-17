package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.requiredWidth
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.arbelonson.ozen.ui.SettingRow
import com.arbelonson.ozen.ui.TrailingValue
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class SettingRowLayoutDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    @Test
    fun aValueOfSeveralWordsThatCannotFitBesideTheTitleMovesBelowIt() {
        compose.runOnUiThread {
            compose.activity.setContent {
                Box(Modifier.requiredWidth(300.dp)) {
                    SettingRow(title = "Spoken language", trailing = { TrailingValue("Detect it from the first words spoken", chevron = false) })
                }
            }
        }
        compose.waitForIdle()
        val title = compose.onNodeWithText("Spoken language").fetchSemanticsNode().boundsInRoot
        val value = compose.onNodeWithText("Detect it from the first words spoken").fetchSemanticsNode().boundsInRoot
        assertTrue("the value sits beside the title and wraps: title $title, value $value", value.top >= title.bottom - 1f)
    }
}
