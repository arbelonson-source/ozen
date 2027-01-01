package com.arbelonson.ozen.core

interface RecognitionLine : AutoCloseable {
    fun accept(audio: FloatArray, finish: Boolean): String
}

class StreamingPasses(private val open: () -> RecognitionLine) : WhisperPasses, AutoCloseable {
    override val specialTokenBegin = 0
    override fun tokenize(text: String): List<Int> = emptyList()

    private var line: RecognitionLine? = null
    private var consumed = 0
    private var closed = false

    override suspend fun run(audio: FloatArray, options: WhisperPassOptions): List<WhisperSegment> =
        synchronized(this) {
            check(!closed)
            require(options.language == "he")
            val current = line ?: open().also { line = it }
            try {
                check(audio.size >= consumed)
                var text = ""
                while (consumed < audio.size) {
                    val end = minOf(consumed + 1600, audio.size)
                    text = current.accept(audio.copyOfRange(consumed, end), false)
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
