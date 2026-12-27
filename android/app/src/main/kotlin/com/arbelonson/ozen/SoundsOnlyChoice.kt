package com.arbelonson.ozen

import android.content.Context
import android.content.SharedPreferences

interface SoundsOnlyStore {
    var chosen: Boolean
}

class PreferencesSoundsOnlyStore private constructor(private val opening: PreferencesOpening) : SoundsOnlyStore {
    constructor(preferences: SharedPreferences) : this(PreferencesOpening.opened(preferences))

    constructor(context: Context) : this(PreferencesOpening.aside(context, NAME, KEY))

    override var chosen: Boolean
        get() = runCatching { opening.preferences.getBoolean(KEY, false) }.getOrDefault(false)
        set(value) {
            runCatching { opening.preferences.edit().putBoolean(KEY, value).commit() }
        }

    private companion object {
        const val NAME = "ozen-sounds-only"
        const val KEY = "chosen"
    }
}

object SoundsOnlyChoice {
    fun toSave(chosen: Boolean, handedOver: Boolean, stoppedByItself: Boolean, waitingForCall: Boolean): Boolean? = when {
        handedOver -> false
        chosen -> true
        stoppedByItself || waitingForCall -> null
        else -> false
    }
}
