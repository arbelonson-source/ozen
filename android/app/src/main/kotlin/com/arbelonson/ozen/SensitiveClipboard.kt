package com.arbelonson.ozen

import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.os.Build
import android.os.PersistableBundle

internal fun Context.copySensitiveText(label: String, text: String) {
    val clip = ClipData.newPlainText(label, text)
    val key = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) ClipDescription.EXTRA_IS_SENSITIVE else "android.content.extra.IS_SENSITIVE"
    clip.description.extras = PersistableBundle().apply { putBoolean(key, true) }
    getSystemService(ClipboardManager::class.java).setPrimaryClip(clip)
}
