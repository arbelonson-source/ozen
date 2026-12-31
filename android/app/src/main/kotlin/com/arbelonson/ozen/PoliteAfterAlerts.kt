package com.arbelonson.ozen

import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner

@Composable
internal fun Modifier.politeAfterAlerts(
    said: String,
    mergeDescendants: Boolean = false,
    announce: Boolean = true,
    announcementKey: Any = said,
): Modifier {
    val context = LocalContext.current
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val latest by rememberUpdatedState(said)
    val held = remember(announcementKey) { announce && AnnouncementHold.remaining() > 0 }
    LaunchedEffect(announcementKey, lifecycle) {
        if (held) AnnouncementHold.waitOut {
            // A stopped screen can retain a stale banner while its state collection is paused.
            if (lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) ScreenReader.saidText(context, latest) else null
        }
    }
    return semantics(mergeDescendants) { if (announce && !held) liveRegion = LiveRegionMode.Polite }
}

internal fun noticeSpeech(title: String, detail: String): String =
    listOf(title, detail).filter { it.isNotEmpty() }.joinToString(". ")
