package com.arbelonson.ozen.core

interface RecognitionLine : AutoCloseable {
    fun accept(audio: FloatArray, finish: Boolean): String
}

class StreamingPasses(private val open: () -> RecognitionLine) : WhisperPasses, AutoCloseable {
    override val specialTokenBegin = 0
    override fun tokenize(text: String): List<Int> = emptyList()

    private var line: RecognitionLine? = null
    private var consumed = 0
    private var gain = 1f
    private var closed = false

    override suspend fun run(audio: FloatArray, options: WhisperPassOptions): List<WhisperSegment> =
        synchronized(this) {
            check(!closed)
            require(options.language == "he")
            if (!options.isFinal && audio.size < 16000) return emptyList()
            val current = line ?: open().also {
                line = it
                gain = SpeechGain.streamingGain(audio)
            }
            try {
                var text = ""
                while (consumed < audio.size) {
                    val end = minOf(consumed + 1600, audio.size)
                    val chunk = audio.copyOfRange(consumed, end)
                    if (gain > 1f) {
                        for (i in chunk.indices) chunk[i] = (chunk[i] * gain).coerceIn(-1f, 1f)
                    }
                    text = current.accept(chunk, false)
                    consumed = end
                }
                if (options.isFinal) {
                    text = current.accept(FloatArray(24_000), true)
                    reset()
                }
                if (text.isBlank()) emptyList() else listOf(WhisperSegment(text.trim(), 0f, emptyList()))
            } catch (failure: Throwable) {
                reset()
                throw failure
            }
        }

    @Synchronized
    fun reset() {
        val previous = line
        consumed = 0
        line = null
        previous?.close()
    }

    @Synchronized
    override fun close() {
        closed = true
        reset()
    }
}
