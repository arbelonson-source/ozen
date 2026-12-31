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
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    private var solid: Bool {
        reduceTransparency || contrast == .increased || theme.boxesNumbers
    }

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

    private var emblem: some View {
        CaptionWelcomeSignal(mode: mode, statusSymbol: statusSymbol, theme: theme, compact: compact, solid: solid)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }

    var body: some View {
        VStack(spacing: compact ? 8 : 12) {
            if compact {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        emblem
                        heading
                    }
                    .fixedSize()
                    heading
                }
            } else {
                emblem
                heading
            }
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
                .background {
                    let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
                    if solid {
                        shape.fill(theme.background)
                            .overlay(shape.strokeBorder(theme.chrome))
                    } else {
                        Color.clear.ozenGlass(in: shape, fallback: .thinMaterial)
                    }
                }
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
        .frame(maxWidth: compact ? 540 : 400)
        .frame(maxWidth: .infinity)
        .animation(reduceMotion ? nil : .smooth(duration: 0.32), value: mode)
    }
}

/// The flanking bars keep their shape. The moving light belongs to the
/// listening state, independent of microphone volume and download progress.
private struct CaptionWelcomeSignal: View {
    let mode: CaptionWelcome
    let statusSymbol: String
    let theme: CaptionTheme
    let compact: Bool
    let solid: Bool
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var diameter: CGFloat { compact ? 40 : 112 }
    private var width: CGFloat { compact ? diameter : 260 }
    private var core: CGFloat { diameter * 0.84 }
    private var symbol: String {
        switch mode {
        case .preparing: "hourglass"
        case .listening: "ear"
        case .paused: "pause.fill"
        case .idle: "captions.bubble.fill"
        case .other: statusSymbol
        }
    }

    private var controls: CaptionTheme.ControlColors? {
        theme.controlColors(for: mode, solid: solid)
    }

    private var badgeFill: LinearGradient {
        let colors = controls.map { [$0.badgeTop, $0.badgeBottom] } ?? [
            Color(red: 0.10, green: 0.28, blue: 0.38),
            Color(red: 0.04, green: 0.13, blue: 0.21)
        ]
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private var accent: Color {
        if solid { return theme.text }
        if let controls { return controls.accent }
        switch mode {
        case .listening: return OzenPalette.teal
        case .paused: return OzenPalette.amber
        default: return OzenPalette.sky
        }
    }

    private var highlight: Color {
        if solid { return theme.text }
        if controls != nil { return theme.chrome }
        switch mode {
        case .listening: return Color.green.readable(on: theme.colorScheme)
        case .paused: return Color.orange.readable(on: theme.colorScheme)
        default: return OzenPalette.teal
        }
    }

    private var outline: some View {
        ZStack {
            if !compact {
                CaptionWelcomeWaves(mode: mode)
                    .id(mode == .listening)
                    .transition(reduceMotion ? AnyTransition.identity : .opacity)
            }
            Circle()
                .strokeBorder(lineWidth: compact ? 1.5 : 2)
                .frame(width: diameter, height: diameter)
        }
    }

    private var glyph: some View {
        ZStack {
            if mode == .listening {
                CaptionEarMark(solid: solid, ink: theme.text)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: diameter * 0.35, weight: .semibold))
                    .foregroundStyle(solid ? theme.text : Color.white)
            }
        }
        .frame(width: core, height: core)
        .id(symbol)
        .transition(reduceMotion ? AnyTransition.identity : .scale(scale: 0.78).combined(with: .opacity))
    }

    var body: some View {
        ZStack {
            if !solid {
                Circle()
                    .fill(accent.opacity(0.18))
                    .frame(width: diameter, height: diameter)
                    .shadow(color: accent.opacity(0.5), radius: diameter * 0.14)
                Circle()
                    .fill(badgeFill)
                    .frame(width: core, height: core)
            }
            outline.foregroundStyle(LinearGradient(colors: [highlight, accent, highlight], startPoint: .leading, endPoint: .trailing))
            if mode == .listening && scenePhase == .active && !solid && !reduceMotion {
                LinearGradient(colors: [.clear, .clear, .white, .clear, .clear], startPoint: .leading, endPoint: .trailing)
                    .phaseAnimator([false, true]) { light, passed in
                        light.offset(x: width * (passed ? 0.75 : -0.75))
                    } animation: { _ in
                        .easeInOut(duration: 2.6)
                    }
                    .mask {
                        ZStack {
                            outline
                            Circle().fill(.white.opacity(0.16)).frame(width: core, height: core)
                        }
                    }
                    .transition(.opacity)
            }
            glyph
        }
        .frame(maxWidth: width)
        .frame(height: diameter)
    }
}

struct CaptionWelcomeWaves: Shape {
    let mode: CaptionWelcome

    nonisolated func path(in rect: CGRect) -> Path {
        let samples: [(height: CGFloat, quietOffset: CGFloat)] = [
            (14, 0), (30, -2), (52, -4), (22, -2), (36, 1), (16, 3), (8, 1)
        ]
        let step = (rect.width - rect.height) / (2 * CGFloat(samples.count + 1))
        var path = Path()
        guard step >= 5 else { return path }
        for (index, sample) in samples.enumerated() {
            let offset = rect.height / 2 + step * CGFloat(index + 1)
            for x in [rect.midX - offset, rect.midX + offset] {
                if mode == .listening {
                    let bar = CGRect(x: x - 2, y: rect.midY - sample.height / 2, width: 4, height: sample.height)
                    path.addRoundedRect(in: bar, cornerSize: CGSize(width: 2, height: 2))
                } else {
                    let y = rect.midY + sample.quietOffset
                    path.addEllipse(in: CGRect(x: x - 2, y: y - 2, width: 4, height: 4))
                }
            }
        }
        return path
    }
}

/// A scalable version of the ear and two caption strokes from the app icon.
private struct CaptionEarMark: View {
    let solid: Bool
    let ink: Color

    var body: some View {
        Canvas { @Sendable [solid, ink] context, size in
            context.scaleBy(x: size.width, y: size.height)
            var ear = Path()
            ear.move(to: CGPoint(x: 0.343, y: 0.458))
            ear.addCurve(to: CGPoint(x: 0.520, y: 0.231), control1: CGPoint(x: 0.349, y: 0.31), control2: CGPoint(x: 0.414, y: 0.231))
            ear.addCurve(to: CGPoint(x: 0.58, y: 0.594), control1: CGPoint(x: 0.706, y: 0.231), control2: CGPoint(x: 0.744, y: 0.462))
            ear.addCurve(to: CGPoint(x: 0.475, y: 0.763), control1: CGPoint(x: 0.541, y: 0.64), control2: CGPoint(x: 0.56, y: 0.763))
            ear.addQuadCurve(to: CGPoint(x: 0.375, y: 0.705), control: CGPoint(x: 0.4, y: 0.763))
            let gold = Color(red: 1, green: 0.80, blue: 0.15)
            context.stroke(ear, with: .color(solid ? ink : gold), style: StrokeStyle(lineWidth: 0.064, lineCap: .round))
            var lines = Path()
            lines.move(to: CGPoint(x: 0.457, y: 0.40))
            lines.addLine(to: CGPoint(x: 0.586, y: 0.40))
            lines.move(to: CGPoint(x: 0.457, y: 0.50))
            lines.addLine(to: CGPoint(x: 0.544, y: 0.50))
            let cream = Color(red: 1, green: 0.97, blue: 0.91)
            context.stroke(lines, with: .color(solid ? ink : cream), style: StrokeStyle(lineWidth: 0.047, lineCap: .round))
        }
    }
}
