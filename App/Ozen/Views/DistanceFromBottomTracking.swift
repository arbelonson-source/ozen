import SwiftUI

extension View {
    func onDistanceFromBottomChange(_ action: @escaping (CGFloat) -> Void) -> some View {
        modifier(DistanceFromBottomTracking(action: action))
    }
}

private struct DistanceFromBottomTracking: ViewModifier {
    let action: (CGFloat) -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentSize.height - geometry.visibleRect.maxY
            } action: { _, distance in
                action(distance)
            }
        } else {
            content
        }
    }
}
