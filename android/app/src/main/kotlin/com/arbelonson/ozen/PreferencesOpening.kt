package com.arbelonson.ozen

import android.content.Context
import android.content.SharedPreferences
import android.os.StrictMode
import java.util.concurrent.Future
import java.util.concurrent.FutureTask

class PreferencesOpening private constructor(private val opening: Future<SharedPreferences>) {
    internal val ready: Boolean get() = opening.isDone

    val preferences: SharedPreferences
        get() {
            if (!opening.isDone) StrictMode.noteSlowCall("preferences still being read from the phone")
            return opening.get()
        }

    companion object {
        fun opened(preferences: SharedPreferences) = PreferencesOpening(FutureTask<SharedPreferences> { preferences }.also { it.run() })

        fun aside(context: Context, name: String, key: String) = PreferencesOpening(
            FutureTask<SharedPreferences> { context.getSharedPreferences(name, Context.MODE_PRIVATE).also { it.contains(key) } }
                .also { Thread(it, "ozen-$name").start() },
        )
    }
}
