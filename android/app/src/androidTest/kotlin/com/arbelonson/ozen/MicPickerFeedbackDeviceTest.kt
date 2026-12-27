package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsSelected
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
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.arbelonson.ozen.core.AudioInputDescriptor
import com.arbelonson.ozen.core.AudioPortType
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class MicPickerFeedbackDeviceTest {
    @get:Rule val compose = createAndroidComposeRule<MainActivity>()

    private val phone = AudioInputDescriptor("built-in", "Phone", AudioPortType.BuiltInMic)
    private val lapel = AudioInputDescriptor("usb:lapel", "External microphone for the meeting room", AudioPortType.Usb)
    private val selected = mutableStateOf<AudioInputDescriptor?>(phone)
    private val listening = mutableStateOf(true)
    private var refreshes = 0

    private fun show(choose: (AudioInputDescriptor) -> Boolean = { selected.value = it; true }) {
        compose.runOnUiThread {
            compose.activity.setContent {
                CompositionLocalProvider(
                    LocalDensity provides Density(LocalDensity.current.density, fontScale = 2f),
                    LocalLayoutDirection provides LayoutDirection.Rtl,
                ) {
                    Box(Modifier.width(320.dp)) {
                        val input = selected.value
                        MicPickerScreen(
                            inputs = listOf(phone, lapel),
                            selected = input,
                            listening = listening.value,
                            phoneSoundStopped = false,
                            level = { if (input == phone) 0.8f else 0.2f },
                            onChoose = choose,
                            onRefresh = { refreshes++ },
                            onClose = {},
                        )
                    }
                }
            }
        }
        compose.waitForIdle()
    }

    @Test
    fun switchingWhileListeningDropsThePreviousMicrophonesReading() {
        show()
        val meter = compose.onNodeWithContentDescription("Input level")
        meter.assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "80 percent"))
        val row = compose.onNode(hasText(lapel.portName) and isSelectable())
        row.performScrollTo().performClick()
        row.assertIsSelected()
        meter.assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "20 percent"))
    }

    @Test
    fun stoppingReplacesTheLiveReadingWithTheIdleExplanation() {
        show()
        compose.onNodeWithContentDescription("Input level").assertExists()
        compose.runOnUiThread { listening.value = false }
        compose.onNodeWithContentDescription("Input level").assertDoesNotExist()
        compose.onNodeWithText("The meter is only active while listening.").performScrollTo().assertIsDisplayed()
    }

    @Test
    fun withoutASelectionThePickerDoesNotPointToAMarkedMicrophone() {
        selected.value = null
        listening.value = false
        show { false }
        compose.onNode(hasText(lapel.portName) and isSelectable()).performScrollTo().performClick()
        compose.onNodeWithText("The phone did not switch to “${lapel.portName}”. Try reconnecting it.").assertExists()
        compose.onNodeWithText("The marked microphone", substring = true).assertDoesNotExist()
    }

    @Test
    fun refreshAndCloseFitOnANarrowScreenAtLargestText() {
        show()
        compose.onNodeWithContentDescription("Refresh").assertIsDisplayed().performClick()
        compose.onNodeWithText("Close").assertIsDisplayed()
        compose.runOnIdle { assertEquals(2, refreshes) }
    }
}
