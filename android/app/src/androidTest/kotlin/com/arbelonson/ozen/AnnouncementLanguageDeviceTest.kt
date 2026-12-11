package com.arbelonson.ozen

import android.text.Spanned
import android.text.style.LocaleSpan
import android.view.accessibility.AccessibilityEvent
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.intl.Locale
import androidx.compose.ui.text.intl.LocaleList
import androidx.compose.ui.text.withStyle
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class AnnouncementLanguageDeviceTest {
    @Test
    fun theAnnouncementAndroidSendsOutCarriesTheLinesLanguage() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val line = buildAnnotatedString {
            append("Dana: ")
            withStyle(SpanStyle(localeList = LocaleList(Locale("he")))) { append("שלום") }
        }
        val event = instrumentation.uiAutomation.executeAndWaitForEvent(
            { instrumentation.runOnMainSync { ScreenReader.speak(instrumentation.targetContext, line) } },
            { it.eventType == AccessibilityEvent.TYPE_ANNOUNCEMENT && it.text.joinToString("") == "Dana: שלום" },
            10_000,
        )
        val said = event.text.single()
        val spans = (said as? Spanned)?.getSpans(0, said.length, LocaleSpan::class.java).orEmpty()
        assertEquals(
            listOf("שלום" to "he"),
            spans.map { span ->
                val spanned = said as Spanned
                said.substring(spanned.getSpanStart(span), spanned.getSpanEnd(span)) to span.locale?.language?.replace("iw", "he")
            },
        )
    }
}
