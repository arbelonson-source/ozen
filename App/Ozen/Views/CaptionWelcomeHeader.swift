import OzenKit
import SwiftUI

/// Before the first words: the sound level and one large sentence, standing
/// where the captions will come. What else there is to know is under Tips.
struct CaptionWelcomeHeader: View {
    let mode: CaptionWelcome
    let theme: CaptionTheme
    let captionSize: Double
    var limitedHeight = false
    /// Nil where nothing listens, as in the layout tests: the level rests.
    var viewModel: LiveCaptionViewModel?
    var secondly = SecondlySoundLevel()
    @ScaledMetric(relativeTo: .body) private var bodySize: CGFloat = 18
    @ScaledMetric(relativeTo: .title) private var titleSize: CGFloat = 32
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var compact: Bool {
        limitedHeight || verticalSizeClass == .compact || typeSize.isAccessibilitySize || captionSize >= 48
    }

    /// "Listening" already stands in the bar; what will happen is the news.
    private var sentence: String {
        mode == .listening ? mode.hint ?? mode.title : mode.title
    }

    private var tips: String? {
        mode == .listening
            ? tr("לחיצה ארוכה על שורה מאפשרת לסמן אותה כחשובה או לתת שם לדובר, וצביטה בשתי אצבעות מגדילה או מקטינה את הטקסט.", "Press and hold a line to mark it as important or name the speaker, and pinch with two fingers to make the text bigger or smaller.")
            : mode.hint
    }

    private var heading: some View {
        Text(sentence)
            .font(.system(size: max(titleSize, CGFloat(captionSize)), weight: .bold))
            .lineSpacing(4)
            .foregroundStyle(theme.text)
            .contentTransition(reduceMotion ? .identity : .opacity)
            .accessibilityLabel(mode == .listening ? "\(mode.title) \(sentence)" : sentence)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private var level: some View {
        let color = mode == .listening ? Color(rgb: theme.bar.accent) : theme.pendingText
        Group {
            if mode == .listening, let viewModel {
                LiveSoundLevel(viewModel: viewModel, secondly: secondly) { CaptionWelcomeWaves(mode: mode, level: $0).fill(color) }
            } else {
                CaptionWelcomeWaves(mode: mode).fill(color)
            }
        }
        .frame(width: compact ? 56 : 116, height: compact ? 26 : 64)
        // Dots are no taller than wide: closer to the words they belong to.
        .offset(y: mode == .listening || compact ? 0 : 20)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 6 : 24) {
            level
            VStack(alignment: .leading, spacing: compact ? 2 : 10) {
                heading
                if let tips {
                    DisclosureGroup {
                        Text(tips)
                            .font(.system(size: max(bodySize, CGFloat(captionSize) * 0.6)))
                            .foregroundStyle(theme.text)
                            .lineSpacing(3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.bottom, 8)
                    } label: {
                        Text(tr("טיפים", "Tips"))
                            .font(.headline)
                            .foregroundStyle(theme.pendingText)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }
                    .tint(theme.pendingText)
                    .transaction { transaction in
                        if reduceMotion {
                            transaction.disablesAnimations = true
                            transaction.animation = nil
                        }
                    }
                }
            }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: 560, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(reduceMotion ? nil : .smooth(duration: 0.32), value: mode)
    }
}

/// Bars while captions listen, also in silence, and dots while they don't:
/// the two differ without color and without motion.
nonisolated struct CaptionWelcomeWaves: Shape {
    let mode: CaptionWelcome
    var level: CGFloat = 0

    var animatableData: CGFloat {
        get { level }
        set { level = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let shares: [CGFloat] = [0.3, 0.56, 0.9, 0.62, 1, 0.7, 0.84, 0.48, 0.28]
        let width = min(rect.width / CGFloat(2 * shares.count - 1), rect.height * 0.11)
        let step = (rect.width - width) / CGFloat(shares.count - 1)
        var path = Path()
        for (index, share) in shares.enumerated() {
            let height = mode == .listening ? max(width, rect.height * share * (0.42 + 0.58 * min(1, max(0, level)))) : width
            let bar = CGRect(x: rect.minX + step * CGFloat(index), y: rect.midY - height / 2, width: width, height: height)
            path.addRoundedRect(in: bar, cornerSize: CGSize(width: width / 2, height: width / 2))
        }
        return path
    }
}
