package com.arbelonson.ozen.core

data class FoldRect(val x: Double, val y: Double, val width: Double, val height: Double) {
    val maxX: Double get() = x + width
    val maxY: Double get() = y + height
}

data class FoldInsets(val left: Double, val top: Double, val right: Double, val bottom: Double)

data class FoldSplit(val captions: FoldRect, val controls: FoldRect) {
    val captionsInsets: FoldInsets
        get() {
            val width = maxOf(captions.maxX, controls.maxX)
            val height = maxOf(captions.maxY, controls.maxY)
            return FoldInsets(captions.x, captions.y, width - captions.maxX, height - captions.maxY)
        }

    val controlsInsets: FoldInsets
        get() {
            val width = maxOf(captions.maxX, controls.maxX)
            return FoldInsets(controls.x, 0.0, width - controls.maxX, 0.0)
        }

    fun controlsFit(bottomInset: Double): Boolean = controls.y <= 0 || controls.maxY - controls.y - bottomInset >= MINIMUM_TOUCH_TARGET

    fun captionsBottomClearance(edge: Double): Double = maxOf(0.0, controls.y - captions.maxY - edge)

    companion object {
        const val MINIMUM_CAPTIONS_EXTENT = 200.0
        const val MINIMUM_CONTROLS_HEIGHT = 96.0
        const val MINIMUM_CONTROLS_WIDTH = 320.0
        const val MINIMUM_TOUCH_TARGET = 48.0

        fun make(width: Double, height: Double, division: FoldRect?): FoldSplit? {
            if (division == null || width <= 0 || height <= 0 || division.width <= 0 || division.height <= 0) return null
            return if (division.height > division.width) sideBySide(width, height, division) else stacked(width, height, division)
        }

        private fun stacked(width: Double, height: Double, division: FoldRect): FoldSplit? {
            val top = division.y
            val bottom = height - division.maxY
            if (top < MINIMUM_CAPTIONS_EXTENT || bottom < MINIMUM_CONTROLS_HEIGHT) return null
            return FoldSplit(FoldRect(0.0, 0.0, width, top), FoldRect(0.0, division.maxY, width, bottom))
        }

        private fun sideBySide(width: Double, height: Double, division: FoldRect): FoldSplit? {
            val first = FoldRect(0.0, 0.0, division.x, height)
            val second = FoldRect(division.maxX, 0.0, width - division.maxX, height)
            val (captions, controls) = if (second.width >= first.width) second to first else first to second
            if (captions.width < MINIMUM_CAPTIONS_EXTENT || controls.width < MINIMUM_CONTROLS_WIDTH) return null
            return FoldSplit(captions, controls)
        }
    }
}
