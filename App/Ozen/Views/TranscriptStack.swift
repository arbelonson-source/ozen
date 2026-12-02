import SwiftUI
import OzenKit

struct TranscriptStack<Content: View>: View {
    private let lineCount: Int
    private let spacing: CGFloat
    private let content: Content

    init(lineCount: Int, spacing: CGFloat, @ViewBuilder content: () -> Content) {
        self.lineCount = lineCount
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        if CaptionLayout.drawsEveryLineAtOnce(lineCount: lineCount) {
            VStack(alignment: .leading, spacing: spacing) { content }
                .accessibilityElement(children: .contain)
        } else {
            LazyVStack(alignment: .leading, spacing: spacing) { content }
        }
    }
}
