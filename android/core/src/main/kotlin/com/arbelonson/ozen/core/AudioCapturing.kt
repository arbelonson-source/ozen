package com.arbelonson.ozen.core

import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.map

enum class AudioPermission {
    Granted,
    Denied,
}

class CapturedChunk(val samples: FloatArray, val playback: Boolean, val beganNanos: Long? = null)

interface AudioCapturing {
    val availableInputs: List<AudioInputDescriptor>
    val selectedInputUID: String?

    val inputInUse: AudioInputDescriptor? get() = null

    val capturingPlayback: Boolean get() = false

    var microphoneOnly: Boolean
        get() = false
        set(_) = Unit

    val inputLevel: Float

    var onInputsChanged: (() -> Unit)?
    var onCaptureLost: (() -> Unit)?

    fun silenceIsCall(): Boolean = false

    val isAllowed: Boolean get() = true

    suspend fun requestPermission(): AudioPermission

    suspend fun prepareSession(preferredInputUID: String?)

    fun startCapture(): Flow<FloatArray>

    val roomSound: Flow<FloatArray>? get() = null

    fun startRoomCapture(): Flow<FloatArray> = startCapture()

    fun startTaggedCapture(): Flow<CapturedChunk> = startCapture().map { CapturedChunk(it, playback = false) }

    fun stopCapture()

    fun selectInput(uid: String)

    fun refreshInputs()
}
