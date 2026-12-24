package com.arbelonson.ozen

import android.content.Context
import android.content.SharedPreferences

interface HandPauseStore {
    var pausedAt: Long?

    fun save(pausedAt: Long?): Boolean
}

class PreferencesHandPauseStore private constructor(private val opening: PreferencesOpening) : HandPauseStore {
    constructor(preferences: SharedPreferences) : this(PreferencesOpening.opened(preferences))

    constructor(context: Context) : this(PreferencesOpening.aside(context, NAME, KEY))

    override var pausedAt: Long?
        get() = runCatching { opening.preferences.getLong(KEY, 0L) }.getOrDefault(0L).takeIf { it != 0L }
        set(value) {
            save(value)
        }

    override fun save(pausedAt: Long?): Boolean =
        runCatching { opening.preferences.edit().apply { if (pausedAt == null) remove(KEY) else putLong(KEY, pausedAt) }.commit() }.getOrDefault(false)

    private companion object {
        const val NAME = "ozen-hand-pause"
        const val KEY = "paused-at"
    }
}

/**
 * The pause made by hand, as this run of Ozen knows it. A write the phone
 * refused is kept here, so the pause (or its removal) holds while Ozen stays
 * open, is reported to the session's notes, and is written again at each
 * later chance. A stamp from after now, left by a clock that was set back,
 * still keeps the microphone off, and is counted from now on, so the pause
 * ends within [FirstAppearanceStart.PAUSE_HOLDS_MILLIS] of being seen.
 */
class HandPause(private val store: HandPauseStore, private val report: (String) -> Unit = {}) {
    private class Unsaved(val pausedAt: Long?)

    private var unsaved: Unsaved? = null

    val isUnsaved: Boolean get() = unsaved != null

    fun pause(now: Long) = write(now)

    fun forget() {
        if (unsaved != null || store.pausedAt != null) write(null)
    }

    fun pausedAt(now: Long): Long? {
        saveAgain()
        val waiting = unsaved
        val at = (if (waiting != null) waiting.pausedAt else store.pausedAt) ?: return null
        if (at <= now) return at
        write(now)
        return now
    }

    fun holds(now: Long): Boolean = FirstAppearanceStart.pauseHolds(pausedAt(now), now)

    fun saveAgain() {
        val waiting = unsaved ?: return
        if (!store.save(waiting.pausedAt)) return
        unsaved = null
        report(if (waiting.pausedAt == null) "The pause made by hand is now removed from the phone" else "The pause made by hand is now saved on the phone")
    }

    private fun write(pausedAt: Long?) {
        if (store.save(pausedAt)) {
            unsaved = null
            return
        }
        unsaved = Unsaved(pausedAt)
        report(
            if (pausedAt == null) {
                "The phone could not remove the pause made by hand: it is off while Ozen stays open, and is tried again"
            } else {
                "The phone could not save the pause made by hand: it holds while Ozen stays open, and is tried again"
            },
        )
    }
}

enum class FirstAppearanceStart {
    Captions,
    SoundsOnly,
    StayStopped,
    ;

    companion object {
        const val PAUSE_HOLDS_MILLIS = 12 * 60 * 60 * 1_000L

        fun pauseHolds(pausedAt: Long?, now: Long): Boolean = pausedAt != null && now - pausedAt < PAUSE_HOLDS_MILLIS

        fun decide(
            askedForCaptions: Boolean,
            pausedAt: Long?,
            now: Long,
            soundsOnlyChosen: Boolean,
            soundsOnlyListening: Boolean,
        ): FirstAppearanceStart = when {
            askedForCaptions -> Captions
            soundsOnlyListening -> StayStopped
            pauseHolds(pausedAt, now) -> StayStopped
            soundsOnlyChosen -> SoundsOnly
            else -> Captions
        }
    }
}
