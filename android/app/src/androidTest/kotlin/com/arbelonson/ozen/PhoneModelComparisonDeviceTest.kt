package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.wrapContentWidth
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertIsNotSelected
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.PhoneModel
import com.arbelonson.ozen.core.PhoneModelCatalog
import com.arbelonson.ozen.core.PhoneModelSwitch
import com.arbelonson.ozen.core.PhoneSpeed
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.OzenTheme
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class PhoneModelComparisonDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val app = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext as OzenApplication
    private val models = FakePhoneModels(app.settings)
    private val offered = PhoneModelCatalog.offered(UILanguage.English)
    private val target = offered.first()
    private val current = offered.last()

    private fun inRow(model: PhoneModel) = hasAnyAncestor(hasTestTag("phone-model-${model.file}"))

    private fun ratingFor(model: PhoneModel) = hasContentDescription(
        tr("%1 %2 מתוך 5", "%1 %2 out of 5", listOf(tr("דיוק", "Accuracy"), model.quality(UILanguage.English).toString())),
    )

    private fun show(fontScale: Float = 2f) {
        val settings = app.settings.current.value.copy().also {
            it.spokenLanguage = UILanguage.English
            it.phoneModelFile = current.file
            it.phoneSpeed = PhoneSpeed(gflops = 40.0, threads = 4, measuredAt = 1.0)
            it.phoneLiveMeasurement = null
        }
        models.installed.value = setOf(current.file)
        compose.runOnUiThread {
            compose.activity.setContent {
                CompositionLocalProvider(
                    LocalDensity provides Density(LocalDensity.current.density, fontScale = fontScale),
                    LocalLayoutDirection provides LayoutDirection.Rtl,
                ) {
                    OzenTheme(dark = true, highContrast = true) {
                        val width = if (fontScale > 1f) 264.dp else 360.dp
                        Column(Modifier.wrapContentWidth().width(width).verticalScroll(rememberScrollState())) {
                            PhoneModelPicker(settings, models, chooseBestAfterTest = false)
                        }
                    }
                }
            }
        }
    }

    @Test
    fun accuracyLeadsAndSpeedFollowsOnTheSameLineWhenThereIsRoomInRtl() {
        show(fontScale = 1f)
        val rating = compose.onNode(inRow(current) and ratingFor(current), useUnmergedTree = true).fetchSemanticsNode()
        val keepsUp = hasText(tr("עומד בקצב", "Keeps up"))
        val speed = compose.onNode(inRow(current) and keepsUp, useUnmergedTree = true).fetchSemanticsNode()
        assertTrue(speed.positionInRoot.x + speed.size.width <= rating.positionInRoot.x + 1)
        val middle = speed.positionInRoot.y + speed.size.height / 2f
        assertTrue(middle in rating.positionInRoot.y..(rating.positionInRoot.y + rating.size.height))
    }

    @Test
    fun aNarrowRowKeepsTheRatingAndSpeedAboveTheDescriptionAtLargeText() {
        show()
        val rating = compose.onNode(inRow(target) and ratingFor(target), useUnmergedTree = true).fetchSemanticsNode()
        val tooSlow = hasText(tr("איטי מדי בטלפון הזה", "Too slow on this phone"))
        val speed = compose.onNode(inRow(target) and tooSlow, useUnmergedTree = true).fetchSemanticsNode()
        val note = compose.onNode(inRow(target) and hasText(target.note), useUnmergedTree = true).fetchSemanticsNode()
        assertTrue(rating.positionInRoot.y + rating.size.height <= speed.positionInRoot.y + 1)
        assertTrue(speed.positionInRoot.y + speed.size.height <= note.positionInRoot.y + 1)
    }

    @Test
    fun aDownloadShowsEachWholePercentOnTheChosenModelWithoutRoundingDownTwice() {
        show()
        val row = compose.onNodeWithTag("phone-model-${target.file}")
        for (percent in listOf(28, 29, 57, 58)) {
            compose.runOnIdle { models.switching.value = PhoneModelSwitch.Downloading(target.file, percent / 100.0) }
            row.assertIsSelected().assert(hasText(tr("מורידים… %1%", "Downloading… %1%", listOf("$percent"))))
            compose.onNodeWithTag("phone-model-${current.file}").assertIsNotSelected()
        }
    }

    @Test
    fun aNewDownloadUpdatesSelectionAndLabelsWhileThePreviousBarIsStillMoving() {
        val other = offered[1]
        val previousMotion = ReducedMotion.isOn
        try {
            ReducedMotion.isOn = { false }
            models.switching.value = PhoneModelSwitch.Downloading(target.file, 0.11)
            show(fontScale = 1f)
            val oldRow = compose.onNodeWithTag("phone-model-${target.file}")
            val nextRow = compose.onNodeWithTag("phone-model-${other.file}")
            fun downloading(percent: Int) = hasText(tr("מורידים… %1%", "Downloading… %1%", listOf("$percent")))
            oldRow.assertIsSelected().assert(downloading(11))
            compose.mainClock.autoAdvance = false
            fun advance(state: PhoneModelSwitch) {
                compose.runOnUiThread { models.switching.value = state }
                compose.mainClock.advanceTimeBy(64)
            }
            advance(PhoneModelSwitch.Downloading(target.file, 0.58))
            oldRow.assert(downloading(58))
            advance(PhoneModelSwitch.Downloading(other.file, 0.03))
            oldRow.assertIsNotSelected().assert(downloading(58).not())
            nextRow.assertIsSelected().assert(downloading(3))
            advance(PhoneModelSwitch.Downloading(other.file, 1.0, checking = true))
            nextRow.assertIsSelected().assert(hasText(tr("בודקים את הקובץ…", "Checking the file…"))).assert(downloading(3).not())
        } finally {
            compose.mainClock.autoAdvance = true
            ReducedMotion.isOn = previousMotion
        }
    }
}
