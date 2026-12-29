package com.arbelonson.ozen

import com.arbelonson.ozen.core.AppSettings
import com.arbelonson.ozen.core.PhoneModel
import com.arbelonson.ozen.core.PhoneModelCatalog
import com.arbelonson.ozen.core.TranscriptionEngineKind
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.whisper.MarkerStore
import com.arbelonson.ozen.whisper.ModelLoadMarker
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class LoadCrashLaunchTest {
    private class MemoryStore(var value: String? = null) : MarkerStore {
        override fun read() = value

        override fun write(value: String) {
            this.value = value
        }

        override fun clear() {
            value = null
        }
    }

    private val ivrit = PhoneModelCatalog.byFile("ggml-ivrit-large-v3-turbo.bin")!!
    private val small = PhoneModelCatalog.byFile("ggml-small-q5_1.bin")!!

    private fun launch(mark: String?, store: MemoryStore = MemoryStore(mark)) =
        LoadCrashLaunch.from(ModelLoadMarker(store), ivrit, UILanguage.Hebrew, 2_000_000_000L)

    @Test
    fun `a mark for the current model offers a lighter one and holds back the automatic start`() {
        val launch = launch("loading ${ivrit.file}")
        assertEquals(LoadCrashLaunch.Card(ivrit, PhoneModelCatalog.byFile(PhoneModelCatalog.OZEN_HEBREW_FILE)), launch.showing.value)
        assertFalse(launch.mayStartCaptions())
    }

    @Test
    fun `a backup crash allows remote captions without clearing the local warning`() {
        val launch = launch("loading ${ivrit.file}")
        assertTrue(launch.mayStartCaptions(TranscriptionEngineKind.HomeServer))
        assertTrue(launch.mayStartCaptions(TranscriptionEngineKind.Cloud))
        assertEquals(ivrit, launch.showing.value?.crashed)
        assertFalse(launch.mayStartCaptions(TranscriptionEngineKind.WhisperKit))
        assertFalse(launch.mayStartCaptions(TranscriptionEngineKind.AppleSpeech))
    }

    @Test
    fun `a mark for another file or no mark starts the captions as before`() {
        assertTrue(launch("loading ${small.file}").mayStartCaptions())
        assertNull(launch("loading ${small.file}").showing.value)
        assertTrue(launch(null).mayStartCaptions())
    }

    @Test
    fun `the mark is read once and cleared whatever it said`() {
        val store = MemoryStore("loading ${small.file}")
        launch(null, store)
        assertNull(store.value)
    }

    @Test
    fun `either choice hides the card and lets captions start`() {
        val launch = launch("loading ${ivrit.file}")
        launch.dismiss()
        assertNull(launch.showing.value)
        assertTrue(launch.mayStartCaptions())
    }

    private val base = PhoneModelCatalog.byFile("ggml-base-q5_1.bin")!!

    private fun remote(store: MemoryStore, model: PhoneModel = small, engine: TranscriptionEngineKind = TranscriptionEngineKind.HomeServer) =
        LoadCrashLaunch.from(ModelLoadMarker(store), model, UILanguage.English, null, engine = engine)

    @Test
    fun `a second remote launch still guards the backup until explicit retry`() {
        val store = MemoryStore("loading ${small.file}")
        val first = remote(store)
        assertTrue(first.mayStartCaptions(TranscriptionEngineKind.HomeServer))
        assertFalse(first.backupAllowed(small.file))
        assertTrue(first.backupAllowed(base.file))
        val next = remote(store, engine = TranscriptionEngineKind.Cloud)
        assertTrue(next.mayStartCaptions(TranscriptionEngineKind.Cloud))
        assertFalse(next.backupAllowed(small.file))
        assertEquals("loading ${small.file}", store.value)
        next.dismiss()
        assertTrue(next.backupAllowed(small.file))
        assertNull(store.value)
        assertNull(remote(store).showing.value)
    }

    @Test
    fun `a stale backup mark is discarded when a different model is chosen`() {
        val store = MemoryStore("loading ${small.file}")
        assertNull(remote(store, base).showing.value)
        assertNull(store.value)
        assertNull(remote(store).showing.value)
    }

    @Test
    fun `an old card cannot replace the newly selected backup or hide a local starter crash`() {
        val turbo = requireNotNull(PhoneModelCatalog.byFile(PhoneModelCatalog.GENERAL_FILE))
        val chosen = AppSettings.default.apply {
            engine = TranscriptionEngineKind.HomeServer
            spokenLanguage = UILanguage.English
            phoneModelFile = turbo.file
        }
        val card = LoadCrashLaunch.Card(turbo, small)
        assertEquals(small, card.forSelection(chosen)?.lighter)
        chosen.phoneModelFile = base.file
        assertNull(card.forSelection(chosen))
        chosen.phoneModelFile = small.file
        val starter = LoadCrashLaunch.Card(base, null)
        assertNull(starter.forSelection(chosen))
        chosen.engine = TranscriptionEngineKind.WhisperKit
        assertEquals(starter, starter.forSelection(chosen))
    }

    @Test
    fun `dismissing an old backup warning cannot remove a newer load marker`() {
        val store = MemoryStore("loading ${small.file}")
        val marker = ModelLoadMarker(store)
        val launch = LoadCrashLaunch.from(marker, small, UILanguage.English, null, engine = TranscriptionEngineKind.Cloud)
        marker.begin(base.file)
        launch.dismiss()
        assertEquals("loading ${base.file}", store.value)
    }

    @Test
    fun `a mark for Base, which has no lighter model, still holds back the automatic start`() {
        val launch = LoadCrashLaunch.from(ModelLoadMarker(MemoryStore("loading ${base.file}")), base, UILanguage.English, 2_000_000_000L)
        assertFalse(launch.mayStartCaptions())
        assertEquals(LoadCrashLaunch.Card(base, null), launch.showing.value)
    }

    @Test
    fun `a mark for the starter model that captions while the chosen one downloads is a crash too, with nothing lighter to offer`() {
        fun launch(starter: PhoneModel?) = LoadCrashLaunch.from(ModelLoadMarker(MemoryStore("loading ${base.file}")), small, UILanguage.English, null, starter)
        assertEquals(LoadCrashLaunch.Card(base, null), launch(base).showing.value)
        assertFalse(launch(base).mayStartCaptions())
        assertTrue(launch(null).mayStartCaptions())
    }
}
