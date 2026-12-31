package com.arbelonson.ozen

import android.Manifest
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.lifecycle.Lifecycle
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.CallText
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.FixMethodOrder
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.MethodSorters

@FixMethodOrder(MethodSorters.NAME_ASCENDING)
@RunWith(AndroidJUnit4::class)
class CallWithoutMicrophoneDeviceTest {
    @get:Rule
    val compose = createEmptyComposeRule()

    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext

    @Before
    fun hasNoMicrophone() {
        assumeTrue("only in a run of its own, before the permission is given", context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED)
    }

    private fun exists(tag: String) = compose.onAllNodesWithTag(tag).fetchSemanticsNodes(atLeastOneRootRequired = false).isNotEmpty()

    private fun shown(text: String) = compose.onAllNodesWithText(text, substring = true).fetchSemanticsNodes(atLeastOneRootRequired = false).isNotEmpty()

    private fun waitFor(what: String, done: () -> Boolean) {
        val gives = SystemClock.elapsedRealtime() + 30_000
        while (!done()) {
            assertTrue("no $what; service types ${serviceTypes()}", SystemClock.elapsedRealtime() < gives)
            compose.mainClock.advanceTimeBy(100)
            SystemClock.sleep(50)
        }
    }

    private fun serviceTypes(): Int? =
        ParcelFileDescriptor.AutoCloseInputStream(instrumentation.uiAutomation.executeShellCommand("dumpsys activity services ${context.packageName}/.ListeningService")).use { it.readBytes().decodeToString() }
            .let { Regex("isForeground=true.*?types=(?:0x)?([0-9a-fA-F]+)").find(it)?.groupValues?.get(1)?.toInt(16) }

    private fun answer(s: CallTestSession) {
        s.ring()
        waitFor("ring") { exists(ANSWER_CALL) }
        compose.onNodeWithTag(ANSWER_CALL).performClick()
        waitFor("call, answered without a question first") { exists(HANG_UP) && s.line.phase.value.isConnected }
    }

    @Test
    fun aSimpleScreenSaysThatNobodyHearsAndHasNothingToPress() {
        CallTestSession(simple = true, realMicrophone = true).use { s ->
            ActivityScenario.launch(MainActivity::class.java).use {
                answer(s)
                waitFor("word that the caller can't hear") { shown(CallText.callerUnheard) }
                assertFalse(exists(ALLOW_MICROPHONE))
            }
        }
    }

    @Test
    fun bTheCallsServiceRunsWithoutTheMicrophoneAndTakesItOnOnceItIsAllowed() {
        CallTestSession(realMicrophone = true).use { s ->
            ActivityScenario.launch(MainActivity::class.java).use { scenario ->
                answer(s)
                waitFor("service that needs no microphone") { serviceTypes() == ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC }
                waitFor("way to allow the microphone") { exists(ALLOW_MICROPHONE) && shown(CallText.callerUnheard) }
                SystemClock.sleep(12_000)
                assertTrue("the call did not outlive the time a service has to come up", s.line.phase.value.isConnected)
                scenario.moveToState(Lifecycle.State.CREATED)
                instrumentation.uiAutomation.grantRuntimePermission(context.packageName, Manifest.permission.RECORD_AUDIO)
                scenario.moveToState(Lifecycle.State.RESUMED)
                waitFor("microphone service") { serviceTypes()?.let { it and ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE != 0 } == true }
                waitFor("the button to go") { !exists(ALLOW_MICROPHONE) }
            }
        }
    }
}
