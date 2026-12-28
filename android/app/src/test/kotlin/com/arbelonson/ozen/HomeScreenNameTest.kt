package com.arbelonson.ozen

import java.io.File
import javax.xml.parsers.DocumentBuilderFactory
import kotlin.test.Test
import kotlin.test.assertEquals
import org.w3c.dom.Element

class HomeScreenNameTest {
    private fun parse(path: String) = DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(File(path))

    private fun elements(path: String, tag: String): List<Element> {
        val nodes = parse(path).getElementsByTagName(tag)
        return (0 until nodes.length).map { nodes.item(it) as Element }
    }

    private fun appName(folder: String): String? {
        val file = File("src/main/res/$folder/strings.xml")
        if (!file.isFile) return null
        return elements(file.path, "string").firstOrNull { it.getAttribute("name") == "app_name" }?.textContent
    }

    @Test
    fun `the home screen and the quick settings tile take the name from the app's strings`() {
        val application = elements("src/main/AndroidManifest.xml", "application").single()
        val tile = elements("src/main/AndroidManifest.xml", "service").single { it.getAttribute("android:name") == ".CaptionsTileService" }
        assertEquals("@string/app_name", application.getAttribute("android:label"))
        assertEquals("@string/app_name", tile.getAttribute("android:label"))
    }

    @Test
    fun `a phone set to Hebrew shows the name the app calls itself in Hebrew`() {
        assertEquals("Ozen", appName("values"))
        assertEquals("אוזן", appName("values-iw"))
    }
}
