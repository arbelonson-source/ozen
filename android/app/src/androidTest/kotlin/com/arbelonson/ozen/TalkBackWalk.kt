package com.arbelonson.ozen

import android.graphics.Rect
import android.os.Build
import android.util.Log
import android.view.accessibility.AccessibilityNodeInfo
import androidx.test.platform.app.InstrumentationRegistry

internal data class TalkBackStop(
    val label: String,
    val bounds: Rect,
    val actionable: Boolean,
    val heading: Boolean,
    val live: Boolean,
    val checkable: Boolean,
    val checked: Boolean,
    val selected: Boolean,
    val state: String,
) {
    override fun toString(): String = buildString {
        append('"').append(label).append('"')
        if (actionable) append(" action")
        if (heading) append(" heading")
        if (live) append(" live")
        if (checkable) append(if (checked) " checked" else " unchecked")
        if (selected) append(" selected")
        if (state.isNotEmpty()) append(" state=").append(state)
        append(' ').append(bounds.toShortString())
    }
}

internal object TalkBackWalk {
    private class Branch(val node: AccessibilityNodeInfo, val parent: Branch?) {
        val children = mutableListOf<Branch>()
    }

    private fun tree(node: AccessibilityNodeInfo, parent: Branch?, all: MutableList<Branch>): Branch {
        val branch = Branch(node, parent)
        all += branch
        for (index in 0 until node.childCount) {
            val child = node.getChild(index) ?: continue
            branch.children += tree(child, branch, all)
        }
        return branch
    }

    private fun focusable(node: AccessibilityNodeInfo): Boolean =
        node.isClickable || node.isLongClickable || node.isCheckable || node.isScreenReaderFocusable ||
            (node.isFocusable && !node.isScrollable)

    private fun own(node: AccessibilityNodeInfo): String {
        val description = node.contentDescription?.toString().orEmpty()
        if (description.isNotBlank()) return description
        return if (node.isShowingHintText) "" else node.text?.toString().orEmpty()
    }

    private fun label(branch: Branch): String {
        val parts = mutableListOf(own(branch.node))
        if (branch.node.contentDescription.isNullOrBlank()) {
            branch.children.filter { it.node.isVisibleToUser && !focusable(it.node) }.forEach { parts += label(it) }
        }
        parts += branch.node.hintText?.toString().orEmpty()
        return parts.filter { it.isNotBlank() }.distinct().joinToString(", ")
    }

    private fun stateOf(node: AccessibilityNodeInfo): String =
        if (Build.VERSION.SDK_INT >= 30) node.stateDescription?.toString().orEmpty() else ""

    private fun ordered(all: List<Branch>): List<Branch> {
        val order = all.toMutableList()
        val byNode = all.associateBy { it.node }
        val pairs = all.mapNotNull { first -> first.node.traversalBefore?.let(byNode::get)?.let { first to it } }
        repeat(all.size) {
            var moved = false
            for ((first, second) in pairs) {
                val from = order.indexOf(first)
                if (from > order.indexOf(second)) {
                    order.removeAt(from)
                    order.add(order.indexOf(second), first)
                    moved = true
                }
            }
            if (!moved) return order
        }
        return order
    }

    private fun root(): AccessibilityNodeInfo {
        val automation = InstrumentationRegistry.getInstrumentation().uiAutomation
        if (Build.VERSION.SDK_INT >= 34) automation.clearCache()
        runCatching { automation.waitForIdle(300, 5_000) }
        return checkNotNull(automation.rootInActiveWindow) { "no window to read" }
    }

    fun stops(): List<TalkBackStop> {
        val all = mutableListOf<Branch>()
        tree(root(), null, all)
        val stops = ordered(all).mapNotNull { branch ->
            val node = branch.node
            if (!node.isVisibleToUser) return@mapNotNull null
            val label = label(branch)
            val actionable = node.isClickable || node.isLongClickable || node.isCheckable || node.isEditable
            val alone = generateSequence(branch.parent) { it.parent }.none { focusable(it.node) }
            val stop = if (focusable(node)) actionable || label.isNotBlank() else alone && own(node).isNotBlank()
            if (!stop) return@mapNotNull null
            TalkBackStop(
                label = label,
                bounds = Rect().also(node::getBoundsInScreen),
                actionable = actionable,
                heading = node.isHeading,
                live = node.liveRegion != 0,
                checkable = node.isCheckable,
                checked = node.isChecked,
                selected = node.isSelected,
                state = stateOf(node),
            )
        }
        Log.i("TalkBackWalk", describe(stops))
        return stops
    }

    fun scrollForward(): Boolean {
        val all = mutableListOf<Branch>()
        tree(root(), null, all)
        val list = all.firstOrNull { it.node.isScrollable && it.node.isVisibleToUser && it.node.actionList.contains(AccessibilityNodeInfo.AccessibilityAction.ACTION_SCROLL_DOWN) }
            ?: return false
        return list.node.performAction(AccessibilityNodeInfo.ACTION_SCROLL_FORWARD)
    }

    fun describe(stops: List<TalkBackStop>): String = stops.mapIndexed { index, stop -> "${index + 1}. $stop" }.joinToString("\n")

    private val emptyWords = setOf("button", "image", "icon", "unlabelled", "unlabeled", "null")
    private val rawNames = Regex("(?i)\\.(bin|ggml|json|tflite|onnx)\\b|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")

    fun problems(stops: List<TalkBackStop>, rightToLeft: Boolean): List<String> {
        val found = mutableListOf<String>()
        for (stop in stops) {
            if (stop.actionable && stop.label.none { it.isLetterOrDigit() }) found += "a control with no spoken name: $stop"
            if (stop.label.trim().lowercase() in emptyWords) found += "a name that says nothing: $stop"
            if (rawNames.containsMatchIn(stop.label)) found += "a file name or raw id is spoken: $stop"
        }
        for ((first, second) in stops.zipWithNext()) {
            val a = first.bounds
            val b = second.bounds
            if (a.contains(b) || b.contains(a)) continue
            if (b.bottom <= a.top) found += "read before something above it: $first, then $second"
            val shared = minOf(a.bottom, b.bottom) - maxOf(a.top, b.top)
            val sameRow = shared * 2 >= minOf(a.height(), b.height())
            val backwards = if (rightToLeft) b.left >= a.right else b.right <= a.left
            if (sameRow && backwards) found += "read from the wrong side: $first, then $second"
        }
        return found
    }
}
