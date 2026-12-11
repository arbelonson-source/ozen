package com.arbelonson.ozen

import java.util.concurrent.atomic.AtomicInteger

internal class Latest {
    private val asked = AtomicInteger()

    fun ask(): () -> Boolean {
        val mine = asked.incrementAndGet()
        return { asked.get() == mine }
    }

    fun supersede() {
        asked.incrementAndGet()
    }
}
