package com.arbelonson.ozen

import android.content.Intent
import android.os.SystemClock
import android.util.Log
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.AppLanguage
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.PipelinePhase
import com.arbelonson.ozen.core.StartupResources
import com.arbelonson.ozen.core.TranscriptionEngineKind
import com.arbelonson.ozen.core.UILanguage
import java.util.concurrent.CopyOnWriteArrayList
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

object StartupWait {
    val waits = CopyOnWriteArrayList<Pair<Long, String>>()
    var prepared = false

    fun prepare(app: OzenApplication) {
        app.settings.change {
            it.hasCompletedOnboarding = true
            it.appLanguage = AppLanguage.French
            it.engine = TranscriptionEngineKind.HomeServer
            it.homeServerAddress = "127.0.0.1:9"
        }
        app.settings.waitForWrites()
        app.homeServerCode.save("code-for-the-test")
        StartupResources.onMainThreadWaited = { nanos -> waits += nanos to Throwable().stackTrace.drop(1).take(8).joinToString(" < ") }
        prepared = true
    }

    fun launch(app: OzenApplication) {
        app.startActivity(Intent(app, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }
}

@RunWith(AndroidJUnit4::class)
class StartupWaitDeviceTest {
    private val app = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext as OzenApplication

    @Test
    fun aLaunchInFrenchWithAHomeComputerNeverHoldsTheMainThreadForALongRead() {
        assumeTrue("name this class alone to run it", StartupWait.prepared)
        try {
            SystemClock.sleep(15_000)
            val report = "${StartupWait.waits.size} waits: " + StartupWait.waits.joinToString("; ") { "%.1f ms %s".format(it.first / 1e6, it.second) }
            Log.i("OzenStartupWait", report)
            // No wait only says something if the screen came up in French and captions got as far as the code.
            assertEquals(UILanguage.French, Localization.language)
            // Any phase past Idle means the home computer's engine was set up, which reads the code first.
            assertNotEquals(PipelinePhase.Idle, CaptionState.screen.value.phase)
            assertTrue(report, StartupWait.waits.isEmpty())
        } finally {
            StartupResources.onMainThreadWaited = null
            app.stopService(Intent(app, ListeningService::class.java))
            app.homeServerCode.remove()
            app.settings.change {
                it.appLanguage = AppLanguage.System
                it.engine = TranscriptionEngineKind.WhisperKit
                it.homeServerAddress = ""
            }
            app.settings.waitForWrites()
        }
    }
}
