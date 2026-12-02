import SwiftUI

extension View {
    func onScrollUpFromBottom(_ action: @escaping (_ distance: CGFloat, _ movedUp: Bool) -> Void) -> some View {
        modifier(DistanceFromBottomTracking(action: action))
    }
}

private struct BottomEdge: Equatable {
    let distance: CGFloat
    let visibleBottom: CGFloat
}

private struct DistanceFromBottomTracking: ViewModifier {
    let action: (_ distance: CGFloat, _ movedUp: Bool) -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: BottomEdge.self) { geometry in
                BottomEdge(distance: geometry.contentSize.height - geometry.visibleRect.maxY, visibleBottom: geometry.visibleRect.maxY)
            } action: { old, new in
                action(new.distance, new.visibleBottom < old.visibleBottom - 0.5)
            }
        } else {
            content
        }
    }
}
