package com.arbelonson.ozen.core

import java.util.concurrent.atomic.AtomicLong
import kotlin.math.max
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.BufferOverflow
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.launch

class FlowAudioFanOut(
    source: Flow<CapturedChunk>,
    scope: CoroutineScope,
    count: Int,
    bufferLimit: Int = AudioFanOut.DEFAULT_BUFFER_LIMIT,
    onGlitch: () -> Unit = {},
    onFailure: (Throwable) -> Unit = {},
    onChunk: (FloatArray) -> Unit = {},
    room: Flow<FloatArray>? = null,
) {
    constructor(
        scope: CoroutineScope,
        source: Flow<FloatArray>,
        count: Int,
        bufferLimit: Int = AudioFanOut.DEFAULT_BUFFER_LIMIT,
        onGlitch: () -> Unit = {},
        onFailure: (Throwable) -> Unit = {},
        onChunk: (FloatArray) -> Unit = {},
    ) : this(source.map { CapturedChunk(it, playback = false) }, scope, count, bufferLimit, onGlitch, onFailure, onChunk)

    val taggedOutputs: List<Flow<CapturedChunk>>
    val outputs: List<Flow<FloatArray>>
    private val pump: Job
    private val roomPump: Job?
    val hearsRoomApart: Boolean get() = roomPump != null
    private val channels: List<Channel<CapturedChunk>>
    private val delivered = AtomicLong()
    val engineSamples: Long get() = delivered.get()

    /** Nothing more comes from the source; what came is in the outputs. */
    @Volatile
    var sourceEnded = false
        private set

    init {
        channels = List(max(count, 1)) { index ->
            Channel<CapturedChunk>(max(bufferLimit, 1), BufferOverflow.DROP_OLDEST) { lost ->
                if (index == 0) delivered.addAndGet(-lost.samples.size.toLong())
            }
        }
        taggedOutputs = channels.map { it.receiveAsFlow() }
        outputs = taggedOutputs.map { output -> output.map { it.samples } }
        val fed = if (room == null) channels else channels.dropLast(1)
        roomPump = room?.let {
            scope.launch(start = CoroutineStart.ATOMIC) {
                try {
                    room.collect { chunk ->
                        ensureActive()
                        channels.last().trySend(CapturedChunk(AudioFanOut.withoutGlitches(chunk), playback = false))
                    }
                } finally {
                    channels.last().close()
                }
            }
        }
        pump = scope.launch(start = CoroutineStart.ATOMIC) {
            var failure: Exception? = null
            try {
                source.collect { chunk ->
                    // What was taken of a caller's sound isn't given again, so
                    // it still goes on its way: the next session replays it.
                    if (room == null) ensureActive()
                    val glitched = !chunk.samples.all { it.isFinite() }
                    val forwarded = if (glitched) CapturedChunk(AudioFanOut.withoutGlitches(chunk.samples), chunk.playback) else chunk
                    if (glitched) onGlitch()
                    delivered.addAndGet(forwarded.samples.size.toLong())
                    onChunk(forwarded.samples)
                    for (channel in fed) channel.trySend(forwarded)
                    ensureActive()
                }
                sourceEnded = true
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                failure = error
            } finally {
                for (channel in fed) channel.close()
            }
            failure?.let(onFailure)
        }
    }

    // Clear on the pump's dispatcher before any consumer starts listening.
    fun discardBeforeListening() {
        for (channel in channels) {
            while (channel.tryReceive().isSuccess) Unit
        }
        delivered.set(0L)
    }

    fun cancel() {
        pump.cancel()
        roomPump?.cancel()
    }
}
