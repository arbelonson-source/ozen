import SwiftUI
import OzenKit

/// A small, fixed, colorblind-checked palette — not generated per
/// speaker — so a color always carries the same identity meaning it did a
/// moment ago instead of drifting with hue math.
enum SpeakerColor {
    /// For the dark themes: 9-12.5:1 against black.
    private static let palette: [Color] = CaptionColors.speakerOnDark.map { Color(rgb: $0) }

    /// The same hues in the same order for the white theme, where the
    /// pastels above fall to 1.7-2.3:1 and a name is barely there: 5.8-7:1.
    private static let deepPalette: [Color] = CaptionColors.speakerOnLight.map { Color(rgb: $0) }

    static func color(forClusterID id: Int?, speakerName: String? = nil, slots: SpeakerColorSlots? = nil, on scheme: ColorScheme) -> Color {
        let grey = Color(rgb: scheme == .light ? CaptionColors.unnamedSpeakerOnLight : CaptionColors.unnamedSpeakerOnDark)
        guard let speaker = SpeakerColorSlots.speaker(clusterID: id, name: speakerName) else { return grey }
        let colors = scheme == .light ? deepPalette : palette
        let slot = slots?.slot(for: speaker) ?? SpeakerColorSlots.aloneSlot(for: speaker)
        return colors[slot % colors.count]
    }
}
