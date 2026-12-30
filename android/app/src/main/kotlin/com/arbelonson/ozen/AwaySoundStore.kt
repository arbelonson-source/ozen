package com.arbelonson.ozen

import android.content.Context
import android.content.SharedPreferences
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

interface AwaySoundStore {
    var record: String?

    suspend fun loadRecord(): String? = record
}

class PreferencesAwaySoundStore private constructor(private val opening: PreferencesOpening) : AwaySoundStore {
    constructor(preferences: SharedPreferences) : this(PreferencesOpening.opened(preferences))

    constructor(context: Context) : this(PreferencesOpening.aside(context, "ozen-away-sound", KEY))

    override suspend fun loadRecord(): String? = if (opening.ready) record else withContext(Dispatchers.IO) { record }

    override var record: String?
        get() = runCatching { opening.preferences.getString(KEY, null) }.getOrNull()
        set(value) {
            runCatching {
                val preferences = opening.preferences
                if (value == null && !preferences.contains(KEY)) return
                preferences.edit().apply { if (value == null) remove(KEY) else putString(KEY, value) }.commit()
            }
        }

    private companion object {
        const val KEY = "record"
    }
}
