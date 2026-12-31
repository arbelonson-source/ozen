package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlinx.coroutines.test.runTest

class NobodySpokeTest {
    @Test
    fun `a room that sends sound without speech counts as silent after five seconds, and speech ends that at once`() = runTest {
        var time = 100.0
        val (pipeline, audio) = makePipeline(now = { time })
        assertFalse(pipeline.nobodySpoke(5.0, since = 0.0), "captions aren't running")
        pipeline.start(AppSettings.default)
        assertFalse(pipeline.nobodySpoke(5.0, since = 100.0))
        time = 104.0
        audio.push(FloatArray(1_600))
        assertTrue(eventually { pipeline.stats.audioChunksReceived == 1 })
        assertFalse(pipeline.nobodySpoke(5.0, since = 100.0))
        time = 105.0
        assertTrue(pipeline.nobodySpoke(5.0, since = 100.0), "quiet sound is not speech")
        assertFalse(pipeline.nobodySpoke(5.0, since = 101.0), "counted from the start of the call")

        val before = pipeline.stats.speechChunks
        repeat(8) { audio.push(FloatArray(1_600) { if (it % 2 == 0) 0.2f else -0.2f }) }
        assertTrue(eventually { pipeline.stats.speechChunks > before })
        assertFalse(pipeline.nobodySpoke(5.0, since = 100.0))
        time = 110.0
        assertTrue(eventually { pipeline.nobodySpoke(5.0, since = 100.0) })
    }
}
