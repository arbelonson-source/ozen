import OzenKit
import SwiftUI

struct CaptionWelcomeHeader: View {
    let mode: CaptionWelcome
    let statusSymbol: String
    let theme: CaptionTheme
    let captionSize: Double
    @ScaledMetric(relativeTo: .body) private var bodySize: CGFloat = 17
    @ScaledMetric(relativeTo: .title) private var titleSize: CGFloat = 28
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    private var symbol: String {
        switch mode {
        case .preparing: "hourglass"
        case .listening: "waveform"
        case .paused: "pause.fill"
        default: statusSymbol
        }
    }

    private var accent: Color {
        let color: Color = switch mode {
        case .listening: .green
        case .paused: .orange
        default: .blue
        }
        return color.readable(on: theme.colorScheme)
    }

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 32, weight: .medium))
                .foregroundStyle(accent)
                .frame(width: 72, height: 72)
                .background(accent.opacity(0.14), in: Circle())
                .padding(8)
                .overlay(Circle().strokeBorder(accent.opacity(0.24)))
                .accessibilityHidden(true)
            Text(mode.title)
                .font(.system(size: max(titleSize, CGFloat(captionSize)), weight: .semibold))
                .foregroundStyle(theme.text)
                .accessibilityAddTraits(.isHeader)
            if let hint = mode.hint {
                Text(hint)
                    .font(.system(size: max(bodySize, CGFloat(captionSize) * 0.6)))
                    .foregroundStyle(theme.pendingText)
            }
            if mode == .listening {
                DisclosureGroup {
                    Text(tr("לחיצה ארוכה על שורה מאפשרת לסמן אותה כחשובה או לתת שם לדובר, וצביטה בשתי אצבעות מגדילה או מקטינה את הטקסט.", "Press and hold a line to mark it as important or name the speaker, and pinch with two fingers to make the text bigger or smaller."))
                        .font(.system(size: max(bodySize, CGFloat(captionSize) * 0.6)))
                        .multilineTextAlignment(.leading)
                        .padding(.bottom, 12)
                } label: {
                    Text(tr("טיפים", "Tips"))
                        .font(.headline)
                        .frame(minHeight: 44)
                }
                .foregroundStyle(theme.text)
                .tint(theme.chrome)
                .padding(.horizontal, 16)
                .background {
                    let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
                    if reduceTransparency || contrast == .increased || theme.boxesNumbers {
                        shape.fill(theme.background)
                            .overlay(shape.strokeBorder(theme.chrome))
                    } else {
                        Color.clear.ozenGlass(in: shape, fallback: .thinMaterial)
                    }
                }
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: 380)
        .frame(maxWidth: .infinity)
    }
}
