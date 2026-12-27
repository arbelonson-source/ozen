package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertIsFocused
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performImeAction
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.arbelonson.ozen.core.DisplayPreferences.Theme
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.ui.OzenTheme
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

class SayLayoutDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val previousLanguage = Localization.language
    private val spoken = mutableListOf<String>()

    @After
    fun restore() {
        Localization.language = previousLanguage
    }

    private fun show(language: UILanguage, scale: Float) {
        var draft by mutableStateOf("")
        compose.runOnUiThread {
            Localization.language = language
            compose.activity.setContent {
                CompositionLocalProvider(
                    LocalDensity provides Density(LocalDensity.current.density, scale),
                    LocalLayoutDirection provides if (language.isRightToLeft) LayoutDirection.Rtl else LayoutDirection.Ltr,
                ) {
                    OzenTheme(dark = true) {
                        Box(Modifier.width(320.dp)) {
                            SayScreen(
                                draft = draft, onDraft = { draft = it }, speaking = false, phrases = emptyList(),
                                canSay = { true }, onSpeak = { spoken.add(it) }, onStop = {}, onAddPhrase = {},
                                onRemovePhrase = {}, onRestorePhrase = { _, _ -> }, onMovePhrase = { _, _ -> },
                                onRestorePhrases = {}, phrasesAreDefault = false, look = CaptionTheme.of(Theme.Dark, true),
                                captionSize = 30.0, onClose = {},
                            )
                        }
                    }
                }
            }
        }
    }

    @Test
    fun longLabelsStayWholeAtLargeTextAndTheKeyboardCanStillSend() {
        show(UILanguage.German, 2f)
        val field = compose.onNode(hasSetTextAction())
        field.performTextInput("Guten Tag")
        val play = compose.onNodeWithText("Abspielen").getUnclippedBoundsInRoot()
        val stop = compose.onNodeWithText("Stopp").getUnclippedBoundsInRoot()
        assertTrue("Play $play crowded beside Stop $stop", stop.top >= play.bottom + 4.dp)
        for (label in listOf("Abspielen", "Stopp")) {
            val node = compose.onNodeWithText(label, useUnmergedTree = true).fetchSemanticsNode()
            val layouts = mutableListOf<TextLayoutResult>()
            node.config[SemanticsActions.GetTextLayoutResult].action?.invoke(layouts)
            assertEquals(label, 1, layouts.single().lineCount)
        }
        field.performImeAction()
        field.assertIsFocused().assert(hasText("Guten Tag"))
        compose.runOnIdle { assertEquals(listOf("Guten Tag"), spoken) }
    }

    @Test
    fun shortLabelsShareOneRowAboveTheKeyboard() {
        show(UILanguage.English, 1f)
        val play = compose.onNodeWithText("Play").getUnclippedBoundsInRoot()
        val stop = compose.onNodeWithText("Stop").getUnclippedBoundsInRoot()
        assertEquals(play.top, stop.top)
        assertTrue("Play $play overlaps Stop $stop", play.right + 4.dp <= stop.left)
    }
}
