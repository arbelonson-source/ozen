package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import com.arbelonson.ozen.core.DisplayPreferences.Theme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test

class NotSpokenNoticeDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val look = CaptionTheme.of(Theme.Dark, systemDark = true)

    private fun show(notSpoken: () -> Boolean, onTryAgain: () -> Unit) {
        compose.runOnUiThread {
            compose.activity.setContent {
                SayScreen(
                    draft = "", onDraft = {}, speaking = false, phrases = listOf("Two pills"), canSay = { true }, onSpeak = { true }, onStop = {},
                    onAddPhrase = {}, onRemovePhrase = {}, onRestorePhrase = { _, _ -> }, onMovePhrase = { _, _ -> }, onRestorePhrases = {},
                    phrasesAreDefault = false, look = look, captionSize = 30.0, onClose = {},
                    notSpoken = notSpoken(), onTryAgain = onTryAgain,
                )
            }
        }
    }

    @Test
    fun aFailedReplyOffersTryAgainEvenWithAnEmptyDraft() {
        var failed by mutableStateOf(true)
        var tries = 0
        show({ failed }, { tries++ })
        compose.onNodeWithText("Not spoken.").assertExists()
        compose.onNodeWithText("Try again").performClick()
        assertEquals(1, tries)
        compose.runOnUiThread { failed = false }
        compose.waitForIdle()
        assertEquals(0, compose.onAllNodesWithText("Not spoken.").fetchSemanticsNodes().size)
    }

    @Test
    fun theNoticeIsAlsoShownOnTheBigLettersView() {
        var tries = 0
        show({ true }, { tries++ })
        compose.onNodeWithText("Full screen, big letters").performClick()
        compose.waitForIdle()
        compose.onNodeWithText("Not spoken.").assertExists()
        compose.onNodeWithText("Try again").performClick()
        assertEquals(1, tries)
    }
}
