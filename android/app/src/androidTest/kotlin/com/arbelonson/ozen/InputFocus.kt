package com.arbelonson.ozen

import android.app.UiAutomation
import android.os.ParcelFileDescriptor

internal fun UiAutomation.inputWindow(): String =
    ParcelFileDescriptor.AutoCloseInputStream(executeShellCommand("dumpsys input")).bufferedReader().use { reader ->
        reader.readText().substringBefore("Input Dispatcher State at time of last ANR:")
            .substringAfter("FocusedWindows:", "").trimStart().substringBefore('\n')
    }
