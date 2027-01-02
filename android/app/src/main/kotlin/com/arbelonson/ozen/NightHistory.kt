package com.arbelonson.ozen

import com.arbelonson.ozen.NightStartCheck.Problem

internal class NightHistory {
    private val seen = mutableSetOf<String>()
    private val open = mutableSetOf<String>()

    fun nightStart(on: Boolean) {
        if (!on) {
            seen.clear()
            open.clear()
        }
    }

    fun refresh(check: NightStartCheck.Reading): List<Problem> {
        val visible = check.visible
        // A warning that left the card was seen. Only its own fact ending can clear that memory.
        seen.addAll(open - visible.keys)
        seen.retainAll(check.active)
        open.retainAll(visible.keys)
        if (visible.keys.any { it !in seen && it !in open }) open.addAll(visible.keys)
        return visible.filterKeys { it in open }.values.distinct()
    }

    fun dismiss() {
        seen.addAll(open)
        open.clear()
    }

    fun save(): List<String> = seen.toList() + open.map { "+$it" }

    fun restore(saved: List<String>) {
        if (seen.isNotEmpty() || open.isNotEmpty()) return
        for (key in saved) {
            if (key.startsWith("+")) open.add(key.drop(1)) else seen.add(key)
        }
    }
}
