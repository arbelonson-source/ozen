package com.arbelonson.ozen

import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.AudioCapturing
import com.arbelonson.ozen.core.AudioInputDescriptor
import com.arbelonson.ozen.core.AudioPermission
import com.arbelonson.ozen.core.CallSettings
import com.arbelonson.ozen.core.FakeCallLine
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.emptyFlow

internal class CallTestSession(simple: Boolean = false) : AutoCloseable {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    val app = instrumentation.targetContext.applicationContext as OzenApplication
    val line = FakeCallLine()
    val calls get() = app.captions.calls
    private val before = app.settings.current.value.copy()

    private class NoSound : AudioCapturing {
        override val availableInputs = emptyList<AudioInputDescriptor>()
        override val selectedInputUID: String? = null
        override val inputLevel = 0f
        override var onInputsChanged: (() -> Unit)? = null
        override var onCaptureLost: (() -> Unit)? = null
        override suspend fun requestPermission() = AudioPermission.Granted
        override suspend fun prepareSession(preferredInputUID: String?) = Unit
        override fun startCapture(): Flow<FloatArray> = emptyFlow()
        override fun stopCapture() = Unit
        override fun selectInput(uid: String) = Unit
        override fun refreshInputs() = Unit
    }

    init {
        app.settings.change {
            it.calls = CallSettings(takesCalls = true, usesSimpleScreen = simple)
            it.hasCompletedOnboarding = true
        }
        replace(CaptionSession(app, app.settings, app.homeServerCode, app.cloudKeys, NoSound(), callLine = line))
    }

    private fun replace(next: CaptionSession) = onMain {
        app.captions.close()
        CaptionState.clear()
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
        replace(CaptionSession(app, app.settings, app.homeServerCode, app.cloudKeys))
    }

    private fun PhoneCalls.callId() = screen.value.callId
}
