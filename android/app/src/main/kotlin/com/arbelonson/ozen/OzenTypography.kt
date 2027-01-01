package com.arbelonson.ozen

import androidx.compose.material3.Typography
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.sp

object OzenTypography {
    fun of(base: Typography): Typography = base.copy(
        bodyLarge = base.bodyLarge.copy(fontSize = 17.sp),
        bodyMedium = base.bodyMedium.copy(fontSize = 17.sp, lineHeight = 24.sp),
        bodySmall = base.bodySmall.readable(),
        labelLarge = base.labelLarge.copy(fontSize = 17.sp, lineHeight = 22.sp),
        labelSmall = base.labelSmall.readable(),
        labelMedium = base.labelMedium.readable(),
    )

    private fun TextStyle.readable(): TextStyle = copy(
        fontSize = if (fontSize.isSp && fontSize < 14.sp) 14.sp else fontSize,
        lineHeight = if (lineHeight.isSp && lineHeight < 20.sp) 20.sp else lineHeight,
    )
}
