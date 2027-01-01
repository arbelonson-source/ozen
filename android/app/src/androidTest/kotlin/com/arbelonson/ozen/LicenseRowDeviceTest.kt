package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.OzenTheme
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class LicenseRowDeviceTest {
    @get:Rule val compose = createAndroidComposeRule<MainActivity>()

    @Test fun opensTheBundledAndroidTextAndReturnsToTheRow() {
        compose.runOnUiThread {
            compose.activity.setContent { OzenTheme(dark = false) { LicenseRow() } }
        }
        val title = tr("רישיונות קוד פתוח", "Open source licenses")
        val first = "Ozen for Android"
        compose.onNodeWithText(title).performClick()
        compose.waitUntil(10_000) { compose.onAllNodesWithText(first).fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText(first).assertIsDisplayed()
        compose.onNodeWithText(tr("סגירה", "Close")).performClick()
        compose.onNodeWithText(first).assertDoesNotExist()
        compose.onNodeWithText(title).assertIsDisplayed()
    }
}
