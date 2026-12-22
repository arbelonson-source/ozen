package com.arbelonson.ozen.core

import java.io.File
import java.net.URI
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue

class PairingLinkSharedCasesTest {
    private fun cases(): List<Map<String, String>> {
        val text = File(System.getProperty("ozen.fixtures"), "logic/pairing-links.json").readText(Charsets.UTF_8)
        return Json.parseToJsonElement(text).jsonObject.getValue("cases").jsonArray.map { item ->
            item.jsonObject.mapValues { it.value.jsonPrimitive.content }
        }
    }

    @Test
    fun `a link pairs only with an encrypted address, pinned on the home network, the same on this platform`() {
        val cases = cases()
        assertEquals(23, cases.size)
        for (item in cases) {
            val link = URI(item.getValue("link"))
            val pairing = HomeServerPairing.from(link)
            val refused = HomeServerPairing.isRefusedLink(link)
            assertTrue(HomeServerPairing.isPairingLink(link), "$link")
            when (item["result"]) {
                "pairs" -> {
                    assertEquals(item["address"], pairing?.address, "$link")
                    assertEquals(item["pin"], pairing?.pin, "$link")
                    assertFalse(refused, "$link")
                    item["confirmation"]?.let { assertEquals(it, pairing?.confirmationText(UILanguage.English), "$link") }
                }
                "refused" -> {
                    assertNull(pairing, "$link")
                    assertTrue(refused, "$link")
                }
                else -> {
                    assertNull(pairing, "$link")
                    assertFalse(refused, "$link")
                }
            }
        }
    }

    @Test
    fun `a link the phone turns down says why in every language it shows`() {
        for (language in listOf(UILanguage.English, UILanguage.Hebrew)) {
            assertTrue(HomeServerPairing.refusedLinkTitle(language).isNotEmpty())
            assertNotEquals(HomeServerPairing.refusedLinkTitle(language), HomeServerPairing.refusedLinkText(language))
        }
        assertEquals("Ozen didn’t use this link", HomeServerPairing.refusedLinkTitle(UILanguage.English))
    }
}
