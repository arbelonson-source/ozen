package com.arbelonson.ozen

import com.arbelonson.ozen.core.PhoneModelCatalog
import com.arbelonson.ozen.core.ProblemAudioStore
import java.io.File
import java.nio.file.Files
import java.nio.file.attribute.PosixFilePermissions
import java.time.Instant
import java.util.UUID
import javax.xml.parsers.DocumentBuilderFactory
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNotNull
import kotlin.test.assertTrue
import org.w3c.dom.Document
import org.w3c.dom.Element

class BackupRulesTest {
    private val perPhoneMarkers = listOf("ozen-model-load.xml", "ozen-listening.xml", "ozen-away-sound.xml", "ozen-sounds-only.xml", "ozen-caption-source.xml", "ozen-hand-pause.xml", "ozen-home-connection.xml", "closedNotificationNotes.xml")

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
    fun `a conversation's marked sound lies inside the folder left behind, for the app alone to read`() {
        val root = Files.createTempDirectory("ozen-marked-sound").toFile()
        try {
            val store = ProblemAudioStore(File(root, CaptionSession.PROBLEM_AUDIO_FOLDER))
            val clip = assertNotNull(store.save(floatArrayOf(0.1f), 16_000, Instant.now(), UUID.randomUUID()))
            assertEquals(3, clip.relativeTo(root).path.split(File.separator).size)
            assertTrue(clip.relativeTo(root).path.startsWith("${CaptionSession.PROBLEM_AUDIO_FOLDER}/"))
            assertEquals("rw-------", PosixFilePermissions.toString(Files.getPosixFilePermissions(clip.toPath())))
        } finally {
            root.deleteRecursively()
        }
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

    private val forwardingPath = "src/main/kotlin/com/arbelonson/ozen/PreferencesOpening.kt"

    private val forwardingCall = Regex("""\bcontext\s*\.\s*getSharedPreferences\s*\(\s*name\s*,\s*Context\.MODE_PRIVATE\s*\)""")
    private val opening = Regex("""\bget(?:Shared|DefaultShared)?Preferences\b|\bPreferencesOpening\b\s*(?:(?:\.|::)\s*(\w+)\b|as\b)""")
    private val openingAlias = Regex("""\btypealias\s+\w+\s*=\s*(?:\w+\s*\.\s*)*PreferencesOpening\b""")
    private val directName = Regex("""\s*\(\s*([^,()]+),""")
    private val deferredName = Regex("""\s*\(\s*(?:context\s*=\s*)?[\w.]+\s*,\s*(?:name\s*=\s*)?([^,()]+),""")
    private val alreadyOpen = Regex("""\s*\(\s*preferences\s*\)""")
    private val literal = Regex(""""([A-Za-z0-9_.-]+)"""")
    private val constant = Regex("""(?m)\bconst\s+val\s+(\w+)\s*(?::\s*String)?\s*=\s*${literal.pattern}[ \t]*$""")

    private fun preferenceFiles(source: String, path: String): Set<String> {
        if ("Preferences" !in source) return emptySet()
        check(!openingAlias.containsMatchIn(source)) { "Review preference alias in $path" }
        val code = if (path == forwardingPath) {
            check(forwardingCall.findAll(source).count() == 1) { "Review preference forwarding in $path" }
            source.replaceFirst(forwardingCall, "")
        } else source
        val names = constant.findAll(code).groupBy({ it.groupValues[1] }, { it.groupValues[2] })
        val files = mutableSetOf<String>()
        for (call in opening.findAll(code)) {
            val start = call.range.last + 1
            val pattern = when {
                call.value == "getSharedPreferences" -> directName
                call.groupValues[1] == "aside" -> deferredName
                call.groupValues[1] == "opened" && alreadyOpen.matchesAt(code, start) -> continue
                else -> error("Review ${call.value} in $path")
            }
            val argument = pattern.matchAt(code, start)?.groupValues?.get(1)?.trim()
                ?: error("Cannot identify the preferences argument of ${call.value} in $path")
            val name = literal.matchEntire(argument)?.groupValues?.get(1) ?: names[argument]?.singleOrNull()
                ?: error("Cannot resolve preferences name $argument in $path")
            files.add("$name.xml")
        }
        return files
    }

    @Test
    fun directAndDeferredPreferencesResolveNamesInTheirOwnFile() {
        val source = """
            private const val DIRECT = "direct"
            context.getSharedPreferences(DIRECT, Context.MODE_PRIVATE)
            PreferencesOpening.aside(context, "literal", KEY)
            PreferencesOpening.aside(
                context, name = NAME, key = KEY,
            )
            private const val NAME: String = "indirect"
        """.trimIndent()
        val expected = setOf("direct.xml", "literal.xml", "indirect.xml")
        assertEquals(expected, preferenceFiles(source, "Example.kt"))
    }

    @Test
    fun unrecognizedPreferenceCallsRequireReview() {
        for (source in listOf(
            """context.getSharedPreferences(fileName(), Context.MODE_PRIVATE)""",
            """PreferencesOpening.aside(context, MISSING, KEY)""",
            """PreferencesOpening.aside(context, "part-" + suffix, KEY)""",
            """PreferencesOpening.other(context, "unreviewed", KEY)""",
            "val read = context::getSharedPreferences",
            "import com.arbelonson.ozen.PreferencesOpening as Store",
            "typealias Store = PreferencesOpening\nStore.aside(context, \"ozen-new\", KEY)",
            "private typealias Store = com.arbelonson.ozen.PreferencesOpening",
        )) {
            val failure = assertFailsWith<IllegalStateException>(source) { preferenceFiles(source, "NewStore.kt") }
            assertTrue("NewStore.kt" in failure.message.orEmpty())
        }
    }

    @Test
    fun onlyOneCallMayForwardTheNameInsideTheHelper() {
        val extra = "context.getSharedPreferences(name, Context.MODE_PRIVATE)"
        assertFailsWith<IllegalStateException> {
            preferenceFiles(File(forwardingPath).readText() + "\n" + extra, forwardingPath)
        }
    }

    @Test
    fun `every preferences file the app writes is either left behind on a move or deliberately kept`() {
        val used = File("src/main").walkTopDown().filter { it.extension == "kt" || it.extension == "java" }
            .flatMap { preferenceFiles(it.readText(), it.invariantSeparatorsPath) }.toSet()
        assertTrue(used.isNotEmpty())
        assertEquals(perPhoneMarkers.toSet() + keptOnTransfer, used)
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
