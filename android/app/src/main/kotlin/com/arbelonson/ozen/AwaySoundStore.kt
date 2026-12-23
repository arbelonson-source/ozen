package com.arbelonson.ozen

import android.content.Context
import android.content.SharedPreferences

interface AwaySoundStore {
    var record: String?
}

class PreferencesAwaySoundStore private constructor(private val opening: PreferencesOpening) : AwaySoundStore {
    constructor(preferences: SharedPreferences) : this(PreferencesOpening.opened(preferences))

    constructor(context: Context) : this(PreferencesOpening.aside(context, "ozen-away-sound", KEY))

    override var record: String?
        get() = runCatching { opening.preferences.getString(KEY, null) }.getOrNull()
        set(value) {
            runCatching { opening.preferences.edit().apply { if (value == null) remove(KEY) else putString(KEY, value) }.commit() }
        }

    private companion object {
        const val KEY = "record"
    }
}
