package com.arbelonson.ozen

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.window.layout.FoldingFeature
import androidx.window.layout.WindowInfoTracker
import androidx.window.layout.WindowLayoutInfo
import com.arbelonson.ozen.core.FoldRect
import com.arbelonson.ozen.core.FoldSplit

internal fun foldDivision(info: WindowLayoutInfo?, density: Float): FoldRect? {
    val fold = info?.displayFeatures.orEmpty().filterIsInstance<FoldingFeature>()
        .firstOrNull { it.state == FoldingFeature.State.HALF_OPENED && it.isSeparating } ?: return null
    val bounds = fold.bounds
    val horizontal = fold.orientation == FoldingFeature.Orientation.HORIZONTAL
    val width = if (horizontal) bounds.width() else maxOf(bounds.width(), 1)
    val height = if (horizontal) maxOf(bounds.height(), 1) else bounds.height()
    return FoldRect(bounds.left / density.toDouble(), bounds.top / density.toDouble(), width / density.toDouble(), height / density.toDouble())
}

private tailrec fun Context.activity(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext.activity()
    else -> null
}

@Composable
internal fun rememberFoldSplit(): FoldSplit? {
    val activity = LocalContext.current.activity() ?: return null
    val density = LocalDensity.current.density
    val size = LocalWindowInfo.current.containerSize
    val info by produceState<WindowLayoutInfo?>(null, activity) {
        WindowInfoTracker.getOrCreate(activity).windowLayoutInfo(activity).collect { value = it }
    }
    return remember(info, size, density) {
        FoldSplit.make(size.width / density.toDouble(), size.height / density.toDouble(), foldDivision(info, density))
    }
}

internal class FoldPlacement(
    val captionsLeft: Dp,
    val captionsRight: Dp,
    val controlsLeft: Dp,
    val controlsRight: Dp,
    val captionsBottom: Dp,
    val slot: Dp?,
)

@Composable
internal fun foldPlacement(split: FoldSplit?, edge: Dp, page: Dp): FoldPlacement? {
    split ?: return null
    val density = LocalDensity.current
    val safe = WindowInsets.safeDrawing
    val left = with(density) { safe.getLeft(density, LayoutDirection.Ltr).toDp() } + page
    val right = with(density) { safe.getRight(density, LayoutDirection.Ltr).toDp() } + page
    val bottom = with(density) { safe.getBottom(density).toDp() } + edge
    val captions = split.captionsInsets
    val controls = split.controlsInsets
    if (!split.controlsFit(bottom.value.toDouble())) return null
    val stacked = split.controls.y > 0
    val height = split.controls.maxY
    return FoldPlacement(
        captionsLeft = (captions.left.dp - left).coerceAtLeast(0.dp),
        captionsRight = (captions.right.dp - right).coerceAtLeast(0.dp),
        controlsLeft = (controls.left.dp - left).coerceAtLeast(0.dp),
        controlsRight = (controls.right.dp - right).coerceAtLeast(0.dp),
        captionsBottom = split.captionsBottomClearance(edge.value.toDouble()).toFloat().dp,
        slot = if (stacked) (height.dp - split.controls.y.dp - bottom).coerceAtLeast(0.dp) else null,
    )
}
