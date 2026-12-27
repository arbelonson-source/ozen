package com.arbelonson.ozen

import com.arbelonson.ozen.core.UILanguage
import java.io.File
import javax.xml.parsers.DocumentBuilderFactory
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import org.w3c.dom.Element

class LocalesConfigTest {
    private fun parse(path: String) = DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(File(path))

    @Test
    fun `the phone's per-app language list holds exactly the app's languages`() {
        val file = File("src/main/res/xml/locales_config.xml")
        assertTrue(file.isFile, "no locales_config.xml: the phone's per-app language list would not show Ozen's languages")
        val nodes = parse(file.path).getElementsByTagName("locale")
        val tags = (0 until nodes.length).map { (nodes.item(it) as Element).getAttribute("android:name") }
        assertEquals(UILanguage.entries.map { it.localeTag }, tags)
    }

    @Test
    fun `the manifest points the phone at that list`() {
        val application = parse("src/main/AndroidManifest.xml").getElementsByTagName("application").item(0) as Element
        assertEquals("@xml/locales_config", application.getAttribute("android:localeConfig"))
    }
}
