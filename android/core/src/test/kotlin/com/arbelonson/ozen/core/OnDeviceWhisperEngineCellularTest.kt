package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlinx.coroutines.runBlocking

class OnDeviceWhisperEngineCellularTest {
    private class Loader : WhisperModelLoader {
        val pushed = mutableListOf<Boolean>()

        override suspend fun load(languageCode: String, cellularDownloadAllowed: Boolean, progress: (EnginePreparationProgress) -> Unit) =
            WhisperLoadedModel(object : WhisperPasses {
                override val specialTokenBegin = 50_000

                override fun tokenize(text: String): List<Int> = emptyList()

                override suspend fun run(audio: FloatArray, options: WhisperPassOptions): List<WhisperSegment> = emptyList()
            })

        override fun setCellularDownloadAllowed(allowed: Boolean) {
            pushed.add(allowed)
        }
    }

    @Test
    fun `a change of the cellular permission reaches the loader, so a download already running sees it`() = runBlocking {
        val loader = Loader()
        val engine = OnDeviceWhisperEngine("fake-model", loader)
        engine.setCellularDownloadAllowed(true)
        engine.setCellularDownloadAllowed(false)
        assertEquals(listOf(true, false), loader.pushed)
    }
}
