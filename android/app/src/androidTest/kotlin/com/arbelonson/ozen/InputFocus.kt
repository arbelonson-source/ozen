package com.arbelonson.ozen

import android.app.UiAutomation
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import android.view.Window
import androidx.compose.ui.test.junit4.ComposeTestRule
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat

internal fun UiAutomation.inputWindow(): String =
    ParcelFileDescriptor.AutoCloseInputStream(executeShellCommand("dumpsys input")).bufferedReader().use { reader ->
        reader.readText().substringBefore("Input Dispatcher State at time of last ANR:")
            .substringAfter("FocusedWindows:", "").trimStart().substringBefore('\n')
    }

internal fun hideKeyboardAndWait(compose: ComposeTestRule, window: Window) {
    val hide = { WindowCompat.getInsetsController(window, window.decorView).hide(WindowInsetsCompat.Type.ime()) }
    compose.runOnUiThread { hide() }
    var awaySince: Long? = null
    compose.waitUntil(10_000) {
        val up = compose.runOnUiThread {
            val shown = (ViewCompat.getRootWindowInsets(window.decorView)?.getInsets(WindowInsetsCompat.Type.ime())?.bottom ?: 0) > 0
            if (shown) hide()
            shown
        }
        val now = SystemClock.uptimeMillis()
        if (up) awaySince = null else if (awaySince == null) awaySince = now
        awaySince?.let { now - it >= 1_000 } == true
    }
    compose.waitForIdle()
}
