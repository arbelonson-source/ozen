package com.arbelonson.ozen.core

import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.map

enum class AudioPermission {
    Granted,
    Denied,
}

class CapturedChunk(val samples: FloatArray, val playback: Boolean)

interface AudioCapturing {
    val waitingForMicrophone: Boolean get() = false
    val availableInputs: List<AudioInputDescriptor>
    val selectedInputUID: String?

    val inputInUse: AudioInputDescriptor? get() = null

    val needsCaptionSource: Boolean get() = false
    val capturingPlayback: Boolean get() = false
    val inputLevel: Float

    var onInputsChanged: (() -> Unit)?
    var onCaptureLost: (() -> Unit)?

    fun silenceIsCall(): Boolean = false

    suspend fun requestPermission(): AudioPermission

    suspend fun prepareSession(preferredInputUID: String?)

    fun startCapture(): Flow<FloatArray>

    fun startTaggedCapture(): Flow<CapturedChunk> = startCapture().map { CapturedChunk(it, playback = false) }

    fun stopCapture()

    fun endPhoneSound() {}

    fun selectInput(uid: String)

    fun refreshInputs()
}
