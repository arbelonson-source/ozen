package com.arbelonson.ozen

import androidx.compose.material3.Typography
import androidx.compose.ui.unit.sp
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class OzenTypographyTest {
    @Test
    fun smallBodyTextIsAtLeastFourteen() {
        val small = OzenTypography.of(Typography()).bodySmall
        assertTrue(small.fontSize >= 14.sp, "bodySmall is ${small.fontSize}")
        assertTrue(small.lineHeight >= 20.sp, "line height is ${small.lineHeight}")
    }

    @Test
    fun timestampsCountsAndSliderLabelsAreAsReadableAsFootnotes() {
        val type = OzenTypography.of(Typography())
        for (label in listOf(type.labelSmall, type.labelMedium)) {
            assertTrue(label.fontSize >= type.bodySmall.fontSize, "label is ${label.fontSize}")
            assertTrue(label.lineHeight >= type.bodySmall.lineHeight, "line height is ${label.lineHeight}")
        }
    }

    @Test
    fun largerInheritedStylesKeepTheirSizeAndSpacing() {
        val base = Typography()
        val larger = base.copy(bodySmall = base.bodyLarge, labelSmall = base.titleMedium, labelMedium = base.titleLarge)
        val type = OzenTypography.of(larger)
        assertEquals(larger.bodySmall, type.bodySmall)
        assertEquals(larger.labelSmall, type.labelSmall)
        assertEquals(larger.labelMedium, type.labelMedium)
    }

    @Test
    fun largerReadingStylesKeepOtherAttributes() {
        val base = Typography()
        val type = OzenTypography.of(base)
        assertEquals(base.bodyLarge.copy(fontSize = 18.sp, lineHeight = 25.sp), type.bodyLarge)
        assertEquals(base.titleMedium.copy(fontSize = 18.sp, lineHeight = 24.sp), type.titleMedium)
        assertEquals(base.copy(
            bodyLarge = type.bodyLarge,
            titleMedium = type.titleMedium,
            bodySmall = type.bodySmall,
            labelSmall = type.labelSmall,
            labelMedium = type.labelMedium,
        ), type)
    }
}
