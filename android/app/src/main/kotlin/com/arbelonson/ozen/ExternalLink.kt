package com.arbelonson.ozen

import android.content.ActivityNotFoundException
import android.widget.Toast
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.platform.UriHandler
import com.arbelonson.ozen.core.tr

internal fun UriHandler.tryOpenExternal(uri: String): Boolean = try {
    openUri(uri)
    true
} catch (_: IllegalArgumentException) {
    false
} catch (_: ActivityNotFoundException) {
    false
} catch (_: SecurityException) {
    false
}

@Composable
internal fun rememberOpenExternal(): (String) -> Boolean {
    val context = LocalContext.current
    val handler = LocalUriHandler.current
    return remember(context, handler) {
        { uri: String ->
            val opened = handler.tryOpenExternal(uri)
            if (!opened) {
                val message = tr("אי אפשר לפתוח את הקישור במכשיר הזה.", "This device can’t open the link.")
                Toast.makeText(context, message, Toast.LENGTH_SHORT).show()
            }
            opened
        }
    }
}
