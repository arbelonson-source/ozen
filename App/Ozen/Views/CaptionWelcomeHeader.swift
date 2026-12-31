import OzenKit
import SwiftUI

struct CaptionWelcomeHeader: View {
    let mode: CaptionWelcome
    let statusSymbol: String
    let theme: CaptionTheme
    let captionSize: Double
    var limitedHeight = false
    @ScaledMetric(relativeTo: .body) private var bodySize: CGFloat = 17
    @ScaledMetric(relativeTo: .title) private var titleSize: CGFloat = 28
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var compact: Bool {
        limitedHeight || verticalSizeClass == .compact || typeSize.isAccessibilitySize || captionSize >= 48
    }

    private var heading: some View {
        Text(mode.title)
            .font(.system(size: max(titleSize, CGFloat(captionSize)), weight: .semibold))
            .foregroundStyle(theme.text)
            .contentTransition(reduceMotion ? .identity : .opacity)
            .accessibilityAddTraits(.isHeader)
    }

    var body: some View {
        VStack(spacing: compact ? 8 : 12) {
            heading
            if let hint = mode.hint {
                Text(hint)
                    .font(.system(size: max(bodySize, CGFloat(captionSize) * 0.6)))
                    .foregroundStyle(theme.pendingText)
                    .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .center)
            }
            if mode == .listening {
                DisclosureGroup {
                    Text(tr("לחיצה ארוכה על שורה מאפשרת לסמן אותה כחשובה או לתת שם לדובר, וצביטה בשתי אצבעות מגדילה או מקטינה את הטקסט.", "Press and hold a line to mark it as important or name the speaker, and pinch with two fingers to make the text bigger or smaller."))
                        .font(.system(size: max(bodySize, CGFloat(captionSize) * 0.6)))
                        .multilineTextAlignment(.leading)
                        .padding(.bottom, 12)
                } label: {
                    Label(tr("טיפים", "Tips"), systemImage: "lightbulb")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .foregroundStyle(theme.text)
                .tint(theme.chrome)
                .padding(.horizontal, 16)
                .transaction { transaction in
                    if reduceMotion {
                        transaction.disablesAnimations = true
                        transaction.animation = nil
                    }
                }
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, compact ? 0 : 28)
        .frame(maxWidth: compact ? 540 : 400)
        .frame(maxWidth: .infinity)
        .animation(reduceMotion ? nil : .smooth(duration: 0.32), value: mode)
    }
}
