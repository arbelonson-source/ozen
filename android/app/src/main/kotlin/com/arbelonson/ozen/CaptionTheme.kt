package com.arbelonson.ozen

import android.app.UiModeManager
import android.content.Context
import android.os.Build
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.compositeOver
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.compose.LifecycleResumeEffect
import com.arbelonson.ozen.core.CaptionColours
import com.arbelonson.ozen.core.DisplayPreferences.Theme
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.LocalOzenHighContrast

data class CaptionTheme(
    val background: Color,
    val text: Color,
    val pendingText: Color,
    val numberText: Color,
    val chrome: Color,
    val isLight: Boolean,
    val boxesNumbers: Boolean = false,
    val keyword: CaptionColours.Keyword? = null,
) {
    internal fun controlColors(theme: Theme, base: ColorScheme, highContrast: Boolean): ColorScheme {
        if (highContrast || (theme != Theme.Paper && theme != Theme.Ocean)) return base
        val actionInk = if (theme == Theme.Paper) Color.White else background
        return base.copy(
            primary = numberText,
            onPrimary = actionInk,
            tertiary = if (theme == Theme.Paper) chrome else base.tertiary,
            onTertiary = actionInk,
            surfaceContainer = numberText.copy(alpha = 0.10f).compositeOver(background),
            surfaceContainerHigh = numberText.copy(alpha = 0.14f).compositeOver(background),
            onSurface = chrome,
            onSurfaceVariant = pendingText.compositeOver(background),
            outlineVariant = chrome.copy(alpha = 0.28f).compositeOver(background),
        )
    }

    companion object {
        fun of(theme: Theme, systemDark: Boolean, moreContrast: Boolean = false): CaptionTheme =
            chosen(theme, systemDark).let { if (moreContrast) it.copy(pendingText = it.text) else it }

        private fun chosen(theme: Theme, systemDark: Boolean): CaptionTheme = when (theme) {
            Theme.MatchPhone -> chosen(if (systemDark) Theme.Dark else Theme.Light, systemDark)
            else -> CaptionColours.look(theme).let { look ->
                CaptionTheme(
                    background = look.background.colour(),
                    text = look.text.colour(),
                    pendingText = look.pendingText.colour().copy(alpha = look.pendingAlpha.toFloat()),
                    numberText = look.numberText.colour(),
                    chrome = look.chrome.colour(),
                    isLight = look.isLight,
                    keyword = look.keyword,
                    boxesNumbers = theme == Theme.HighContrast,
                )
            }
        }

        fun name(theme: Theme): String = when (theme) {
            Theme.Dark -> tr("לבן על שחור", "White on black")
            Theme.HighContrast -> tr("צהוב על שחור", "Yellow on black")
            Theme.Light -> tr("שחור על לבן", "Black on white")
            Theme.MatchPhone -> tr("כמו בטלפון (בהיר או כהה)", "Match the phone (light or dark)")
            Theme.Ocean -> tr("אוקיינוס", "Ocean")
            Theme.Paper -> tr("נייר", "Paper")
        }
    }
}

@Composable
internal fun CaptionControlTheme(theme: Theme, look: CaptionTheme, content: @Composable () -> Unit) {
    val base = MaterialTheme.colorScheme
    val highContrast = LocalOzenHighContrast.current
    val colors = remember(theme, look, base, highContrast) { look.controlColors(theme, base, highContrast) }
    if (colors === base) content() else MaterialTheme(colorScheme = colors, content = content)
}

@Composable
fun phoneAsksForMoreContrast(): Boolean {
    val context = LocalContext.current
    var asks by remember { mutableStateOf(asksForMoreContrast(context)) }
    LifecycleResumeEffect(Unit) {
        asks = asksForMoreContrast(context)
        onPauseOrDispose {}
    }
    return asks
}

private fun asksForMoreContrast(context: Context): Boolean =
    Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE && context.getSystemService(UiModeManager::class.java).contrast > 0f
