package com.arbelonson.ozen.core

enum class DropReason(val label: String) {
    NamesList("names list"),
    StockPhrase("stock phrase"),
    UnsurePhrase("unsure thanks"),
    UnsureLine("unsure line"),
    Loop("loop"),
    CameBack("came back"),
}

class DroppedLines {
    private val counts = IntArray(DropReason.entries.size)

    fun add(reasons: List<DropReason>) {
        if (reasons.isEmpty()) return
        synchronized(counts) { reasons.forEach { counts[it.ordinal] += 1 } }
    }

    fun count(reason: DropReason): Int = synchronized(counts) { counts[reason.ordinal] }

    val summary: String
        get() = synchronized(counts) { DropReason.entries.joinToString(", ") { "${it.label} ${counts[it.ordinal]}" } }

    companion object {
        val shared = DroppedLines()
    }
}
