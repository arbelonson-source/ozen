package com.arbelonson.ozen

import com.arbelonson.ozen.core.KeywordAlert
import com.arbelonson.ozen.core.SettingsStore
import com.arbelonson.ozen.core.SpeakerProfile
import com.arbelonson.ozen.core.WordFix
import java.io.File
import java.nio.file.Files
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals

class SettingsListsEditTest {
    private val folder = Files.createTempDirectory("ozen-lists-edit").toFile()
    private val holder = SettingsHolder(SettingsStore(File(folder, "ozen-settings.json")))
    private val lists = SettingsLists(holder)

    @AfterTest
    fun clean() {
        folder.deleteRecursively()
    }

    @Test
    fun `two word edits made before the screen redraws are both kept`() {
        holder.change { it.vocabulary = listOf("Dana") }
        lists.changeWords { listOf("Noa") + it }
        lists.changeWords { it + "Lior" }

        assertEquals(listOf("Noa", "Dana", "Lior"), holder.current.value.vocabulary)
    }

    @Test
    fun `two word fix edits made before the screen redraws are both kept`() {
        lists.changeWordFixes { it + WordFix("dona", "Dana") }
        lists.changeWordFixes { it + WordFix("nome", "Noam") }

        assertEquals(setOf(WordFix("dona", "Dana"), WordFix("nome", "Noam")), holder.current.value.wordFixes.toSet())
    }

    @Test
    fun `two important word edits made before the screen redraws are both kept`() {
        val before = holder.current.value.keywordAlerts.map { it.phrase }.toSet()
        lists.changeAlerts { it + KeywordAlert(phrase = "Dana") }
        lists.changeAlerts { it + KeywordAlert(phrase = "Noa") }

        assertEquals(before + setOf("Dana", "Noa"), holder.current.value.keywordAlerts.map { it.phrase }.toSet())
    }

    @Test
    fun `renaming a saved person writes the new profile name and the new vocabulary term in one saved snapshot`() {
        val seen = mutableListOf<Pair<List<String>, List<String>>>()
        val stored = SettingsStore(File(folder, "ozen-settings-rename.json"))
        val watched = SettingsHolder(stored, writer = { it.run() }, save = { saved ->
            seen.add(saved.speakerProfiles.map { it.name } to saved.vocabulary)
            saved
        })
        watched.change { it.speakerProfiles = listOf(SpeakerProfile(name = "Dani", embedding = FloatArray(4))); it.vocabulary = listOf("Dani", "Noa") }
        seen.clear()
        SettingsLists(watched).renamePerson("Dani", "Dana")

        assertEquals(listOf("Dana"), watched.current.value.speakerProfiles.map { it.name })
        assertEquals(listOf("Dana", "Noa"), watched.current.value.vocabulary)
        assertEquals(listOf(listOf("Dana") to listOf("Dana", "Noa")), seen)
    }
}
