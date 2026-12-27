package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.PhoneModelCatalog
import com.arbelonson.ozen.core.PhoneModelSwitch
import com.arbelonson.ozen.core.UILanguage
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ModelSwitchTryAgainDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val app = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext as OzenApplication
    private val before = app.settings.current.value.copy()

    @Before
    fun hebrewWithNothingChosen() {
        app.settings.change {
            it.languageCode = "he"
            it.phoneModelFile = null
        }
    }

    @After
    fun putBack() {
        app.settings.change {
            it.languageCode = before.languageCode
            it.phoneModelFile = before.phoneModelFile
        }
    }

    @Test
    fun aFailedSwitchInTheListOffersTryAgainThatAsksForTheSameModelOnce() {
        val models = FakePhoneModels(app.settings)
        compose.runOnUiThread {
            compose.activity.setContent {
                val settings by app.settings.current.collectAsState()
                Column(Modifier.verticalScroll(rememberScrollState())) { PhoneModelPicker(settings, models, chooseBestAfterTest = false) }
            }
        }
        val file = PhoneModelCatalog.offered(UILanguage.Hebrew)[1].file
        compose.runOnUiThread { models.switching.value = PhoneModelSwitch.Failed(file) }
        compose.waitUntil(5_000) { compose.onAllNodesWithTag("model-switch-retry").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithTag("model-switch-retry").performClick()
        assertEquals(listOf(file to true), models.chosen.toList())
        compose.runOnUiThread { models.switching.value = PhoneModelSwitch.Downloading(file, 0.0) }
        compose.waitForIdle()
        assertEquals(0, compose.onAllNodesWithTag("model-switch-retry").fetchSemanticsNodes().size)
    }

    @Test
    fun aFailedSwitchOnTheCrashCardOffersTryAgainThatSwitchesAgain() {
        val model = PhoneModelCatalog.all.first()
        val lighter = PhoneModelCatalog.all.last()
        var switched = 0
        compose.runOnUiThread {
            compose.activity.setContent {
                ModelLoadCrashCard(model, lighter, inUseBytes = null, switching = PhoneModelSwitch.Failed(lighter.file), onSwitch = { switched += 1 }, onRetry = {})
            }
        }
        compose.waitUntil(5_000) { compose.onAllNodesWithTag("model-switch-retry").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithTag("model-switch-retry").performClick()
        assertEquals(1, switched)
    }

    @Test
    fun otherStatesOfferNoTryAgain() {
        val model = PhoneModelCatalog.all.first()
        val lighter = PhoneModelCatalog.all.last()
        compose.runOnUiThread {
            compose.activity.setContent {
                ModelLoadCrashCard(model, lighter, inUseBytes = null, switching = PhoneModelSwitch.Offline(lighter.file), onSwitch = {}, onRetry = {})
            }
        }
        compose.waitForIdle()
        assertEquals(0, compose.onAllNodesWithTag("model-switch-retry").fetchSemanticsNodes().size)
    }
}
