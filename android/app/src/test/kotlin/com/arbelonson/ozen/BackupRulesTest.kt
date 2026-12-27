package com.arbelonson.ozen

import com.arbelonson.ozen.core.PhoneModelCatalog
import java.io.File
import javax.xml.parsers.DocumentBuilderFactory
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import org.w3c.dom.Document
import org.w3c.dom.Element

class BackupRulesTest {
    private val perPhoneMarkers = listOf("ozen-model-load.xml", "ozen-listening.xml", "ozen-away-sound.xml", "ozen-sounds-only.xml", "ozen-hand-pause.xml")

    private val keptOnTransfer = emptySet<String>()

    private fun parse(path: String): Document = DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(File(path))

    @Test
    fun `a move to a new phone leaves the marked problems' sound and the journal behind, and nothing goes to a cloud backup`() {
        val application = parse("src/main/AndroidManifest.xml").getElementsByTagName("application").item(0) as Element
        assertEquals("false", application.getAttribute("android:allowBackup"))
        assertEquals("@xml/data_extraction_rules", application.getAttribute("android:dataExtractionRules"))

        val rules = File("src/main/res/xml/data_extraction_rules.xml")
        assertTrue(rules.isFile, "no rules for a move to a new phone")
        val transfer = parse(rules.path).getElementsByTagName("device-transfer").item(0) as Element
        val excludes = transfer.getElementsByTagName("exclude")
        val left = (0 until excludes.length).map { excludes.item(it) as Element }.map { it.getAttribute("domain") to it.getAttribute("path") }.toSet()
        val models = PhoneModelCatalog.all.map { it.file }.flatMap { listOf(it, "$it.part") }.map { "file" to it }.toSet()
        assertEquals(setOf("file" to "${CaptionSession.PROBLEM_AUDIO_FOLDER}/", "file" to CaptionSession.JOURNAL_FILE) + models + perPhoneMarkers.map { "sharedpref" to it }, left)
    }

    @Test
    fun `a move to a new phone leaves each per-phone marker behind in every rules section`() {
        val rules = parse("src/main/res/xml/data_extraction_rules.xml").documentElement
        val sections = (0 until rules.childNodes.length).map { rules.childNodes.item(it) }.filterIsInstance<Element>()
        assertTrue(sections.any { it.tagName == "device-transfer" })
        for (section in sections) {
            val excludes = section.getElementsByTagName("exclude")
            val left = (0 until excludes.length).map { excludes.item(it) as Element }.filter { it.getAttribute("domain") == "sharedpref" }.map { it.getAttribute("path") }.toSet()
            for (marker in perPhoneMarkers) assertTrue(marker in left, "$marker would be copied by ${section.tagName}")
        }
    }

    @Test
    fun `every preferences file the app writes is either left behind on a move or deliberately kept`() {
        val named = Regex("""getSharedPreferences\(\s*"([^"]+)"""")
        val used = File("src/main/kotlin").walkTopDown().filter { it.extension == "kt" }
            .flatMap { named.findAll(it.readText()).map { match -> "${match.groupValues[1]}.xml" } }.toSet()
        assertTrue(used.isNotEmpty())
        val transfer = parse("src/main/res/xml/data_extraction_rules.xml").getElementsByTagName("device-transfer").item(0) as Element
        val excludes = transfer.getElementsByTagName("exclude")
        val left = (0 until excludes.length).map { excludes.item(it) as Element }.filter { it.getAttribute("domain") == "sharedpref" }.map { it.getAttribute("path") }.toSet()
        for (file in used) assertTrue(file in left || file in keptOnTransfer, "$file would be copied to the new phone and is not on the kept list")
    }

    @Test
    fun `a move to a new phone leaves every speech model file behind and keeps settings and history`() {
        val transfer = parse("src/main/res/xml/data_extraction_rules.xml").getElementsByTagName("device-transfer").item(0) as Element
        val excludes = transfer.getElementsByTagName("exclude")
        val left = (0 until excludes.length).map { (excludes.item(it) as Element).getAttribute("path") }.toSet()
        assertTrue(PhoneModelCatalog.all.isNotEmpty())
        for (model in PhoneModelCatalog.all) {
            assertTrue(model.file in left, "${model.file} would be copied to the new phone")
            assertTrue("${model.file}.part" in left, "${model.file}.part would be copied to the new phone")
        }
        assertTrue((left - perPhoneMarkers.toSet()).none { it.startsWith("shared_prefs") || it.startsWith("databases") || it.contains("history") || it.contains("settings") })
        assertEquals(0, (transfer.parentNode as Element).getElementsByTagName("include").length)
    }
}
