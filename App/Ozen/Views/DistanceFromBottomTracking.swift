import SwiftUI
import OzenKit

extension View {
    func onScrollUpFromBottom(_ action: @escaping (_ distance: CGFloat, _ movedUp: Bool) -> Void) -> some View {
        modifier(DistanceFromBottomTracking(action: action))
    }
}

nonisolated private struct BottomEdge: Equatable {
    let distance: CGFloat
    let offset: CGFloat
}

private struct DistanceFromBottomTracking: ViewModifier {
    let action: (_ distance: CGFloat, _ movedUp: Bool) -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: BottomEdge.self) { @Sendable geometry in
                BottomEdge(distance: geometry.contentSize.height - geometry.visibleRect.maxY, offset: geometry.contentOffset.y)
            } action: { old, new in
                action(new.distance, CaptionLayout.movedUp(oldOffset: Double(old.offset), newOffset: Double(new.offset)))
            }
        } else {
            content
        }
    }
}

let transcriptViewportSpace = "transcriptViewport"

extension View {
    func onShownInViewport(height: CGFloat, perform action: @escaping () -> Void) -> some View {
        background(
            GeometryReader { geometry in
                let frame = geometry.frame(in: .named(transcriptViewportSpace))
                let shown = CaptionLayout.isOnScreen(top: Double(frame.minY), bottom: Double(frame.maxY), viewportHeight: Double(height))
                Color.clear.onChange(of: shown, initial: true) { _, isShown in
                    if isShown { action() }
                }
            }
        )
    }

    func onEndEdgeInViewport(height: CGFloat, perform action: @escaping (_ distance: CGFloat, _ movedUp: Bool) -> Void) -> some View {
        modifier(EndEdgeTracking(height: height, action: action))
    }
}

private struct EndEdgeTracking: ViewModifier {
    let height: CGFloat
    let action: (_ distance: CGFloat, _ movedUp: Bool) -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content
        } else {
            content.background(
                GeometryReader { geometry in
                    Color.clear.onChange(of: geometry.frame(in: .named(transcriptViewportSpace)).maxY) { old, new in
                        action(new - height, CaptionLayout.movedUp(oldOffset: -Double(old), newOffset: -Double(new)))
                    }
                }
            )
        }
    }
}
