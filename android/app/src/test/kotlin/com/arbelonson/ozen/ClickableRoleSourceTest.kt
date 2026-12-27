package com.arbelonson.ozen

import java.io.File
import kotlin.test.Test
import kotlin.test.assertTrue

class ClickableRoleSourceTest {
    private fun argumentsAt(text: String, open: Int): String {
        var depth = 0
        for (i in open until text.length) {
            when (text[i]) {
                '(' -> depth++
                ')' -> if (--depth == 0) return text.substring(open, i + 1)
            }
        }
        return text.substring(open)
    }

    @Test
    fun `every labelled clickable also says what kind of control it is`() {
        val missing = File("src/main/kotlin").walkTopDown().filter { it.extension == "kt" }.flatMap { file ->
            val text = file.readText()
            Regex("""\.clickable\s*\(""").findAll(text).mapNotNull { match ->
                val open = match.range.last
                val arguments = argumentsAt(text, open)
                val line = text.substring(0, open).count { it == '\n' } + 1
                if ("onClickLabel" in arguments && !Regex("""\brole\s*=""").containsMatchIn(arguments)) "${file.name}:$line" else null
            }
        }.toList()
        assertTrue(missing.isEmpty(), "clickable with onClickLabel but no role: $missing")
    }
}
