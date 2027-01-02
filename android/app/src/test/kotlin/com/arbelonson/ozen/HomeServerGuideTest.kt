package com.arbelonson.ozen

import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.UILanguage
import kotlin.test.Test
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class HomeServerGuideTest {
    @Test
    fun `the guide puts scanning and checking the computer before manual entry`() = Localization.withLanguage(UILanguage.English) {
        val (heading, body) = HomeServerGuide.steps[3]
        assertTrue(heading.startsWith("Scan the QR code"), heading)
        val scan = body.indexOf("camera or QR scanner")
        val check = body.indexOf("connect only if the name or address matches")
        val typing = body.indexOf("The address and pairing code are below the square")
        assertTrue(scan >= 0 && check > scan && typing > check, body)
        assertTrue("Ozen - pair a phone" in body, body)
        assertFalse("without encryption" in body, "Ozen asks before it connects without encryption: $body")
    }

    @Test
    fun `the Hebrew guide offers the camera and no longer says that a typed address is never encrypted`() = Localization.withLanguage(UILanguage.Hebrew) {
        val (heading, body) = HomeServerGuide.steps[3]
        assertTrue("לסרוק" in heading, heading)
        assertTrue("המצלמה" in body && "בלי הצפנה" !in body, body)
    }

    @Test
    fun `the setup step says its questions are in English and what to answer, as on the iPhone`() = Localization.withLanguage(UILanguage.English) {
        val setup = HomeServerGuide.steps[2].second
        assertTrue(setup.startsWith("It first checks that the graphics card is good enough"), setup)
        assertTrue(setup.endsWith(" Its questions are in English: at home, answer “Yes” to each. To the last one, “No” is fine too: running the setup again later adds it."), setup)
    }

    @Test
    fun `in French the answer to give is named in French and in the setup's English`() = Localization.withLanguage(UILanguage.French) {
        val setup = HomeServerGuide.steps[2].second
        assertTrue(setup.endsWith("répondez «\u00A0Oui\u00A0» (Yes) à chacune. À la dernière, «\u00A0Non\u00A0» (No) convient aussi\u00A0: relancer l’installation plus tard permet de l’ajouter."), setup)
    }
}
