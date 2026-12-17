package com.arbelonson.ozen.core

internal object TornConversationFile {
    private val segmentsKey = "segments".toByteArray(Charsets.UTF_8)

    fun recovered(data: ByteArray): ByteArray? {
        var depth = 0
        var inString = false
        var escaped = false
        var expectKey = false
        var keyStart = 0
        var topKey = ByteArray(0)
        var cut = 0
        var closing = ""
        var lines = 0
        for (index in data.indices) {
            val byte = data[index].toInt() and 0xFF
            if (inString) {
                if (escaped) {
                    escaped = false
                } else if (byte == 0x5C) {
                    escaped = true
                } else if (byte == 0x22) {
                    inString = false
                    if (depth == 1 && expectKey) {
                        topKey = data.copyOfRange(keyStart + 1, index)
                        expectKey = false
                    } else if (depth == 1) {
                        cut = index + 1
                        closing = "}"
                    }
                }
                continue
            }
            when (byte) {
                0x20, 0x09, 0x0A, 0x0D -> continue
                0x22 -> {
                    if (depth == 0) return null
                    inString = true
                    keyStart = index
                }
                0x7B, 0x5B -> {
                    if (depth == 0 && byte != 0x7B) return null
                    depth += 1
                    if (depth == 1) expectKey = true
                }
                0x7D, 0x5D -> {
                    depth -= 1
                    if (depth <= 0) return null
                    if (depth == 1) {
                        cut = index + 1
                        closing = "}"
                    } else if (depth == 2 && topKey.contentEquals(segmentsKey) && byte == 0x7D) {
                        cut = index + 1
                        closing = "]}"
                        lines += 1
                    }
                }
                0x2C -> if (depth == 1) {
                    cut = index
                    closing = "}"
                    expectKey = true
                }
                else -> if (depth == 0) return null
            }
        }
        if (depth < 1 || lines == 0) return null
        return data.copyOfRange(0, cut) + closing.toByteArray(Charsets.UTF_8)
    }
}
