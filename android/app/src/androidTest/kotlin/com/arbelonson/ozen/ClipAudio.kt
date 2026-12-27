package com.arbelonson.ozen

import com.arbelonson.ozen.core.AudioCapturing
import com.arbelonson.ozen.core.AudioInputDescriptor
import com.arbelonson.ozen.core.AudioPermission
import com.arbelonson.ozen.core.AudioPortType
import java.util.Random
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow

class ClipAudio(
    private val samples: FloatArray,
    private val after: FloatArray? = null,
    private val deadMicrophoneAfter: Boolean = false,
    private val loop: Boolean = false,
) : AudioCapturing {
    @Volatile
    var fedAll = false

    @Volatile
    var fedSamples = 0L

    @Volatile
    private var stopped = false

    override val availableInputs = listOf(AudioInputDescriptor("builtInMic:clip", "Clip", AudioPortType.BuiltInMic))
    override val selectedInputUID: String = availableInputs.first().uid
    override val inputLevel = 0f
    override var onInputsChanged: (() -> Unit)? = null
    override var onCaptureLost: (() -> Unit)? = null

    override suspend fun requestPermission() = AudioPermission.Granted

    override suspend fun prepareSession(preferredInputUID: String?) {}

    override fun startCapture(): Flow<FloatArray> = flow {
        stopped = false
        do {
            for (start in samples.indices step CHUNK) {
                if (stopped) return@flow
                val chunk = samples.copyOfRange(start, minOf(start + CHUNK, samples.size))
                emit(chunk)
                fedSamples += chunk.size
                delay(100)
            }
        } while (loop)
        fedAll = true
        val room = Random(ROOM_SEED)
        while (!stopped) {
            emit(
                when {
                    deadMicrophoneAfter -> FloatArray(CHUNK)
                    after != null -> after.copyOf()
                    else -> roomNoise(room)
                },
            )
            delay(100)
        }
    }

    override fun stopCapture() {
        stopped = true
    }

    override fun selectInput(uid: String) {}

    override fun refreshInputs() {}

    companion object {
        const val CHUNK = 1_600
        const val ROOM_SEED = 20_261_209L
        const val ROOM_PEAK = 0.0014f

        fun roomNoise(random: Random): FloatArray =
            FloatArray(CHUNK) { (random.nextFloat() * 2f - 1f) * ROOM_PEAK }
    }
}
