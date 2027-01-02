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
        seen.retainAll(check.active)
        open.retainAll(visible.keys)
        open.addAll(visible.keys - seen)
        return visible.filterKeys { it in open }.values.distinct()
    }

    fun presented() {
        seen.addAll(open)
    }

    fun dismiss() {
        presented()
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
