package com.arbelonson.ozen

class WatchedEdit<T>(
    private val refusedWhen: (List<T>) -> Boolean = { true },
    private val edit: (List<T>) -> List<T>,
) {
    var accepted: Boolean? = null
        private set

    fun apply(stored: List<T>): List<T> {
        val next = edit(stored)
        accepted = !(next == stored && refusedWhen(stored))
        return next
    }
}
