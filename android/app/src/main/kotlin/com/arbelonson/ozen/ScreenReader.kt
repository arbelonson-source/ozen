package com.arbelonson.ozen

import android.accessibilityservice.AccessibilityServiceInfo
import android.content.Context
import android.os.Build
import android.text.SpannableString
import android.text.Spanned
import android.text.style.LocaleSpan
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityManager
import androidx.compose.ui.text.AnnotatedString
import com.arbelonson.ozen.core.tr
import java.util.Locale

object ScreenReader {
    var isOn: (Context) -> Boolean = { context ->
        context.getSystemService(AccessibilityManager::class.java)?.isTouchExplorationEnabled == true
    }

    var enabledServiceIds: (Context) -> List<String> = { context ->
        context.getSystemService(AccessibilityManager::class.java)
            ?.getEnabledAccessibilityServiceList(AccessibilityServiceInfo.FEEDBACK_ALL_MASK)
            ?.map { it.id }
            .orEmpty()
    }

    private val pointerServices = listOf("switchaccess", "voiceaccess", "universalswitch")

    fun pointsWithoutTouch(serviceIds: List<String>): Boolean =
        serviceIds.any { id -> pointerServices.any { id.contains(it, ignoreCase = true) } }

    fun said(context: Context, text: String) {
        if (isOn(context)) announce(context, text)
    }

    fun saidText(context: Context, text: String): String? {
        if (!isOn(context)) return null
        announce(context, text)
        return text
    }

    private val saidKeys = java.util.Collections.synchronizedSet(HashSet<String>())

    /**
     * Said the first time this [key] is shown with a screen reader on, so a card that scrolls out and back, or is rebuilt, is not read again.
     * A card the user put away (see [forgetSaid]) is a new appearance when it returns, and is said again.
     */
    fun saidOnce(context: Context, key: String, text: String): String? =
        if (isOn(context) && saidKeys.add(key)) saidText(context, text) else null

    internal fun claimLiveRegion(key: String, readerOn: Boolean): Boolean =
        !readerOn || saidKeys.add(key)

    private val saidStates = java.util.concurrent.ConcurrentHashMap<String, String>()

    /** For a line whose [state] moves on under one [key]: said when the state is another than last time, not when the same one is only shown again. */
    fun saidOnChange(context: Context, key: String, state: String, text: String): String? =
        if (isOn(context) && saidStates.put(key, state) != state) saidText(context, text) else null

    fun forgetSaid() {
        saidKeys.clear()
        saidStates.clear()
    }

    fun forgetSaid(key: String) {
        saidKeys.remove(key)
    }

    fun saidAdded(context: Context, word: String) = said(context, tr("נוסף: %1", "Added: %1", listOf(word)))

    internal fun saidLine(context: Context, line: SavedLine): String? {
        speak(context, CaptionSpeechText.line(line.spoken, line.words, line.languageCode))
        return line.spoken.takeIf { isOn(context) }
    }

    var announce: (Context, String) -> Unit = { context, text -> send(context, text) }

    var speak: (Context, AnnotatedString) -> Unit = { context, line ->
        if (line.spanStyles.isEmpty()) announce(context, line.text) else send(context, withLanguages(line))
    }

    private fun withLanguages(line: AnnotatedString): CharSequence {
        val spoken = SpannableString(line.text)
        for (span in line.spanStyles) {
            val locale = span.item.localeList?.firstOrNull() ?: continue
            spoken.setSpan(LocaleSpan(Locale.forLanguageTag(locale.toLanguageTag())), span.start, span.end, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
        }
        return spoken
    }

    private fun send(context: Context, text: CharSequence) {
        val manager = context.getSystemService(AccessibilityManager::class.java)
        if (manager?.isEnabled == true) {
            val event = if (Build.VERSION.SDK_INT >= 30) {
                AccessibilityEvent(AccessibilityEvent.TYPE_ANNOUNCEMENT)
            } else {
                @Suppress("DEPRECATION")
                AccessibilityEvent.obtain(AccessibilityEvent.TYPE_ANNOUNCEMENT)
            }
            event.text.add(text)
            event.packageName = context.packageName
            manager.sendAccessibilityEvent(event)
        }
    }
}
