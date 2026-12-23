package com.arbelonson.ozen

import android.content.Context
import android.content.SharedPreferences

interface HandPauseStore {
    var pausedAt: Long?
}

class PreferencesHandPauseStore(private val preferences: SharedPreferences) : HandPauseStore {
    constructor(context: Context) : this(context.getSharedPreferences("ozen-hand-pause", Context.MODE_PRIVATE))

    override var pausedAt: Long?
        get() = runCatching { preferences.getLong(KEY, 0L) }.getOrDefault(0L).takeIf { it != 0L }
        set(value) {
            runCatching { preferences.edit().apply { if (value == null) remove(KEY) else putLong(KEY, value) }.commit() }
        }

    private companion object {
        const val KEY = "paused-at"
    }
}

enum class FirstAppearanceStart {
    Captions,
    SoundsOnly,
    StayStopped,
    ;

    companion object {
        const val PAUSE_HOLDS_MILLIS = 12 * 60 * 60 * 1_000L

        fun decide(
            askedForCaptions: Boolean,
            pausedAt: Long?,
            now: Long,
            soundsOnlyChosen: Boolean,
            soundsOnlyListening: Boolean,
        ): FirstAppearanceStart = when {
            askedForCaptions -> Captions
            soundsOnlyListening -> StayStopped
            pausedAt != null && now - pausedAt < PAUSE_HOLDS_MILLIS -> StayStopped
            soundsOnlyChosen -> SoundsOnly
            else -> Captions
        }
    }
}
