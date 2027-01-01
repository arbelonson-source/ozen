package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlinx.coroutines.test.runTest

class StreamingGainTest {
    @Test
    fun aLouderWordNeverChangesGainMidLine() = runTest {
        val heard = mutableListOf<Float>()
        val passes = StreamingPasses {
            object : RecognitionLine {
                override fun accept(audio: FloatArray, finish: Boolean): String {
                    if (!finish) heard.addAll(audio.asList())
                    return "word"
                }

                override fun close() {}
            }
        }
        val audio = FloatArray(32000) { if (it < 16000) 0.025f else 0.04f }
        val final = WhisperPassOptions.final("he")
        for (end in 1600 until audio.size step 1600) {
            passes.run(audio.copyOf(end), WhisperPassOptions.live("he"))
        }
        passes.run(audio, final)
        val streamed = heard.toFloatArray()
        assertEquals(0.5f, streamed.first())
        assertEquals(0.8f, streamed.last(), 0.00001f)
        heard.clear()
        passes.run(audio, final)
        assertContentEquals(streamed, heard.toFloatArray())
        heard.clear()
        passes.run(FloatArray(3000) { 0.3f }, final)
        assertEquals(0.3f, heard.distinct().single())
        passes.close()
    }

}
