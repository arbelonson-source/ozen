package com.arbelonson.ozen

import com.arbelonson.ozen.core.AudioCapturing
import com.arbelonson.ozen.core.CallAudioSwitch
import com.arbelonson.ozen.core.CapturedChunk
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.onEach

internal class CallerVoiceTap(
    private val capture: CallAudioSwitch,
    private val heard: (FloatArray) -> Unit,
) : AudioCapturing by capture {
    override fun startCapture(): Flow<FloatArray> {
        val inCall = capture.isInCall
        val sound = capture.startCapture()
        return if (inCall) sound.onEach { heard(it) } else sound
    }

    override fun startTaggedCapture(): Flow<CapturedChunk> {
        val inCall = capture.isInCall
        val sound = capture.startTaggedCapture()
        return if (inCall) sound.onEach { heard(it.samples) } else sound
    }
}
