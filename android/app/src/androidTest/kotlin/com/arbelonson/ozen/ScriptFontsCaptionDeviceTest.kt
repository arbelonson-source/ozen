package com.arbelonson.ozen

import android.graphics.Paint
import android.graphics.Rect
import android.graphics.Typeface
import android.os.ParcelFileDescriptor
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.text.TextLayoutResult
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.AppLanguage
import com.arbelonson.ozen.core.BatteryWarning
import com.arbelonson.ozen.core.PipelinePhase
import com.arbelonson.ozen.core.SoundAlert
import com.arbelonson.ozen.core.SoundEventCatalog
import com.arbelonson.ozen.core.TranscriptSegment
import com.arbelonson.ozen.core.TranscriptionEngineKind
import com.arbelonson.ozen.core.tr
import java.util.UUID
import org.junit.After
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ScriptFontsCaptionDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val app = instrumentation.targetContext.applicationContext as OzenApplication
    private val before = app.settings.current.value.copy()
    private var scale = "1.0"

    @Before
    fun keepTheButtonsUp() {
        scale = shell("settings get system font_scale").trim().takeIf { it.toFloatOrNull() != null } ?: "1.0"
        app.settings.change { it.display = it.display.copy(autoHideControls = false) }
    }

    @After
    fun putTheScreenBack() {
        compose.runOnUiThread { CaptionState.clear() }
        app.settings.change {
            it.display = before.display
            it.appLanguage = before.appLanguage
        }
        shell("settings put system font_scale $scale")
        shell("sync")
    }

    private fun shell(command: String): String =
        ParcelFileDescriptor.AutoCloseInputStream(instrumentation.uiAutomation.executeShellCommand(command)).use { it.readBytes().decodeToString() }

    private fun inLanguage(language: AppLanguage, size: Double, fontScale: String) {
        app.settings.change {
            it.appLanguage = language
            it.display = it.display.copy(fontSize = size)
        }
        val wanted = fontScale.toFloat()
        shell("settings put system font_scale $fontScale")
        compose.waitForTheSystemRebuildAt(wanted)
        compose.activityRule.scenario.recreate()
        compose.waitUntil(15_000) { runCatching { compose.activity.resources.configuration.fontScale == wanted }.getOrDefault(false) }
        compose.waitForIdle()
    }

    private fun show(text: String, code: String) {
        val start = System.currentTimeMillis() / 1_000.0 - 60
        val line = TranscriptSegment(UUID.randomUUID(), text, isCommitted = true, startTimestamp = start, lastUpdateTimestamp = start + 6)
        compose.runOnUiThread {
            CaptionState.clear()
            CaptionState.show(PipelinePhase.Listening, engine = TranscriptionEngineKind.WhisperKit, interruptedBySystem = false, scheduledRetry = null, segments = listOf(line), listeningStartedAt = start, languageCode = code)
        }
        compose.waitUntil(5_000) { compose.onAllNodes(hasText(text.take(6), substring = true), useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty() }
        compose.waitForIdle()
    }

    private fun layoutOf(node: SemanticsNode): TextLayoutResult? {
        val layouts = ArrayList<TextLayoutResult>()
        node.config.getOrNull(SemanticsActions.GetTextLayoutResult)?.action?.invoke(layouts)
        return layouts.firstOrNull()
    }

    private fun assertEveryLetterHasAShapeAndEveryLineFitsItsBox(where: String, node: SemanticsNode, boldText: Boolean = false) {
        val layout = layoutOf(node) ?: error("$where: no text layout")
        val text = layout.layoutInput.text.text
        val style = layout.layoutInput.style
        val px = with(layout.layoutInput.density) { style.fontSize.toPx() }
        val lineHeightPx = with(layout.layoutInput.density) { style.lineHeight.toPx() }
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            textSize = px
            typeface = Typeface.create(Typeface.DEFAULT, if (boldText) 700 else 500, false)
        }
        val missing = text.codePoints().toArray()
            .filter { !Character.isWhitespace(it) && it != 0x200C && it != 0x200D && it != 0x200E && it != 0x200F }
            .filter { !paint.hasGlyph(String(Character.toChars(it))) }
        assertTrue("$where: no shape in the phone's fonts for ${missing.joinToString { "U+%04X".format(it) }}", missing.isEmpty())
        assertTrue("$where: ${layout.lineCount} lines of ${lineHeightPx}px need more than the box's ${node.size.height}px", node.size.height + 1 >= layout.lineCount * lineHeightPx)
        val ink = Rect()
        var previousBottom = Float.NaN
        for (line in 0 until layout.lineCount) {
            paint.getTextBounds(text, layout.getLineStart(line), layout.getLineEnd(line), ink)
            val inkTop = layout.getLineBaseline(line) + ink.top
            val inkBottom = layout.getLineBaseline(line) + ink.bottom
            val line1 = "line ${line + 1} of ${layout.lineCount}: ink ${inkTop}..$inkBottom in a box ${layout.getLineTop(line)}..${layout.getLineBottom(line)}"
            if (line == 0) assertTrue("$where: the tops of the letters are cut off, $line1", inkTop >= -1f)
            if (line == layout.lineCount - 1) assertTrue("$where: the bottoms of the letters are cut off, $line1 of ${node.size.height}", inkBottom <= node.size.height + 1f)
            if (!previousBottom.isNaN()) assertTrue("$where: the letters of two lines run into each other, $line1, the line above ends at $previousBottom", previousBottom - inkTop <= px * SHARED_LEADING)
            previousBottom = inkBottom
        }
    }

    private fun theNewestCaptionLine(text: String): SemanticsNode =
        compose.onAllNodes(hasText(text.take(6), substring = true), useUnmergedTree = true).fetchSemanticsNodes().first { layoutOf(it) != null }

    private companion object {
        const val SHARED_LEADING = 0.04f
    }

    private val amharic = "ሰላም ነው፣ ዶክተሩ በጥቂት ደቂቃዎች ውስጥ ያዩዎታል፣ እባክዎ ከፋርማሲው የተሰጠዎትን ደብዳቤ ይዘው ይምጡ።"
    private val hindi = "डॉक्टर कुछ ही मिनटों में आपको देखेंगे, कृपया दवा की दुकान से मिला पर्चा साथ लाइए। मैंने कहा कि सब ठीक है।"

    @Test
    fun aLongAmharicLineAtTheLargestCaptionSizeHasEveryLetterAndRoomForEveryLine() {
        inLanguage(AppLanguage.Amharic, 64.0, "1.0")
        show(amharic, "am")
        assertEveryLetterHasAShapeAndEveryLineFitsItsBox("Amharic caption", theNewestCaptionLine(amharic))
    }

    @Test
    fun aLongHindiLineAtTheLargestCaptionSizeHasEveryLetterAndRoomForEveryLine() {
        inLanguage(AppLanguage.Hindi, 64.0, "1.0")
        show(hindi, "hi")
        assertEveryLetterHasAShapeAndEveryLineFitsItsBox("Hindi caption", theNewestCaptionLine(hindi))
    }

    @Test
    fun aLongBoldHindiLineAtTheLargestCaptionSizeHasRoomForEveryLine() {
        app.settings.change { it.display = it.display.copy(boldText = true) }
        inLanguage(AppLanguage.Hindi, 64.0, "1.0")
        show(hindi, "hi")
        assertEveryLetterHasAShapeAndEveryLineFitsItsBox("bold Hindi caption", theNewestCaptionLine(hindi), boldText = true)
    }

    private fun assertTheAlertBannersFit(language: AppLanguage, code: String, line: String) {
        inLanguage(language, 30.0, "2.0")
        show(line, code)
        val alert = SoundAlert(event = SoundEventCatalog.event("door_bell")!!, confidence = 0.9, timestamp = System.currentTimeMillis() / 1_000.0)
        compose.runOnUiThread {
            CaptionState.sound(alert)
            CaptionState.battery(BatteryWarning.Critical(9))
        }
        compose.waitUntil(5_000) { compose.onAllNodes(hasText(alert.event.name), useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty() }
        compose.waitForIdle()
        val ui = language.resolved(emptyList())
        val words = listOf(
            alert.event.name,
            tr("נשמע עכשיו", "Heard just now", ui),
            tr("הסוללה ב־%1%", "Battery at %1%", listOf("9"), ui),
            tr("הטלפון עלול להיכבות באמצע השיחה. חברו אותו למטען.", "The phone might shut down mid-conversation. Plug in a charger.", ui),
        )
        for (text in words) {
            val node = compose.onAllNodes(hasText(text), useUnmergedTree = true).fetchSemanticsNodes().firstOrNull { layoutOf(it) != null }
            assertTrue("${language.rawValue} banner: no text drawn for \"$text\"", node != null)
            assertEveryLetterHasAShapeAndEveryLineFitsItsBox("${language.rawValue} banner \"${text.take(12)}\"", node!!)
        }
    }

    @Test
    fun theAmharicAlertBannersHaveEveryLetterAndRoomForEveryLineAtTheLargestText() = assertTheAlertBannersFit(AppLanguage.Amharic, "am", amharic)

    @Test
    fun theHindiAlertBannersHaveEveryLetterAndRoomForEveryLineAtTheLargestText() = assertTheAlertBannersFit(AppLanguage.Hindi, "hi", hindi)
}
