package com.arbelonson.ozen.core

internal object TextRepetition {
    private const val HEADER_HALF_BITS = 132
    private const val LETTER_HALF_BITS = 15
    private const val COPY_HALF_BITS = 24

    class SaidOver(val size: Int, val copies: Int, val rest: Int)

    fun score(text: String): Float {
        val bytes = text.toByteArray(Charsets.UTF_8)
        if (bytes.isEmpty()) return 0f
        var cost = HEADER_HALF_BITS
        var index = 0
        while (index < bytes.size) {
            var length = 0
            var distance = 0
            var earlier = index - 1
            while (earlier >= 0 && length < 258 && index + length < bytes.size) {
                if (bytes[earlier + length] == bytes[index + length]) {
                    var alike = 0
                    while (alike < 258 && index + alike < bytes.size && bytes[earlier + alike] == bytes[index + alike]) alike += 1
                    if (alike > length) {
                        length = alike
                        distance = index - earlier
                    }
                }
                earlier -= 1
            }
            if (length >= 3) {
                cost += COPY_HALF_BITS + 2 * (halvings(length - 3, 8) + halvings(distance - 1, 4))
                index += length
            } else {
                cost += LETTER_HALF_BITS
                index += 1
            }
        }
        return (16 * bytes.size).toFloat() / cost.toFloat()
    }

    fun saidOver(words: List<String>): SaidOver? {
        for (size in 1..words.size / 2) {
            if ((size until words.size).all { words[it] == words[it - size] }) return SaidOver(size, words.size / size, words.size % size)
        }
        return null
    }

    private fun halvings(start: Int, limit: Int): Int {
        var value = start
        var count = 0
        while (value >= limit) {
            value /= 2
            count += 1
        }
        return count
    }
}
