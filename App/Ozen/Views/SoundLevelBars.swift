import SwiftUI

@MainActor
@Observable
final class SecondlySoundLevel {
    private(set) var shown: Float = 0
    @ObservationIgnored private var loudest: Float = 0
    @ObservationIgnored private var latest: Float = 0
    @ObservationIgnored private var turn = 0

    static func runs(reduceMotion: Bool, isShown: Bool, scenePhase: ScenePhase) -> Bool {
        reduceMotion && isShown && scenePhase != .background
    }

    func hear(_ level: Float) {
        latest = level
        loudest = max(loudest, level)
    }

    func run(every pause: Duration = .seconds(1)) async {
        turn += 1
        let mine = turn
        while mine == turn, !Task.isCancelled {
            shown = max(loudest, latest)
            loudest = 0
            try? await Task.sleep(for: pause)
        }
    }
}

struct LiveSoundLevel<Content: View>: View {
    let viewModel: LiveCaptionViewModel
    let secondly: SecondlySoundLevel
    @ViewBuilder let content: (CGFloat) -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var level: Float {
        #if DEBUG
        if let fixed = ScreenshotFixtures.soundLevel { return fixed }
        #endif
        return viewModel.inputLevel
    }

    var body: some View {
        content(CGFloat(min(1, max(0, reduceMotion ? secondly.shown : level))))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: level)
            .wantsLiveInputLevel()
            .onChange(of: level, initial: true) { _, now in secondly.hear(now) }
            .accessibilityHidden(true)
    }
}

nonisolated struct SoundLevelBars: Shape {
    var level: CGFloat
    var barWidth: CGFloat = 3.5

    var animatableData: CGFloat {
        get { level }
        set { level = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let shares: [CGFloat] = [0.52, 0.76, 1, 0.76, 0.52]
        let step = (rect.width - barWidth) / CGFloat(shares.count - 1)
        var path = Path()
        for (index, share) in shares.enumerated() {
            let height = max(barWidth * 1.35, rect.height * share * level)
            let bar = CGRect(x: rect.minX + step * CGFloat(index), y: rect.midY - height / 2, width: barWidth, height: height)
            path.addRoundedRect(in: bar, cornerSize: CGSize(width: barWidth / 2, height: barWidth / 2))
        }
        return path
    }
}
