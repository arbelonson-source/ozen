package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.PhoneModelCatalog
import com.arbelonson.ozen.core.PhoneModelSwitch
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.OzenTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class PhoneModelPickerLayoutDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val app = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext as OzenApplication
    private val models = FakePhoneModels(app.settings)
    private val offered = PhoneModelCatalog.offered(UILanguage.English)
    private val settings = mutableStateOf(app.settings.current.value.copy().also {
        it.spokenLanguage = UILanguage.English
        it.phoneModelFile = offered.first().file
    })

    private fun show(direction: LayoutDirection) {
        compose.runOnUiThread {
            compose.activity.setContent {
                CompositionLocalProvider(
                    LocalDensity provides Density(LocalDensity.current.density, fontScale = 2f),
                    LocalLayoutDirection provides direction,
                ) {
                    OzenTheme(dark = false) {
                        Column(Modifier.width(288.dp).verticalScroll(rememberScrollState())) {
                            PhoneModelPicker(settings.value, models, chooseBestAfterTest = false)
                        }
                    }
                }
            }
        }
    }

    @Test
    fun deleteLeavesTheFullWidthForTheModelAtLargeTextInRtl() {
        val file = offered.last().file
        models.installed.value = setOf(file)
        show(LayoutDirection.Rtl)
        val row = compose.onNodeWithTag("phone-model-$file").fetchSemanticsNode()
        val delete = compose.onNodeWithTag("phone-model-delete-$file").fetchSemanticsNode()
        val list = compose.onNodeWithTag("phone-model-list").fetchSemanticsNode()
        assertEquals(list.size.width, row.size.width)
        assertTrue(delete.positionInRoot.y >= row.positionInRoot.y + row.size.height - 1)
    }

    @Test
    fun theDownloadNoteStaysWithItsModelUntilCheckingFinishes() {
        val file = offered.first().file
        val current = offered.last().file
        settings.value = settings.value.copy().also { it.phoneModelFile = current }
        models.installed.value = setOf(current)
        models.switching.value = PhoneModelSwitch.Downloading(file, 0.5)
        show(LayoutDirection.Ltr)
        val row = compose.onNodeWithTag("phone-model-$file")
        row.assertIsSelected().assert(hasText(tr("מורידים… %1%", "Downloading… %1%", listOf("50"))))
        val note = compose.onNodeWithText(tr("הכתוביות ממשיכות עם המודל הנוכחי עד שהחדש יהיה מוכן.", "Captions keep using the current model until the new one is ready."))
        val active = row.fetchSemanticsNode()
        val next = compose.onNodeWithTag("phone-model-${offered[1].file}").fetchSemanticsNode()
        val message = note.fetchSemanticsNode()
        assertTrue(message.positionInRoot.y >= active.positionInRoot.y + active.size.height - 1)
        assertTrue(message.positionInRoot.y + message.size.height <= next.positionInRoot.y + 1)
        compose.runOnIdle { models.switching.value = PhoneModelSwitch.Downloading(file, 1.0, checking = true) }
        row.assert(hasText(tr("בודקים את הקובץ…", "Checking the file…")))
        note.assertExists()
        compose.runOnIdle {
            models.installed.value = setOf(current, file)
            settings.value = settings.value.copy().also { it.phoneModelFile = file }
            models.switching.value = PhoneModelSwitch.Idle
        }
        row.assertIsSelected().assert(hasText(tr("כבר בטלפון", "Already on the phone")))
        note.assertDoesNotExist()
    }
}
