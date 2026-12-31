package com.arbelonson.ozen

import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.CallSettings
import com.arbelonson.ozen.core.FakeCallLine

internal class CallTestSession(simple: Boolean = false) : AutoCloseable {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    val app = instrumentation.targetContext.applicationContext as OzenApplication
    val line = FakeCallLine()
    val calls get() = app.captions.calls
    private val before = app.settings.current.value.copy()

    init {
        app.settings.change {
            it.calls = CallSettings(takesCalls = true, usesSimpleScreen = simple)
            it.hasCompletedOnboarding = true
        }
        replace { CaptionSession(app, app.settings, app.homeServerCode, app.cloudKeys, ClipAudio(FloatArray(1_600)), callLine = line) }
    }

    private fun replace(build: () -> CaptionSession) = onMain {
        app.captions.close()
        CaptionState.clear()
        val next = build()
        next.launchHandled = true
        app.replaceCaptions(next)
    }

    fun onMain(body: () -> Unit) = instrumentation.runOnMainSync(body)

    fun ring(name: String = "Dana", id: String = "a") = onMain { line.ring(name, id = id) }

    override fun close() {
        onMain { calls.callId()?.let { calls.decline(it); calls.hangUp(it) } }
        app.settings.change {
            it.calls = before.calls
            it.hasCompletedOnboarding = before.hasCompletedOnboarding
            it.appLanguage = before.appLanguage
            it.display = before.display
        }
        replace { CaptionSession(app, app.settings, app.homeServerCode, app.cloudKeys) }
    }

    private fun PhoneCalls.callId() = screen.value.callId
}
