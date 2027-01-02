package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.Text
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.unit.sp
import com.arbelonson.ozen.core.DisplayPreferences.Theme
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.OzenColors
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.assertHasClickAction
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.arbelonson.ozen.core.SoundAlert
import com.arbelonson.ozen.core.SoundEventCatalog
import com.arbelonson.ozen.ui.OzenTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class SoundBannerReadabilityDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    @Test
    fun liveAndMissedSoundsDismissIndependentlyWithTalkBack() {
        val alarm = SoundAlert(event = SoundEventCatalog.event("smoke_detector")!!, confidence = 1.0, timestamp = 0.0)
        val bell = SoundAlert(event = SoundEventCatalog.event("door_bell")!!, confidence = 1.0, timestamp = 0.0)
        val dismissed = mutableListOf<String>()
        compose.runOnUiThread {
            compose.activity.setContent {
                OzenTheme(dark = true, highContrast = true) {
                    CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Rtl) {
                        Column {
                            SoundAlertBanner(alarm) { dismissed += "alarm" }
                            MissedSoundBanner(MissedSound(bell, "14:05")) { dismissed += "bell" }
                        }
                    }
                }
            }
        }
        compose.onNodeWithTag(MISSED_SOUND).assertHasClickAction().performSemanticsAction(SemanticsActions.Dismiss)
        compose.runOnIdle { assertEquals(listOf("bell"), dismissed) }
        compose.onNodeWithText(alarm.event.name).assertHasClickAction().performSemanticsAction(SemanticsActions.Dismiss)
        compose.runOnIdle { assertEquals(listOf("bell", "alarm"), dismissed) }
    }

    @Test
    fun aWarningWithoutACloseButtonUsesTheSpaceForItsWords() {
        val title = "Sound alerts unavailable"
        compose.runOnUiThread {
            compose.activity.setContent {
                OzenTheme(dark = false) {
                    CompositionLocalProvider(LocalDensity provides Density(LocalDensity.current.density, fontScale = 1.2f)) {
                        Column(Modifier.width(280.dp)) {
                            NoticeBanner(NoticeTone.Emergency, title, "Try again", Modifier.testTag("warning"))
                        }
                    }
                }
            }
        }
        val layouts = mutableListOf<TextLayoutResult>()
        compose.onNodeWithText(title, useUnmergedTree = true)
            .performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
        val room = layouts.single().layoutInput.constraints.maxWidth
        val width = compose.onNodeWithTag("warning").fetchSemanticsNode().size.width
        assertTrue("only $room of $width px for the warning", room >= width * 0.66f)
    }

    private fun drawn(word: String): TextLayoutResult {
        val layouts = mutableListOf<TextLayoutResult>()
        compose.onNodeWithText(word, useUnmergedTree = true)
            .performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
        return layouts.single()
    }

    @Test
    fun dangerNamesStandOutWithoutDisplacingTheLastLine() {
        val problems = mutableListOf<String>()
        fun checkLayout(message: String, ok: Boolean) {
            if (!ok) problems += message
        }
        fun TextLayoutResult.dimensions() = "$size for ${multiParagraph.width} x ${multiParagraph.height} ${layoutInput.constraints}"
        val before = Localization.language
        try {
            for (language in UILanguage.entries) for (scale in listOf(1f, 2f))
                for (short in listOf(320, 360)) for (side in listOf(false, true)) {
                    val width = if (side) 640 else short
                    val height = if (side) short else 640
                    var live = 0f
                    for (past in listOf(false, true)) {
                        Localization.language = language
                        val alarm = SoundAlert(event = SoundEventCatalog.event("smoke_detector")!!, confidence = 1.0, timestamp = 0.0)
                        val cue = if (past) missedSoundNote("14:05") else tr("שימו לב!", "Attention!")
                        var releasedHeight = 0
                        var captionHeight = 0
                        val where = "$language $width x $height $scale past=$past"
                        compose.runOnUiThread {
                            compose.activity.setContent {
                                OzenTheme(dark = true) {
                                    CompositionLocalProvider(
                                        LocalDensity provides Density(1f, scale),
                                        LocalLayoutDirection provides if (language.isRightToLeft) LayoutDirection.Rtl else LayoutDirection.Ltr,
                                    ) {
                                        releasedHeight = rememberTextMeasurer().measure(
                                            alarm.displayName,
                                            androidx.compose.material3.MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.Bold),
                                            softWrap = false,
                                        ).size.height
                                        // Android scales large type nonlinearly. Measure a whole line without a height limit.
                                        val captionStyle = androidx.compose.material3.LocalTextStyle.current.copy(fontSize = 32.sp, lineHeight = 40.sp)
                                        captionHeight = rememberTextMeasurer().measure("Caption", captionStyle).size.height
                                        Column(Modifier.size(width.dp, height.dp)) {
                                            Column(Modifier.heightIn(max = (height * 0.48f).dp).verticalScroll(rememberScrollState())) {
                                                if (past) MissedSoundBanner(MissedSound(alarm, "14:05")) {}
                                                else SoundAlertBanner(alarm) {}
                                            }
                                            Box(Modifier.weight(1f)) {
                                                Text("Caption", Modifier.fillMaxWidth(), style = captionStyle)
                                            }
                                            CaptionToolbar(false, true, {}, {}, {}, {})
                                        }
                                    }
                                }
                            }
                        }
                        val name = drawn(alarm.displayName)
                        val detail = drawn(cue)
                        val size = name.layoutInput.style.fontSize.value
                        val line = name.getLineBottom(0) - name.getLineTop(0)
                        checkLayout("$where: $line vs detail ${detail.size.height}", line > detail.getLineBottom(0) - detail.getLineTop(0))
                        checkLayout("$where: $line vs released $releasedHeight", line >= releasedHeight && (scale > 1 || line > releasedHeight))
                        checkLayout("$where: $size sp", size >= 16f && (scale > 1 || size == 22f))
                        checkLayout("$where: clipped ${name.dimensions()} / ${detail.dimensions()}", !name.hasVisualOverflow && !detail.hasVisualOverflow)
                        if (past) checkLayout(where, live >= size) else live = size
                        val caption = drawn("Caption")
                        checkLayout("$where: no caption ${caption.dimensions()}", !caption.hasVisualOverflow && caption.size.height >= maxOf(captionHeight.toFloat(), 24 * scale))
                    }
                }
            assertTrue(problems.take(12).joinToString("\n"), problems.isEmpty())
        } finally {
            Localization.language = before
        }
    }

    @Test
    fun notificationNoteAndCloseAreAmberOnEveryBackground() {
        val close = tr("סגירה", "Close")
        for (theme in Theme.entries) for (dark in listOf(false, true)) for (strong in listOf(false, true)) {
            val look = CaptionTheme.of(theme, dark)
            val expected = OzenColors.statusWarn(!look.isLight)
            compose.runOnUiThread {
                compose.activity.setContent {
                    OzenTheme(dark = !look.isLight, strongButtons = strong) {
                        CaptionControlTheme(theme, look) { ChannelNote("test-note", "Notifications are off", {}) }
                    }
                }
            }
            val scheme = OzenColors.scheme(!look.isLight)
            for (word in listOf("Notifications are off", close)) {
                val ink = drawn(word).layoutInput.style.color
                assertEquals("$theme $strong $word", expected, ink)
                val a = ink.luminance()
                val b = (if (word == close) scheme.secondaryContainer else scheme.surfaceVariant).luminance()
                assertTrue((maxOf(a, b) + 0.05f) / (minOf(a, b) + 0.05f) >= 4.5f)
            }
        }
    }
}
