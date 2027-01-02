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

class PreferencesMarkerStore private constructor(open: () -> SharedPreferences) : MarkerStore {
    constructor(preferences: SharedPreferences) : this({ preferences })
    constructor(context: Context) : this({ context.getSharedPreferences("ozen-model-load", Context.MODE_PRIVATE) })

    // Opened by its first use on the marker's own thread: the app makes this while it starts, on the main thread.
    private val preferences by lazy(open)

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
    private var heldBackup: String? = null

    fun begin(file: String) {
        synchronized(this) { heldBackup = null }
        store.write(ModelLoadCrash.marker(file))
    }

    @Synchronized
    fun clear() {
        heldBackup = null
        store.clear()
    }

    @Synchronized
    fun take(keepingBackup: String? = null): String? {
        val marked = store.read()
        heldBackup = keepingBackup?.takeIf { marked == ModelLoadCrash.marker(it) }
        if (marked != null && heldBackup == null) store.clear()
        return marked
    }

    @Synchronized
    fun releaseBackup(file: String) {
        if (heldBackup == file) clear()
    }
}
