package com.arbelonson.ozen.core

object HiddenVoice {
    const val HIDDEN_FROM: Float = 0.50f
    const val LEAD: Float = 0.15f
    const val SOMEONE_ELSE_BELOW: Float = 0.35f
    const val WINDOWS_IN_A_ROW: Int = 2
    const val LONGEST_WAIT: Double = 4.0

    enum class Window(val key: String) {
        HIDDEN("hidden"),
        SOMEONE_ELSE("someoneElse"),
        UNSURE("unsure"),
    }

    enum class Line(val key: String) {
        HIDE("hide"),
        SHOW("show"),
        WAIT("wait"),
        UNSURE("unsure"),
    }

    fun window(embedding: FloatArray, saved: List<SpeakerProfile>, unnamed: List<FloatArray> = emptyList()): Window {
        val hiddenNames = SavedSpeaker.grouping(saved).filter { it.isHidden }.mapTo(HashSet()) { it.name }
        var hidden: Float? = null
        var other: Float? = null
        for (profile in saved) {
            val likeness = cosineSimilarity(embedding, profile.embedding)
            if (profile.name in hiddenNames) hidden = maxOf(hidden ?: likeness, likeness) else other = maxOf(other ?: likeness, likeness)
        }
        for (voice in unnamed) {
            val likeness = cosineSimilarity(embedding, voice)
            other = maxOf(other ?: likeness, likeness)
        }
        return window(hidden ?: return Window.SOMEONE_ELSE, other)
    }

    fun window(hidden: Float, other: Float?): Window {
        if (!(hidden >= SOMEONE_ELSE_BELOW)) return Window.SOMEONE_ELSE
        if (other != null && other > hidden) return Window.SOMEONE_ELSE
        if (hidden >= HIDDEN_FROM && (other == null || hidden - other >= LEAD)) return Window.HIDDEN
        return Window.UNSURE
    }

    fun line(windows: List<Window>, ended: Boolean, waited: Double): Line {
        if (Window.SOMEONE_ELSE in windows) return Line.SHOW
        if (windows.size >= WINDOWS_IN_A_ROW && windows.all { it == Window.HIDDEN }) return Line.HIDE
        return if (ended || waited >= LONGEST_WAIT) Line.UNSURE else Line.WAIT
    }
}
