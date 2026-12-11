package com.arbelonson.ozen

import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics

@Composable
internal fun Modifier.politeAfterAlerts(said: String, mergeDescendants: Boolean = false): Modifier {
    val context = LocalContext.current
    val held = remember(said) { AnnouncementHold.remaining() > 0 }
    LaunchedEffect(said) {
        if (held) AnnouncementHold.waitOut { ScreenReader.saidText(context, said) }
    }
    return semantics(mergeDescendants) { if (!held) liveRegion = LiveRegionMode.Polite }
}

internal fun noticeSpeech(title: String, detail: String): String =
    listOf(title, detail).filter { it.isNotEmpty() }.joinToString(". ")
