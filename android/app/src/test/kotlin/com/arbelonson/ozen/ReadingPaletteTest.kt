package com.arbelonson.ozen

import androidx.compose.ui.graphics.Color
import com.arbelonson.ozen.ui.OzenColors
import kotlin.test.Test
import kotlin.test.assertEquals

class ReadingPaletteTest {
    @Test
    fun sheetsUseOneAccentAndNeutralCards() {
        for (dark in listOf(false, true)) {
            val scheme = OzenColors.scheme(dark)
            assertEquals(if (dark) Color(0xFF55D6C6) else Color(0xFF00746C), scheme.primary)
            assertEquals(scheme.primary, scheme.secondary)
            assertEquals(scheme.primary, scheme.tertiary)
            assertEquals(if (dark) Color(0xFF202328) else Color.White, scheme.surfaceContainer)
            assertEquals(if (dark) Color(0xFF0C0E11) else Color(0xFFECEEF0), scheme.surface)
        }
    }
}
