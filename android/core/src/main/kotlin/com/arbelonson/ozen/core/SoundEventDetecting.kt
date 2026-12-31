package com.arbelonson.ozen.core

import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.map

interface SoundEventDetecting {
    fun observations(audio: Flow<FloatArray>): Flow<SoundObservation>

    fun observations(audio: Flow<FloatArray>, availability: (Boolean) -> Unit): Flow<SoundObservation> = observations(audio)

    /** Keep competing labels together until each has passed the user's alert policy. */
    fun readings(audio: Flow<FloatArray>, availability: (Boolean) -> Unit): Flow<List<SoundObservation>> =
        observations(audio, availability).map { listOf(it) }
}
