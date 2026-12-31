import SwiftUI

extension EnvironmentValues {
    @Entry var screenIsLow = false
}

struct MeasuresLowScreen: ViewModifier {
    @State private var isLow = false

    static func isLow(_ size: CGSize) -> Bool { size.height < (size.width > size.height ? 340 : 600) }

    func body(content: Content) -> some View {
        content
            .environment(\.screenIsLow, isLow)
            .background {
                Color.clear
                    .ignoresSafeArea()
                    .onGeometryChange(for: Bool.self) { Self.isLow($0.size) } action: { isLow = $0 }
            }
    }
}
