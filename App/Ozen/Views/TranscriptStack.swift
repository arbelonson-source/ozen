import SwiftUI

struct TranscriptStack<Content: View>: View {
    static var eagerLineLimit: Int { 40 }

    let lazy: Bool
    let spacing: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        if lazy {
            LazyVStack(alignment: .leading, spacing: spacing) { content }
        } else {
            VStack(alignment: .leading, spacing: spacing) { content }
        }
    }
}
