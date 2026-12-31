import OzenKit
import SwiftUI

/// A call by link rings: who says they are calling, Answer and Decline. It
/// takes the place of the buttons at the bottom of the caption screen, where
/// a thumb is, and sits at the top of any sheet that covers it. The typed
/// name is plain and says that it was typed: nothing here may look like a
/// person the phone knows.
struct CallRingingCard: View {
    let call: IncomingCall
    let onAnswer: () -> Void
    let onDecline: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.screenIsLow) private var screenIsLow
    @AccessibilityFocusState private var focused: Bool

    static func spoken(_ call: IncomingCall) -> String {
        "\(CallText.ringing). \(CallPresentation.who(call))"
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 28, style: .continuous) }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            if verticalSizeClass == .compact, !dynamicTypeSize.isAccessibilitySize {
                HStack(spacing: 20) {
                    caller.fixedSize()
                    buttons(stacked: false)
                }
            }
            VStack(spacing: 16) {
                caller.frame(maxWidth: .infinity, alignment: .leading)
                ViewThatFits(in: .horizontal) {
                    buttons(stacked: false)
                    buttons(stacked: true)
                }
            }
        }
        // Both buttons have to be on the screen, whatever the language.
        .dynamicTypeSize(...(screenIsLow ? DynamicTypeSize.accessibility1 : .accessibility3))
        .padding(screenIsLow ? 12 : 18)
        .frame(maxWidth: 720)
        .foregroundStyle(.white)
        .background {
            shape.fill(Color(uiColor: .systemBackground))
                .overlay(shape.fill(Color.green.deepShade))
                .overlay(shape.strokeBorder(.white.opacity(contrast == .increased ? 1 : 0.35), lineWidth: contrast == .increased ? 2 : 1))
                .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
        }
        .padding(.horizontal, 10)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("callRingingCard")
        // On who is calling, not on Answer: a double tap meant for something
        // else must not open the microphone to a stranger.
        .onAppear { focused = true }
    }

    private var caller: some View {
        let layout = BannerIconLayout.layout(at: dynamicTypeSize)
        return layout {
            if !screenIsLow || !dynamicTypeSize.isAccessibilitySize { RingingPhone() }
            VStack(alignment: .leading, spacing: 4) {
                Text(CallText.ringing)
                    .font(.title2.weight(.bold))
                Text(CallPresentation.who(call))
                    .font(.title3)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 3)
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spoken(call))
        .accessibilityAddTraits(.isHeader)
        .accessibilityFocused($focused)
    }

    private func buttons(stacked: Bool) -> some View {
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Button(action: onAnswer) {
                CallButtonLabel(title: CallText.answer, systemImage: "phone.fill", wraps: stacked)
            }
            .buttonStyle(CallButtonStyle(fill: .white, words: Color.green.deepShade, edge: .clear))
            .accessibilityHint(CallText.answerHint)
            .accessibilityIdentifier("callAnswer")
            Button(action: onDecline) {
                CallButtonLabel(title: CallText.decline, systemImage: "phone.down.fill", wraps: stacked)
            }
            .buttonStyle(CallButtonStyle(fill: Color.red.deepShade, words: .white, edge: .white.opacity(0.7)))
            .accessibilityIdentifier("callDecline")
        }
    }
}

private struct RingingPhone: View {
    @ScaledMetric(relativeTo: .title2) private var size: CGFloat = 30
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var out = false

    var body: some View {
        let side = min(size, 48) * 1.9
        Image(systemName: "phone.fill")
            .font(.system(size: min(size, 48), weight: .bold))
            .frame(width: side, height: side)
            .background(.white.opacity(0.2), in: Circle())
            .overlay { ring(delay: 0) }
            .overlay { ring(delay: 0.5) }
            .padding(4)
            .onAppear { out = true }
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func ring(delay: Double) -> some View {
        if reduceMotion {
            Circle().strokeBorder(.white.opacity(0.6), lineWidth: 2)
        } else {
            Circle()
                .strokeBorder(.white, lineWidth: 2)
                .scaleEffect(out ? 1.45 : 0.9)
                .opacity(out ? 0 : 0.8)
                .animation(.easeOut(duration: 1.5).repeatForever(autoreverses: false).delay(delay), value: out)
        }
    }
}

struct CallButtonLabel: View {
    let title: String
    let systemImage: String
    var wraps = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage).accessibilityHidden(true)
            // Between two words it wraps, and a single one gets smaller: with
            // too little room it would break anywhere, "Ablehne-n".
            Text(title)
                .multilineTextAlignment(.center)
                .lineLimit(title.contains(" ") ? nil : 1)
                .minimumScaleFactor(0.6)
                .fixedSize(horizontal: !wraps, vertical: true)
        }
        .font(.title3.weight(.bold))
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 60)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct CallButtonStyle: ButtonStyle {
    let fill: Color
    let words: Color
    let edge: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return configuration.label
            .foregroundStyle(words)
            .background(fill, in: shape)
            .overlay(shape.strokeBorder(edge, lineWidth: 1.5))
            .contentShape(shape)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: configuration.isPressed)
    }
}
