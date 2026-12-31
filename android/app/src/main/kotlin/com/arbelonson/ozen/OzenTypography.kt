package com.arbelonson.ozen

import androidx.compose.material3.Typography
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.sp

object OzenTypography {
    fun of(base: Typography): Typography = base.copy(
        bodyLarge = base.bodyLarge.copy(fontSize = 18.sp, lineHeight = 25.sp),
        titleMedium = base.titleMedium.copy(fontSize = 18.sp, lineHeight = 24.sp),
        bodySmall = base.bodySmall.readable(),
        labelSmall = base.labelSmall.readable(),
        labelMedium = base.labelMedium.readable(),
    )

    private fun TextStyle.readable(): TextStyle = copy(
        fontSize = if (fontSize.isSp && fontSize < 14.sp) 14.sp else fontSize,
        lineHeight = if (lineHeight.isSp && lineHeight < 20.sp) 20.sp else lineHeight,
    )
}
