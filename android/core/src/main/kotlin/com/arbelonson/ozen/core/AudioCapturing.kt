package com.arbelonson.ozen.core

import kotlinx.coroutines.flow.Flow

enum class AudioPermission {
    Granted,
    Denied,
}

interface AudioCapturing {
    val availableInputs: List<AudioInputDescriptor>
    val selectedInputUID: String?

    val inputInUse: AudioInputDescriptor? get() = null

    val capturingPlayback: Boolean get() = false
    val inputLevel: Float

    var onInputsChanged: (() -> Unit)?
    var onCaptureLost: (() -> Unit)?

    fun silenceIsCall(): Boolean = false

    suspend fun requestPermission(): AudioPermission

    suspend fun prepareSession(preferredInputUID: String?)

    fun startCapture(): Flow<FloatArray>

    fun stopCapture()

    fun selectInput(uid: String)

    fun refreshInputs()
}
