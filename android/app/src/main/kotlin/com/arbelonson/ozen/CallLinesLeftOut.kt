package com.arbelonson.ozen

import com.arbelonson.ozen.core.ProblemSnapshot
import com.arbelonson.ozen.core.TranscriptSegment
import java.util.UUID

enum class CallLinesLeftOut {
    None,
    Some,
    All,
    ;

    companion object {
        fun of(lines: List<TranscriptSegment>, held: UUID?, isOfCall: (TranscriptSegment) -> Boolean): CallLinesLeftOut {
            val said = lines.filter(isOfCall)
            return when {
                said.isEmpty() -> None
                said.size == lines.size -> All
                said.any { it.id == held } || lines.takeLast(ProblemSnapshot.lineCount).any(isOfCall) -> Some
                else -> None
            }
        }
    }
}
