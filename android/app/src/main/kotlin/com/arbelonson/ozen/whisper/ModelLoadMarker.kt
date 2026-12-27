package com.arbelonson.ozen.whisper

import android.content.Context
import android.content.SharedPreferences
import com.arbelonson.ozen.core.ModelLoadCrash
import java.util.concurrent.Callable
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

interface MarkerStore {
    fun read(): String?

    fun write(value: String)

    fun clear()
}

class PreferencesMarkerStore(private val preferences: SharedPreferences) : MarkerStore {
    constructor(context: Context) : this(context.getSharedPreferences("ozen-model-load", Context.MODE_PRIVATE))

    override fun read(): String? = inTurn.submit(Callable { preferences.getString(KEY, null) }).get()

    override fun write(value: String) {
        inTurn.submit(Callable { preferences.edit().putString(KEY, value).commit() }).get()
    }

    override fun clear() {
        inTurn.execute { preferences.edit().remove(KEY).commit() }
    }

    private companion object {
        const val KEY = "loading"
        val inTurn: ExecutorService = Executors.newSingleThreadExecutor { Thread(it, "ozen-load-marker").apply { isDaemon = true } }
    }
}

class ModelLoadMarker(private val store: MarkerStore) {
    fun begin(file: String) = store.write(ModelLoadCrash.marker(file))

    fun clear() = store.clear()

    fun take(): String? = store.read().also { if (it != null) store.clear() }
}
