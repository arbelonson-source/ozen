package com.arbelonson.ozen

import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.junit4.ComposeTestRule
import androidx.compose.ui.text.TextLayoutResult
import org.junit.Assert.assertTrue

internal class LargestTextChecks(private val compose: ComposeTestRule, private val density: () -> Float) {
    fun everyNode(inDialog: Boolean): List<SemanticsNode> =
        compose.onAllNodes(if (inDialog) hasAnyAncestor(isDialog()) else SemanticsMatcher("any") { true }, useUnmergedTree = true).fetchSemanticsNodes().filter { it.layoutInfo.isPlaced }

    fun wholly(node: SemanticsNode) = node.boundsInRoot.height > 0f && node.size.height - node.boundsInRoot.height < 1f && node.size.width - node.boundsInRoot.width < 1f

    fun wordsOf(node: SemanticsNode) = node.config.getOrNull(SemanticsProperties.Text)?.joinToString { it.text } ?: node.config.getOrNull(SemanticsProperties.ContentDescription)?.joinToString().orEmpty()

    private fun holds(outer: SemanticsNode, inner: SemanticsNode) = generateSequence(inner.parent) { it.parent }.any { it.id == outer.id }

    private fun scrollsItself(node: SemanticsNode) = node.config.contains(SemanticsProperties.VerticalScrollAxisRange)

    fun assertNothingCutOrOverlapping(where: String, inDialog: Boolean = false) {
        val texts = everyNode(inDialog).filter { it.config.getOrNull(SemanticsActions.GetTextLayoutResult) != null }
        assertTrue("$where: no text on screen", texts.isNotEmpty())
        val problems = ArrayList<String>()
        for (node in texts) {
            val layouts = ArrayList<TextLayoutResult>()
            node.config[SemanticsActions.GetTextLayoutResult].action?.invoke(layouts)
            val layout = layouts.firstOrNull() ?: continue
            if (layout.multiParagraph.didExceedMaxLines || (0 until layout.lineCount).any { layout.isLineEllipsized(it) } || layout.size.width > node.size.width || (layout.multiParagraph.height > node.size.height + 1 && !scrollsItself(node))) {
                problems += "cut off: \"${wordsOf(node)}\" needs ${layout.size.width}x${layout.size.height} px, shows ${node.size.width}x${node.size.height}, ${layout.lineCount} lines"
            }
        }
        for (window in texts.groupBy { it.root }.values) {
            for ((i, a) in window.withIndex()) for (b in window.drop(i + 1)) {
                if (holds(a, b) || holds(b, a)) continue
                val across = minOf(a.boundsInRoot.right, b.boundsInRoot.right) - maxOf(a.boundsInRoot.left, b.boundsInRoot.left)
                val down = minOf(a.boundsInRoot.bottom, b.boundsInRoot.bottom) - maxOf(a.boundsInRoot.top, b.boundsInRoot.top)
                if (across >= 2f && down >= 2f) problems += "overlap: \"${wordsOf(a)}\" at ${a.boundsInRoot} and \"${wordsOf(b)}\" at ${b.boundsInRoot}"
            }
        }
        assertTrue("$where: ${problems.joinToString("; ")}", problems.isEmpty())
    }

    fun assertEveryControlIsAFingerBig(where: String, inDialog: Boolean = false) {
        val finger = density() * 48
        val controls = everyNode(inDialog).filter { it.config.getOrNull(SemanticsActions.OnClick) != null }
        assertTrue("$where: no control on screen", controls.isNotEmpty())
        for (control in controls) {
            assertTrue("$where: a control is ${control.size.width} by ${control.size.height} px, a finger needs $finger: ${wordsOf(control)}", control.size.width >= finger - 1 && control.size.height >= finger - 1)
        }
    }
}
