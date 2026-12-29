package com.arbelonson.ozen

import android.content.ClipboardManager
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue

internal fun assertSensitiveClipboard(label: String) {
    val context = InstrumentationRegistry.getInstrumentation().targetContext
    val description = context.getSystemService(ClipboardManager::class.java).primaryClipDescription
    assertEquals(label, description?.label?.toString())
    assertTrue("Missing sensitive clipboard flag", description?.extras?.getBoolean("android.content.extra.IS_SENSITIVE") == true)
}
