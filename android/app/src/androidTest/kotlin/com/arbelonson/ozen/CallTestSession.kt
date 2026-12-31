package com.arbelonson.ozen

import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.AudioCapturing
import com.arbelonson.ozen.core.CallSettings
import com.arbelonson.ozen.core.CapturedChunk
import com.arbelonson.ozen.core.FakeCallLine
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.map

internal class CallTestSession(simple: Boolean = false, deadMicrophone: Boolean = false, realMicrophone: Boolean = false) : AutoCloseable {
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
        replace { CaptionSession(app, app.settings, app.homeServerCode, app.cloudKeys, if (realMicrophone) AndroidAudioCapture(app) else TimedClip(ClipAudio(FloatArray(1_600), deadMicrophoneAfter = deadMicrophone)), callLine = line) }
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

private class TimedClip(private val clip: ClipAudio) : AudioCapturing by clip {
    override fun startTaggedCapture(): Flow<CapturedChunk> =
        clip.startCapture().map { CapturedChunk(it, playback = false, beganNanos = System.nanoTime() - 1_000_000) }
}
