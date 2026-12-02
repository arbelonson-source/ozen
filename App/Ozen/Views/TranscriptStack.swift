import SwiftUI

struct TranscriptStack<Content: View>: View {
    static var eagerLineLimit: Int { 40 }

    private let lazy: Bool
    private let spacing: CGFloat
    private let content: Content

    init(lazy: Bool, spacing: CGFloat, @ViewBuilder content: () -> Content) {
        self.lazy = lazy
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        if lazy {
            LazyVStack(alignment: .leading, spacing: spacing) { content }
        } else {
            VStack(alignment: .leading, spacing: spacing) { content }
        }
    }
}
