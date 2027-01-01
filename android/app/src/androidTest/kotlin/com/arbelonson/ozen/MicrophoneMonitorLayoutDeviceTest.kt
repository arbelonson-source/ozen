package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.width
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isSelectable
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.arbelonson.ozen.core.AudioInputDescriptor
import com.arbelonson.ozen.core.AudioPortType
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.ui.OzenTheme
import org.junit.After
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

class MicrophoneMonitorLayoutDeviceTest {
    @get:Rule val compose = createAndroidComposeRule<MainActivity>()

    private val previousLanguage = Localization.language
    private val previousMotion = ReducedMotion.isOn

    @After
    fun restore() {
        compose.runOnUiThread {
            Localization.language = previousLanguage
            ReducedMotion.isOn = previousMotion
        }
    }

    private fun show(content: @Composable () -> Unit) {
        compose.runOnUiThread {
            Localization.language = UILanguage.English
            compose.activity.setContent {
                CompositionLocalProvider(
                    LocalDensity provides Density(LocalDensity.current.density, fontScale = 2f),
                    LocalLayoutDirection provides LayoutDirection.Rtl,
                ) {
                    OzenTheme(dark = true, highContrast = true) { Box(Modifier.width(320.dp)) { content() } }
                }
            }
        }
    }

    @Test
    fun theLevelFollowsTheRecordingMicrophoneBeforeTheNextChoice() {
        val lapel = AudioInputDescriptor("usb:1", "Lapel microphone", AudioPortType.Usb)
        val headset = AudioInputDescriptor("bt:2", "Headset", AudioPortType.Bluetooth)
        val phone = AudioInputDescriptor("phone", "Phone", AudioPortType.BuiltInMic)
        val selected = mutableStateOf(lapel)
        show {
            MicPickerScreen(
                inputs = listOf(lapel, headset, phone),
                selected = selected.value,
                listening = true,
                phoneSoundStopped = false,
                level = { 0.6f },
                onChoose = { input ->
                    if (input == lapel) false else {
                        selected.value = input
                        true
                    }
                },
                onRefresh = {},
                onClose = {},
            )
        }
        fun row(title: String) = compose.onNode(hasText(title) and isSelectable())
        fun checkLevel(current: String, next: String) {
            val choice = row(current).assertIsSelected().assertHeightIsAtLeast(48.dp).getUnclippedBoundsInRoot()
            val meter = compose.onNodeWithContentDescription("Input level").getUnclippedBoundsInRoot()
            val following = row(next).getUnclippedBoundsInRoot()
            assertTrue("Level $meter should follow $choice before $following", meter.top >= choice.bottom && meter.bottom + 4.dp <= following.top)
        }
        checkLevel(lapel.portName, headset.portName)
        row(headset.portName).performScrollTo().performClick()
        checkLevel(headset.portName, "This phone’s microphone")

        row(lapel.portName).performScrollTo().performClick()
        checkLevel(headset.portName, "This phone’s microphone")
        val warning = compose.onNodeWithText("The phone did not switch", substring = true).getUnclippedBoundsInRoot()
        val refused = row(lapel.portName).getUnclippedBoundsInRoot()
        val inUse = row(headset.portName).getUnclippedBoundsInRoot()
        assertTrue("Warning $warning belongs between $refused and $inUse", warning.top >= refused.bottom && warning.bottom + 4.dp <= inUse.top)
    }

    @Test
    fun duringRecordingStopAndTheMeterComeBeforeTheLongInstructions() {
        val speakers = compose.runOnUiThread { (compose.activity.application as OzenApplication).captions }
        val previousProgress = SpeakerRecordings.progress.value
        try {
            compose.runOnUiThread { SpeakerRecordings.progress.value = 0.5 }
            show { SpeakerEnrollmentScreen(speakers, onClose = {}) }
            val meter = compose.onNodeWithContentDescription("Input level").getUnclippedBoundsInRoot()
            val stop = compose.onNodeWithText("Stop without saving").assertHeightIsAtLeast(48.dp).getUnclippedBoundsInRoot()
            val guide = compose.onNodeWithText("Ask the person", substring = true).getUnclippedBoundsInRoot()
            assertTrue("Meter $meter and Stop $stop must precede $guide", meter.bottom + 4.dp <= stop.top && stop.bottom + 4.dp <= guide.top)
            compose.runOnIdle { SpeakerRecordings.progress.value = 1.0 }
            compose.onNodeWithText("Saving the voiceprint…")
                .assert(SemanticsMatcher.expectValue(SemanticsProperties.LiveRegion, LiveRegionMode.Polite))
        } finally {
            compose.runOnUiThread { SpeakerRecordings.progress.value = previousProgress }
        }
    }

    @Test
    fun reducedMotionShowsOnlyTheMeasuredBarsFromTheRightWithWarmColorReservedForPeaks() {
        val reading = mutableFloatStateOf(0f)
        compose.runOnUiThread { ReducedMotion.isOn = { true } }
        show {
            val level = reading.floatValue
            key(level) {
                Box(Modifier.background(MaterialTheme.colorScheme.surface)) {
                    LevelMeter({ level }, active = true)
                }
            }
        }
        fun bars(level: Float): List<Color> {
            compose.runOnIdle { reading.floatValue = level }
            val pixels = compose.onNodeWithContentDescription("Input level").captureToImage().toPixelMap()
            // Sample the full bars below the short center dashes.
            val y = pixels.height - with(compose.density) { 4.dp.roundToPx() }
            return List(pixels.width) { x -> pixels[x, y] }
        }
        assertTrue("Silence lit a bar", bars(0f).none { it.luminance() > 0.1f })
        val quiet = bars(0.4f)
        assertTrue("The quiet signal reached the far half", quiet.take(quiet.size / 2).none { it.luminance() > 0.1f })
        assertTrue("The right side stayed dark", quiet.takeLast(quiet.size / 2).count { it.luminance() > 0.1f } > quiet.size / 6)
        assertTrue("Quiet speech lit a peak", quiet.none { it.red > it.blue + 0.25f })
        val loud = bars(1f)
        assertTrue("Peak missing at the left", loud.take(loud.size / 10).any { it.red > it.blue + 0.25f })
        val normal = loud.takeLast(loud.size / 10)
        assertTrue("White bars missing at the right", normal.count { it.red > 0.95f && it.green > 0.95f && it.blue > 0.95f } > normal.size / 2)
        assertTrue("Only the peaks may be colored", loud.takeLast(loud.size * 8 / 10).all { it.red == it.green && it.green == it.blue })
    }
}
