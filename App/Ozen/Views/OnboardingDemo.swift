import SwiftUI
import OzenKit

struct OnboardingDemo: View {
    let active: Bool
    let showHelp: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.horizontalSizeClass) private var horizontal
    @ScaledMetric(relativeTo: .title) private var scaledSize = 29.0
    private var size: Double { horizontal == .regular ? scaledSize * 1.3 : scaledSize }
    @State private var row = 2
    @State private var count = 1

    private let script = [
        tr("בוקר טוב, איך ישנת הלילה?", "Good morning, how did you sleep?"),
        tr("די טוב, תודה. יש לי תור לרופא ב־10:30, ואני צריכה לקחת שני כדורים לפני כן.", "Pretty good, thanks. I have a doctor’s appointment at 10:30 and I need to take two pills before."),
        tr("אני יכולה לקחת אותך, אין בעיה.", "I can take you, no problem.")
    ]
    private let yellow = Color(red: 1, green: 216/255, blue: 77/255)
    private var still: Bool { reduceMotion || type.isAccessibilitySize }

    var body: some View {
        VStack(spacing: 12) {
            if still {
                lines
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            } else {
                Color.clear.overlay(alignment: .bottom) {
                    lines.fixedSize(horizontal: false, vertical: true)
                }
                .clipped()
                .mask {
                    if reduceTransparency || contrast == .increased {
                        Color.black
                    } else {
                        LinearGradient(colors: [.clear, .black, .black, .black, .black], startPoint: .top, endPoint: .bottom)
                    }
                }
            }
            Button(action: showHelp) {
                HStack(spacing: 10) {
                    bars
                    Text(tr("איך זה עובד", "How it works"))
                    Image(systemName: "chevron.forward").font(.footnote.bold()).accessibilityHidden(true)
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 26)
        }
        .frame(maxWidth: 620)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity)
        .background(.black, in: .rect(bottomLeadingRadius: 34, bottomTrailingRadius: 34, style: .continuous))
        .task(id: active && !still) {
            guard active && !still else { return }
            while !Task.isCancelled {
                let words = script[row % script.count].split(separator: " ")
                let done = count >= words.count
                try? await Task.sleep(for: .milliseconds(done ? 1300 : 280))
                guard !Task.isCancelled else { return }
                withAnimation(.smooth(duration: 0.25)) {
                    if done {
                        row += 1
                        count = 1
                    } else {
                        count += 1
                    }
                }
            }
        }
    }

    private var bars: some View {
        HStack(spacing: 3) {
            ForEach(0..<5) { index in
                let height = 22 - 5 * abs(index - 2)
                Capsule().fill(OzenPalette.teal)
                    .frame(width: 3.5, height: CGFloat(still || count.isMultiple(of: 2) ? height : height / 2))
            }
        }
        .environment(\.colorScheme, .dark)
        .frame(height: 22)
    }

    private var visibleRows: Range<Int> {
        if type.isAccessibilitySize { return 0..<1 }
        if reduceMotion { return script.indices }
        return max(0, row - 6)..<(row + 1)
    }

    private var lines: some View {
        VStack(alignment: .leading, spacing: 20) {
            ForEach(visibleRows, id: \.self) { index in
                line(index)
            }
        }
        .padding(.horizontal, 26)
        .accessibilityHidden(true)
    }

    private func line(_ index: Int) -> some View {
        let position = index % script.count
        let words = script[position].split(separator: " ")
        let live = !still && index == row && count < words.count
        let marked = position == 1
        let shown = live ? words.prefix(count).joined(separator: " ") : script[position]
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                Text(marked ? tr("סבתא", "Grandma") : tr("דנה", "Dana"))
                    .foregroundStyle(marked ? Color(red: 0.56, green: 0.78, blue: 1) : Color(red: 0.95, green: 0.60, blue: 0.66))
                if marked { Image(systemName: "bell.fill").foregroundStyle(yellow) }
            }
            .font(.system(size: max(14, size * 0.46), weight: .semibold))
            Text(caption: shown, emphasizingNumbers: true, languageCode: Localization.language.speechVoiceCode,
                 size: size, numberColor: yellow)
                .font(.system(size: size, weight: .semibold))
                .lineSpacing(size * 0.12)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(live && contrast != .increased ? Color(white: 0.76) : .white)
        }
        .padding(.leading, marked ? 14 : 0)
        .overlay(alignment: .leading) {
            if marked { Capsule().fill(yellow).frame(width: 4) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
