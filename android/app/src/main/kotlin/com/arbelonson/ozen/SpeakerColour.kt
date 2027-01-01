package com.arbelonson.ozen

import androidx.compose.ui.graphics.Color
import com.arbelonson.ozen.core.CaptionColours
import com.arbelonson.ozen.core.SpeakerColorSlots

internal object SpeakerColour {
    private val palette = CaptionColours.speakerOnDark.map { it.colour() }

    private val deepPalette = CaptionColours.speakerOnLight.map { it.colour() }

    fun of(clusterID: Int?, speakerName: String?, light: Boolean, slot: Int? = null): Color {
        val colours = if (light) deepPalette else palette
        val speaker = SpeakerColorSlots.speaker(clusterID, speakerName)
            ?: return (if (light) CaptionColours.unnamedSpeakerOnLight else CaptionColours.unnamedSpeakerOnDark).colour()
        return colours[(slot ?: SpeakerColorSlots.aloneSlot(speaker)) % colours.size]
    }
}

internal val LocalSpeakerColors = androidx.compose.runtime.compositionLocalOf { false }

@androidx.compose.runtime.Composable
internal fun savedSpeakerInk(cluster: Int?, name: String, light: Boolean, slot: Int?): Color =
    if (LocalSpeakerColors.current) SpeakerColour.of(cluster, name, light, slot)
    else androidx.compose.material3.MaterialTheme.colorScheme.onSurfaceVariant
